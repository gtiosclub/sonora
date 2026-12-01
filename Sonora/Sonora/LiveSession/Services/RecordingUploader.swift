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

        let sessionRef = Firestore.firestore().collection("Sessions").document(sessionID)
        var updates: [String: String] = [:]

        // 1 and 2: individual files (each upload is independent, so one failure doesn't block the rest).
        // Each clip's `videos.{uid}` path is written to Firestore as soon as it finishes
        // uploading — BEFORE the slow merge/re-encode below — so the other debater's
        // `awaitDebateVideoPaths` can resolve and start downloading without waiting for it.
        if let f = files.local, let me = myID {
            let path = "\(sessionID)/\(me).mp4"
            do {
                try await RecordingUploader.upload(file: f, path: path)
                updates["videos.\(me)"] = path
                do {
                    try await sessionRef.updateData(["videos.\(me)": path])
                } catch { print("Firestore clip-path update failed (me):", error) }
            } catch { print("Upload failed (me):", error) }
        }
        if let f = files.remote, let other = opponentID {
            let path = "\(sessionID)/\(other).mp4"
            do {
                try await RecordingUploader.upload(file: f, path: path)
                updates["videos.\(other)"] = path
                do {
                    try await sessionRef.updateData(["videos.\(other)": path])
                } catch { print("Firestore clip-path update failed (partner):", error) }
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

        // Write the merged `video` path (and re-assert the clip paths; cheap and idempotent).
        if !updates.isEmpty {
            do {
                try await sessionRef.updateData(updates)
            } catch { print("Firestore update failed:", error) }
        }

        // Run analysis on the user's local video before defer deletes it.
        // AnalysisReportStore.save persists scores AND awards XP/achievements.
        // Debates skip this: DebateAnalyzer owns debate scoring (and XP is recorded via
        // AnalysisReportStore.saveDebate), so running a solo analyze here is redundant work.
        if mode != .debate, let localVideo = files.local, let userId = myID {
            do {
                let result = try await SessionAnalyzer()
                    .analyze(videoURL: localVideo, speechType: mode.speechType,
                             sessionID: sessionID)
                // Cache the full report so the feedback screen reuses this analysis
                // instead of re-running the Vision + Content/Summary pipelines a second
                // time (two analyses at once contend for the Neural Engine and make both
                // slower). The foreground waits for this in SessionReviewModel.
                try? await SessionReportStore().save(result, sessionID: sessionID)
                try await AnalysisReportStore()
                    .save(result.report, sessionID: sessionID, userID: userId)
            } catch {
                print("Session analysis failed:", error)
            }
        }
    }
}
