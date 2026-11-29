import Foundation

enum RecordingUploader {
    private static let baseURL = "https://vqcjatmifidqyajctsrg.supabase.co"
    private static let key = "sb_publishable_N6d3z7w-lxy4FeXMfzeolg_g68jB3CZ"
    private static let bucket = "recordings"

    struct UploadError: Error { let status: Int; let body: String }

    static func upload(file: URL, path: String) async throws {
        let encodedPath = path
            .split(separator: "/")
            .map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }
            .joined(separator: "/")

        var request = URLRequest(
            url: URL(string: "\(baseURL)/storage/v1/object/\(bucket)/\(encodedPath)")!
        )
        request.httpMethod = "POST"
        request.setValue(key, forHTTPHeaderField: "apikey")
        request.setValue("video/mp4", forHTTPHeaderField: "Content-Type")

        let (data, response) = try await URLSession.shared.upload(for: request, fromFile: file)
        let status = (response as? HTTPURLResponse)?.statusCode ?? -1
        guard (200..<300).contains(status) else {
            throw UploadError(status: status, body: String(data: data, encoding: .utf8) ?? "")
        }
        try? FileManager.default.removeItem(at: file)
    }
}
