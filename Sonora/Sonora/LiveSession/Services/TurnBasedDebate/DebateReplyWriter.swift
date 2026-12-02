//
//  DebateReplyWriter.swift
//  Sonora
//
//  Turn-based AI debate, step 2: writes what the AI says on its turn. One text-model
//  call gets the topic, the AI's side and persona, the debate so far, and which round
//  it is, and returns the AI's speech sized to the round. The text goes straight into
//  the debate transcript (no transcribing the AI's audio) and is then read aloud by
//  `DebateVoice`.
//

import Foundation

/// One thing said in the debate, in order.
nonisolated struct DebateLine: Codable, Equatable, Sendable {
    enum Speaker: String, Codable, Sendable { case user, ai }
    var speaker: Speaker
    var roundTitle: String
    var text: String
}

/// What kind of turn the AI is taking, which changes what it should say.
nonisolated enum DebateTurnKind: Sendable {
    case speech             // constructive or rebuttal: a full argument
    case askQuestion        // cross-examination, AI asking: one pointed question
    case answerQuestion     // cross-examination, user asking: answer it directly
}

nonisolated struct DebateReplyWriter {

    enum WriterError: LocalizedError {
        case missingKey
        case badResponse(status: Int, body: String)
        case emptyReply

        var errorDescription: String? {
            switch self {
            case .missingKey: "No OpenAI key set. Add OPENAI_API_KEY to Shared/Secrets.plist."
            case .badResponse(let status, _): "The AI couldn't write its reply (error \(status))."
            case .emptyReply: "The AI didn't say anything."
            }
        }
    }

    /// Same model the drill generator uses.
    static let model = "gpt-4.1-mini"
    /// Rough speaking rate used to size a speech to the round's length.
    static let wordsPerMinute = 150.0

    var apiKey: String = Secrets.openAIAPIKey
    var session: URLSession = .shared

    /// The AI's next line. `roundSeconds` is how long the round is; speeches are sized
    /// to fill most of it, questions and answers stay short.
    func reply(
        persona: Persona,
        topic: DebateTopic,
        aiSide: String,
        roundTitle: String,
        kind: DebateTurnKind,
        roundSeconds: TimeInterval,
        history: [DebateLine]
    ) async throws -> String {
        guard !apiKey.isEmpty else { throw WriterError.missingKey }

        let body: [String: Any] = [
            "model": Self.model,
            "temperature": 0.8,
            "messages": [
                ["role": "system", "content": Self.systemPrompt(persona: persona, topic: topic, aiSide: aiSide)],
                ["role": "user", "content": Self.request(roundTitle: roundTitle, kind: kind,
                                                         roundSeconds: roundSeconds, history: history)],
            ],
        ]

        var request = URLRequest(url: URL(string: "https://api.openai.com/v1/chat/completions")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? -1
        guard status == 200 else {
            throw WriterError.badResponse(status: status, body: String(decoding: data.prefix(500), as: UTF8.self))
        }

        struct Completion: Decodable {
            struct Choice: Decodable {
                struct Message: Decodable { let content: String? }
                let message: Message
            }
            let choices: [Choice]
        }
        let raw = try JSONDecoder().decode(Completion.self, from: data).choices.first?.message.content ?? ""
        let text = Self.spoken(raw)
        guard !text.isEmpty else { throw WriterError.emptyReply }
        return text
    }

    /// Strips markdown the model sometimes adds anyway (`*emphasis*`, `# headings`), since
    /// the text is read aloud and shown in the transcript.
    static func spoken(_ text: String) -> String {
        text.replacingOccurrences(of: "*", with: "")
            .replacingOccurrences(of: "#", with: "")
            .replacingOccurrences(of: "\n\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Prompt

    /// The persona's debate instructions (shared with the voice version), plus rules
    /// for text that will be read aloud.
    static func systemPrompt(persona: Persona, topic: DebateTopic, aiSide: String) -> String {
        """
        \(persona.debateInstructions(topic: topic, aiSide: aiSide))

        You are taking part in a formal, turn-based practice debate. Everything you write \
        is read aloud by a text-to-speech voice, so write plain spoken sentences: no lists, \
        headings, markdown, emojis, stage directions or speaker labels. Respond directly to \
        what the user actually argued; quote or paraphrase their points when you rebut them.
        """
    }

    static func request(roundTitle: String, kind: DebateTurnKind,
                        roundSeconds: TimeInterval, history: [DebateLine]) -> String {
        let transcript = history.isEmpty
            ? "(Nothing has been said yet.)"
            : history.map { "[\($0.roundTitle)] \($0.speaker == .ai ? "You" : "User"): \($0.text)" }
                .joined(separator: "\n")

        let task: String
        switch kind {
        case .speech:
            // Fill most of the round, leaving a little slack for the voice's pace.
            let words = Int(roundSeconds / 60 * wordsPerMinute * 0.8)
            task = "It's your turn: \(roundTitle). Give your speech now, about \(max(words, 40)) words."
        case .askQuestion:
            task = "It's \(roundTitle) and you are asking. Ask exactly one short, pointed question about the user's case, then stop."
        case .answerQuestion:
            task = "It's \(roundTitle) and the user just asked you a question. Answer it directly in two to four sentences, then stop."
        }

        return """
        The debate so far:
        \(transcript)

        \(task)
        """
    }
}
