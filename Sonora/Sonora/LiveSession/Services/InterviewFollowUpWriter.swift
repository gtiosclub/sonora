//
//  InterviewFollowUpWriter.swift
//  Sonora
//
//  Decides the interviewer's next line in a live AI interview. A Realtime voice model on
//  its own either follows a script (one follow-up, then the next question, every time)
//  or wanders; this asks a text model, which reads the interview so far, whether the
//  answer needs digging into, and writes the exact line: a short reaction to something
//  specific the user said, then either a follow-up or the next prepared question.
//  The Realtime model then says that line in the persona's voice.
//

import Foundation

nonisolated struct InterviewFollowUpWriter {

    enum Action: String, Decodable, Sendable { case followUp = "follow_up", next }

    struct Plan: Decodable, Sendable {
        let action: Action
        let line: String
    }

    static let model = "gpt-4.1-mini"
    var apiKey: String = Secrets.openAIAPIKey
    var session: URLSession = .shared

    /// - Parameters:
    ///   - persona: how the interviewer talks.
    ///   - conversation: recent lines, oldest first, as (isInterviewer, text).
    ///   - answer: what the user just said.
    ///   - nextQuestion: the next prepared question, or nil if there are none left.
    ///   - followUpsSoFar: follow-ups already asked on the current question.
    ///   - maxFollowUps: once reached, the plan always moves on.
    func plan(persona: Persona, conversation: [(isInterviewer: Bool, text: String)],
              answer: String, nextQuestion: String?, followUpsSoFar: Int,
              maxFollowUps: Int) async throws -> Plan {
        guard !apiKey.isEmpty else { throw URLError(.userAuthenticationRequired) }
        let mayFollowUp = followUpsSoFar < maxFollowUps

        let transcript = conversation.map { "\($0.isInterviewer ? "Interviewer" : "Candidate"): \($0.text)" }
            .joined(separator: "\n")
        let options: String
        switch (mayFollowUp, nextQuestion) {
        case (true, let next?):
            options = """
                Choose one:
                - "follow_up": the answer is vague, generic, very short, missing a concrete example, \
                what the candidate personally did, or the result; or they said something worth \
                digging into. Ask ONE follow-up about that specific gap or detail.
                - "next": the answer was complete and specific. Move on to this prepared question, \
                worded naturally: "\(next)"
                """
        case (true, nil):
            options = """
                Choose "follow_up" if the answer is vague or missing a concrete example, their own \
                role, or the result, and ask ONE follow-up about it. Otherwise choose "next" and \
                just react briefly (the interview will then wrap up), with no question.
                """
        case (false, let next?):
            options = "Choose \"next\" and move on to this prepared question, worded naturally: \"\(next)\""
        case (false, nil):
            options = "Choose \"next\" and just react briefly, with no question (the interview will wrap up)."
        }

        let system = """
            \(persona.sessionInstructions(mode: .interview, topic: nil))

            You are now writing the interviewer's next spoken line. It's read aloud, so write \
            one or two natural spoken sentences, at most 40 words: no lists or markdown. Start \
            with a brief, genuine reaction to something specific the candidate said (refer to \
            it), the way a real interviewer would. Never praise or judge the answer \
            ("great answer", "good point"), never coach, and never ask two questions at once.
            Reply with JSON only: {"action": "follow_up" or "next", "line": "..."}
            """
        let user = """
            The interview so far:
            \(transcript.isEmpty ? "(just started)" : transcript)

            The candidate just answered: "\(answer)"
            Follow-ups already asked on this question: \(followUpsSoFar).

            \(options)
            """

        let body: [String: Any] = [
            "model": Self.model,
            "temperature": 0.7,
            "response_format": ["type": "json_object"],
            "messages": [["role": "system", "content": system], ["role": "user", "content": user]],
        ]
        var request = URLRequest(url: URL(string: "https://api.openai.com/v1/chat/completions")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 8
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }

        struct Completion: Decodable {
            struct Choice: Decodable { struct Message: Decodable { let content: String? }; let message: Message }
            let choices: [Choice]
        }
        let content = try JSONDecoder().decode(Completion.self, from: data).choices.first?.message.content ?? ""
        var plan = try JSONDecoder().decode(Plan.self, from: Data(content.utf8))
        if !mayFollowUp && plan.action == .followUp { plan = Plan(action: .next, line: plan.line) }
        guard !plan.line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw URLError(.zeroByteResource)
        }
        return plan
    }
}
