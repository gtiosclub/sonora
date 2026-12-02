import Foundation

/// Downloads a session recording from Supabase storage (the counterpart to
/// `RecordingUploader`), so the analysis pipeline can run on a local file.
enum RecordingDownloader {
    private static let baseURL = "https://vqcjatmifidqyajctsrg.supabase.co"
    private static let key = "sb_publishable_N6d3z7w-lxy4FeXMfzeolg_g68jB3CZ"
    private static let bucket = "recordings"

    struct DownloadError: Error { let status: Int; let body: String }

    /// Downloads a storage object (e.g. "sessionID/merged.mp4") to a local temp file
    /// with an `.mp4` extension so `AVAsset` can read it.
    static func download(path: String) async throws -> URL {
        let encodedPath = path
            .split(separator: "/")
            .map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }
            .joined(separator: "/")

        var request = URLRequest(
            url: URL(string: "\(baseURL)/storage/v1/object/\(bucket)/\(encodedPath)")!
        )
        request.httpMethod = "GET"
        request.setValue(key, forHTTPHeaderField: "apikey")
        // Bounded so a flaky network fails fast into the "review from history" fallback
        // instead of hanging the review screen for a couple of minutes.
        request.timeoutInterval = 45

        let (tempURL, response) = try await URLSession.shared.download(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? -1
        guard (200..<300).contains(status) else {
            let body = (try? Data(contentsOf: tempURL)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
            throw DownloadError(status: status, body: body)
        }

        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("session-\(UUID().uuidString).mp4")
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: tempURL, to: destination)
        return destination
    }
}
