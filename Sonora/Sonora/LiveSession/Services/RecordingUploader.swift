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

    /// Removes recordings saved by `upload` (paths like "{sessionID}/{uid}.mp4"), and any
    /// local copies `download` kept. Best-effort: the bucket's policy may not allow
    /// deletes with the publishable key, in which case the files simply stay.
    static func delete(paths: [String]) async {
        for path in paths {
            let local = FileManager.default.temporaryDirectory
                .appendingPathComponent("recording-" + path.replacingOccurrences(of: "/", with: "-"))
            try? FileManager.default.removeItem(at: local)
        }
        guard !paths.isEmpty,
              let body = try? JSONSerialization.data(withJSONObject: ["prefixes": paths]) else { return }
        var request = URLRequest(url: URL(string: "\(baseURL)/storage/v1/object/\(bucket)")!)
        request.httpMethod = "DELETE"
        request.setValue(key, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        request.timeoutInterval = 30
        if let (_, response) = try? await URLSession.shared.data(for: request),
           let status = (response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(status) {
            print("Recording delete returned \(status) for \(paths)")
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

        // Record each clip's start time up front (before the slow uploads/analysis), so the
        // foreground review screens can map a turn boundary into each clip and analyze only
        // the speaker's turn. Written as dotted paths so they merge into the map.
        var starts: [String: Any] = [:]
        if let me = myID, let ls = files.localStart { starts["recordingStarts.\(me)"] = Timestamp(date: ls) }
        if let other = opponentID, let rs = files.remoteStart { starts["recordingStarts.\(other)"] = Timestamp(date: rs) }
        if !starts.isEmpty {
            do { try await sessionRef.updateData(starts) }
            catch { print("Firestore recordingStarts update failed:", error) }
        }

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
            // Interview/speech are scored on the user's own turn only, so trim this user's
            // clip to their speaking window and key the caches per-user (both participants
            // produce a different report from the same session).
            let ctx = await turnContext(sessionRef: sessionRef, userID: userId,
                                        mode: mode, clipStart: files.localStart)
            let cacheUserID = ctx.perUser ? userId : nil
            let clip: URL
            if let window = ctx.window {
                clip = (try? await MediaTrimmer.trim(localVideo, to: window)) ?? localVideo
            } else {
                clip = localVideo
            }
            do {
                let result = try await SessionAnalyzer()
                    .analyze(videoURL: clip, speechType: mode.speechType,
                             sessionID: sessionID, userID: cacheUserID)
                // No speech detected → meaningless default scores. Don't cache or save
                // them (and don't award XP); the review screen shows a "couldn't analyze"
                // message instead.
                guard !result.transcript.words.isEmpty else {
                    print("Skipping save: no speech detected in recording")
                    if clip != localVideo { try? FileManager.default.removeItem(at: clip) }
                    return
                }
                // Cache the full report so the feedback screen reuses this analysis
                // instead of re-running the Vision + Content/Summary pipelines a second
                // time (two analyses at once contend for the Neural Engine and make both
                // slower). The foreground waits for this in SessionReviewModel.
                try? await SessionReportStore().save(result, sessionID: sessionID, userID: cacheUserID)
                try await AnalysisReportStore()
                    .save(result.report, sessionID: sessionID, userID: userId, perUser: ctx.perUser)
            } catch {
                print("Session analysis failed:", error)
            }
            // Remove the trimmed temp clip (the originals are handled by the defer above).
            if clip != localVideo { try? FileManager.default.removeItem(at: clip) }
        }
    }

    /// Resolves whether this session is scored per-participant (interview/speech, human,
    /// two people) and, if so, this user's clip-relative speaking window. Reads the
    /// authoritative final session fields; falls back to whole-clip analysis on any gap.
    private static func turnContext(
        sessionRef: DocumentReference, userID: String,
        mode: Session.Mode, clipStart: Date?
    ) async -> (perUser: Bool, window: ClosedRange<TimeInterval>?) {
        guard let data = try? await sessionRef.getDocument().data() else { return (false, nil) }
        let participants = data["participants"] as? [String] ?? []
        let opponentType = (data["opponentType"] as? String)
            .flatMap(Session.OpponentType.init(rawValue:)) ?? .human
        let perUser = opponentType == .human && participants.count == 2
            && (mode == .interview || mode == .speech)
        guard perUser else { return (perUser, nil) }
        guard let clipStart else {
            print("[per-turn] whole-clip fallback (background) user=\(userID) clipStart=nil (Agora localStart missing)")
            return (perUser, nil)
        }

        let side = SessionStructure.side(
            forUserID: userID, roles: data["roles"] as? [String: String], participants: participants
        )
        let turnStartedAt = (data["turnStartedAt"] as? Timestamp)?.dateValue()
        let turnIndex = data["turnIndex"] as? Int
        let window = SessionStructure.speakingWindow(
            mode: mode, side: side, clipStart: clipStart,
            turnStartedAt: turnStartedAt, turnIndex: turnIndex
        )
        if window == nil {
            // Per-user session with a clip start but still no window → the whole clip gets
            // analyzed and the partner's turn leaks into this user's scores. Log the turn
            // fields so we can see which one was missing on a real session.
            print("""
            [per-turn] whole-clip fallback (background) user=\(userID) \
            turnStartedAt=\(turnStartedAt.map(String.init(describing:)) ?? "nil") \
            turnIndex=\(turnIndex.map(String.init) ?? "nil")
            """)
        }
        return (perUser, window)
    }
}
