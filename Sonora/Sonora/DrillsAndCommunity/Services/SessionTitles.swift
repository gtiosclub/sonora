//
//  SessionTitles.swift
//  Sonora
//
//  Created by Eshaan Dixit on 12/1/26.
//

import Foundation

/// Short titles for sessions saved without a prompt (interviews and presentations
/// usually are), so lists show "Pitching a Study App" instead of "Untitled
/// presentation". Titles come from OpenAI, based on the session's summary, and are
/// cached on the device so each session is only titled once.
enum SessionTitles {
    private static let defaultsKey = "SessionTitles.v1"
    private static var cache: [String: String] = load()

    /// The generated title for a session, if there is one yet.
    static func cached(for sessionID: String) -> String? {
        cache[sessionID]
    }

    /// Drops a deleted session's title.
    static func forget(sessionID: String) {
        guard cache.removeValue(forKey: sessionID) != nil else { return }
        save()
    }

    /// Titles every session that has no prompt, no cached title yet, and a summary to
    /// work from. Returns true if any new title was added (so the caller can refresh).
    @discardableResult
    static func generateMissing(for sessions: [Session]) async -> Bool {
        let apiKey = Secrets.openAIAPIKey
        guard !apiKey.isEmpty else { return false }

        let needed = sessions.filter { session in
            !hasText(session.prompt) && cache[session.id] == nil && hasText(session.summary)
        }
        guard !needed.isEmpty else { return false }

        let results: [(String, String?)] = await withTaskGroup(of: (String, String?).self) { group in
            for session in needed.prefix(20) {
                let id = session.id, mode = session.mode.title, summary = session.summary ?? ""
                group.addTask { (id, await requestTitle(mode: mode, summary: summary, apiKey: apiKey)) }
            }
            var found: [(String, String?)] = []
            for await result in group { found.append(result) }
            return found
        }

        var added = false
        for case let (id, title?) in results {
            cache[id] = title
            added = true
        }
        if added { save() }
        return added
    }

    // MARK: OpenAI

    private nonisolated static func requestTitle(mode: String, summary: String, apiKey: String) async -> String? {
        let body: [String: Any] = [
            "model": OpenAIDrillContextWriter.model,
            "temperature": 0.3,
            "max_tokens": 20,
            "messages": [
                ["role": "system", "content":
                    "You title practice speaking sessions. Reply with only a 2 to 5 word title in Title Case "
                    + "that names the topic the speaker talked about, not how well they did. "
                    + "No quotes and no ending punctuation."],
                ["role": "user", "content": "Session type: \(mode)\nSummary: \(summary.prefix(800))"],
            ],
        ]
        var request = URLRequest(url: URL(string: "https://api.openai.com/v1/chat/completions")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return nil }
        request.httpBody = data

        guard let (responseData, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }

        struct Completion: Decodable {
            struct Choice: Decodable {
                struct Message: Decodable { let content: String? }
                let message: Message
            }
            let choices: [Choice]
        }
        guard let raw = (try? JSONDecoder().decode(Completion.self, from: responseData))?
            .choices.first?.message.content else { return nil }
        return clean(raw)
    }

    /// Trims quotes and punctuation, and rejects anything that isn't a short title.
    private nonisolated static func clean(_ raw: String) -> String? {
        let title = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"'“”‘’.!?:"))
            .trimmingCharacters(in: .whitespaces)
        let words = title.split(separator: " ").count
        guard (1...7).contains(words), title.count <= 48, !title.contains("\n") else { return nil }
        return title
    }

    // MARK: Cache

    private static func hasText(_ text: String?) -> Bool {
        !(text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func load() -> [String: String] {
        UserDefaults.standard.dictionary(forKey: defaultsKey) as? [String: String] ?? [:]
    }

    private static func save() {
        UserDefaults.standard.set(cache, forKey: defaultsKey)
    }
}
