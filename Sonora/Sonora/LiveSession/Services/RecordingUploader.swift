import Foundation
import FirebaseFirestore

enum RecordingUploader {
    private static let baseURL = "https://vqcjatmifidqyajctsrg.supabase.co"
    private static let key = "sb_publishable_N6d3z7w-lxy4FeXMfzeolg_g68jB3CZ"
    private static let bucket = "recordings"

    struct UploadError: Error { let status: Int; let body: String }

    static func upload(file: URL, path: String, contentType: String = "video/mp4") async throws {
        let encodedPath = path
            .split(separator: "/")
            .map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }
            .joined(separator: "/")

        var request = URLRequest(
            url: URL(string: "\(baseURL)/storage/v1/object/\(bucket)/\(encodedPath)")!
        )
        request.httpMethod = "POST"
        request.setValue(key, forHTTPHeaderField: "apikey")
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 120

        let (data, response) = try await URLSession.shared.upload(for: request, fromFile: file)
        let status = (response as? HTTPURLResponse)?.statusCode ?? -1
        guard (200..<300).contains(status) else {
            throw UploadError(status: status, body: String(data: data, encoding: .utf8) ?? "")
        }
    }

    /// Downloads a recording saved by `upload` (a path like "{sessionID}/{uid}.mp4") to a
    /// local file, for analysis and playback. Reuses an earlier download of the same path.
    /// Tries the public URL first, then the keyed endpoint for a private bucket.
    static func download(path: String) async throws -> URL {
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("recording-" + path.replacingOccurrences(of: "/", with: "-"))
        if FileManager.default.fileExists(atPath: destination.path) { return destination }

        let encodedPath = path
            .split(separator: "/")
            .map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }
            .joined(separator: "/")

        var lastError: Error = UploadError(status: -1, body: "No recording at \(path)")
        for kind in ["public", "authenticated"] {
            var request = URLRequest(
                url: URL(string: "\(baseURL)/storage/v1/object/\(kind)/\(bucket)/\(encodedPath)")!
            )
            request.setValue(key, forHTTPHeaderField: "apikey")
            request.timeoutInterval = 120
            do {
                let (file, response) = try await URLSession.shared.download(for: request)
                let status = (response as? HTTPURLResponse)?.statusCode ?? -1
                guard (200..<300).contains(status) else {
                    lastError = UploadError(status: status, body: "Download failed")
                    continue
                }
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.moveItem(at: file, to: destination)
                return destination
            } catch {
                lastError = error
            }
        }
        throw lastError
    }
}

enum RecordingFinisher {
    static func finish(files: RecordedFiles, sessionID: String,
                       myID: String?, opponentID: String?,
                       mode: Session.Mode) async {
        let merged = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(sessionID)-merged.mp4")
        defer {
            [files.local, files.remote, merged].compactMap { $0 }
                .forEach { try? FileManager.default.removeItem(at: $0) }
        }

        var updates: [String: String] = [:]

        // 1 and 2: individual files (each upload is independent, so one failure doesn't block the rest)
        if let f = files.local, let me = myID {
            let path = "\(sessionID)/\(me).mp4"
            do {
                try await RecordingUploader.upload(file: f, path: path)
                updates["videos.\(me)"] = path
            } catch { print("Upload failed (me):", error) }
        }
        if let f = files.remote, let other = opponentID {
            let path = "\(sessionID)/\(other).mp4"
            do {
                try await RecordingUploader.upload(file: f, path: path)
                updates["videos.\(other)"] = path
            } catch { print("Upload failed (partner):", error) }
        }

        // 3: merged file. Needs both clips, so AI sessions skip it.
        if let l = files.local, let r = files.remote {
            let path = "\(sessionID)/merged.mp4"
            do {
                try await RecordingMerger.merge(left: l, right: r,
                                                rightOffset: files.remoteOffset, output: merged)
                try await RecordingUploader.upload(file: merged, path: path)
                updates["video"] = path
            } catch { print("Merged video failed:", error) }
        }

        // for AI sessions (or a failed merge), `video` falls back to your own clip
        if updates["video"] == nil, let me = myID, let mine = updates["videos.\(me)"] {
            updates["video"] = mine
        }

        guard !updates.isEmpty else { return }
        do {
            try await Firestore.firestore().collection("Sessions")
                .document(sessionID).updateData(updates)
        } catch { print("Firestore update failed:", error) }

        // Run analysis on the user's local video before defer deletes it.
        // AnalysisReportStore.save persists scores AND awards XP/achievements.
        if let localVideo = files.local, let userId = myID {
            do {
                let result = try await SessionAnalyzer()
                    .analyze(videoURL: localVideo, speechType: mode.speechType,
                             sessionID: sessionID)
                try await AnalysisReportStore()
                    .save(result.report, sessionID: sessionID, userID: userId)
            } catch {
                print("Session analysis failed:", error)
            }
        }
    }
}
