//
//  SessionStructure.swift
//  Sonora
//
//  Created by Shreeya Garg on 11/30/26.
//

//  Defines the turn-by-turn structure for each session mode, how sides are
//  assigned, and how the shared turn pointer is advanced in Firestore.
//

import Foundation
import FirebaseFirestore

/// Two seats in every session. Stored in Firestore as "a" / "b".
/// - Debate:     a = Affirmative, b = Negative
/// - Interview:  a = interviews first (b answers first), then they swap
/// - Speech:     a = speaks first
///
enum DemoConfig {
    static let maymayID = "CCzIbGtUs3RyB4GYI5AP7Lw4nKI2"
    static let evelynID = "QaKSg1Piy1UHyqVDGTezNNvWEc02"

    static func isDemoPair(_ a: String, _ b: String) -> Bool {
        (a == maymayID && b == evelynID) || (a == evelynID && b == maymayID)
    }
}

enum SessionSide: String {
    case a, b
    var other: SessionSide { self == .a ? .b : .a }
}

struct SessionTurn: Identifiable {
    let id: Int
    let title: String            // "Affirmative Constructive"
    let duration: TimeInterval   // seconds
    let floor: SessionSide       // who is speaking (or asking, in cross-ex)
    let floorLabel: String       // role of the person with the floor
    let otherLabel: String       // role of the other person
    let floorTip: String
    let otherTip: String
}

enum SessionStructure {

    /// 1.0 = full-length debate (32 min). 0.5 = half-length (16 min).
    static let debateTimeScale = 0.5
    static let interviewTurnSeconds: TimeInterval = 7 * 60
    static let speechTurnSeconds: TimeInterval = 10 * 60

    // MARK: - Turn schedules

    static func turns(for mode: Session.Mode) -> [SessionTurn] {
        switch mode {
        case .debate:    return debateTurns()
        case .interview: return interviewTurns()
        case .speech:    return speechTurns()
        }
    }

    static func totalMinutes(for mode: Session.Mode) -> Int {
        Int((turns(for: mode).reduce(0) { $0 + $1.duration } / 60).rounded())
    }

    private static func debateTurns() -> [SessionTurn] {
        let s = debateTimeScale
        func t(_ i: Int, _ title: String, _ minutes: Double, floor: SessionSide,
               floorTip: String, otherTip: String, asking: Bool = false) -> SessionTurn {
            let floorSide = floor == .a ? "Affirmative" : "Negative"
            let otherSide = floor == .a ? "Negative" : "Affirmative"
            return SessionTurn(
                id: i, title: title, duration: minutes * 60 * s, floor: floor,
                floorLabel: asking ? "\(floorSide) · Questioning" : "\(floorSide) · Speaking",
                otherLabel: asking ? "\(otherSide) · Answering" : "\(otherSide) · Listening",
                floorTip: floorTip, otherTip: otherTip)
        }
        return [
            t(0, "Affirmative Constructive", 6, floor: .a,
              floorTip: "Define the question and present your main arguments.",
              otherTip: "Listen and note weak points to attack."),
            t(1, "Cross-Examination by Negative", 3, floor: .b,
              floorTip: "Ask short, pointed questions that expose gaps.",
              otherTip: "Answer directly and briefly. Don't over-explain.", asking: true),
            t(2, "Negative Constructive", 7, floor: .b,
              floorTip: "Present your case and respond to the Affirmative.",
              otherTip: "Listen and note what you need to rebuild."),
            t(3, "Cross-Examination by Affirmative", 3, floor: .a,
              floorTip: "Ask short, pointed questions that expose gaps.",
              otherTip: "Answer directly and briefly. Don't over-explain.", asking: true),
            t(4, "First Affirmative Rebuttal", 4, floor: .a,
              floorTip: "Answer the Negative's attacks and rebuild your case.",
              otherTip: "Listen for dropped arguments."),
            t(5, "Negative Rebuttal", 6, floor: .b,
              floorTip: "Extend your best arguments and explain why you win.",
              otherTip: "Listen and prepare your final response."),
            t(6, "Second Affirmative Rebuttal", 3, floor: .a,
              floorTip: "Give your final summary of why the Affirmative wins.",
              otherTip: "Listen. This is the last speech."),
        ]
    }

    private static func interviewTurns() -> [SessionTurn] {
        func t(_ i: Int, interviewee: SessionSide) -> SessionTurn {
            SessionTurn(
                id: i, title: "Round \(i + 1): Interview", duration: interviewTurnSeconds,
                floor: interviewee,
                floorLabel: "Interviewee", otherLabel: "Interviewer",
                floorTip: "Answer out loud like it's the real thing. Use specific examples.",
                otherTip: "Ask questions, listen closely, and follow up on vague answers.")
        }
        return [t(0, interviewee: .b), t(1, interviewee: .a)]
    }

    private static func speechTurns() -> [SessionTurn] {
        func t(_ i: Int, speaker: SessionSide) -> SessionTurn {
            SessionTurn(
                id: i, title: "Round \(i + 1): Speech", duration: speechTurnSeconds,
                floor: speaker,
                floorLabel: "Speaker", otherLabel: "Listener",
                floorTip: "Speak to your partner as if they were your audience.",
                otherTip: "Your job is to listen. Note one thing that worked and one to improve.")
        }
        return [t(0, speaker: .a), t(1, speaker: .b)]
    }

    // MARK: - Sessions against the AI

    static let aiQuestionAndAnswerSeconds: TimeInterval = 3 * 60

    /// Turns for a session against the AI. The user always holds seat `a` and the AI
    /// plays the other part, so formats built for two people taking turns are cut down
    /// to the user's side: you're the one interviewed, and the one giving the speech.
    /// - Debate: the full debate schedule.
    /// - Interview: one round, the AI interviews you.
    /// - Speech: your speech, then a short Q&A where the AI asks about it.
    static func aiTurns(for mode: Session.Mode) -> [SessionTurn] {
        switch mode {
        case .debate:
            return debateTurns()
        case .interview:
            return [SessionTurn(
                id: 0, title: "Interview", duration: interviewTurnSeconds, floor: .a,
                floorLabel: "Interviewee", otherLabel: "Interviewer",
                floorTip: "Answer out loud like it's the real thing. Use specific examples.",
                otherTip: "Ask questions and follow up on vague answers.")]
        case .speech:
            return [
                SessionTurn(
                    id: 0, title: "Your Speech", duration: speechTurnSeconds, floor: .a,
                    floorLabel: "Speaker", otherLabel: "Audience",
                    floorTip: "Speak to Tuxley as if it were your audience. Tap \"I'm done\" when you finish.",
                    otherTip: "Listen quietly."),
                SessionTurn(
                    id: 1, title: "Audience Q&A", duration: aiQuestionAndAnswerSeconds, floor: .a,
                    floorLabel: "Speaker · Answering", otherLabel: "Audience · Asking",
                    floorTip: "Answer each question clearly and briefly.",
                    otherTip: "Ask about the speech."),
            ]
        }
    }

    // MARK: - Sides

    /// Random assignment, written once to the session when it becomes active.
    /// Returns [userId: "a" | "b"].
//    static func assignSides(participants: [String]) -> [String: String] {
//        var roles: [String: String] = [:]
//        for (i, id) in participants.shuffled().enumerated() {
//            roles[id] = i == 0 ? SessionSide.a.rawValue : SessionSide.b.rawValue
//        }
//        return roles
//    }
    static func assignSides(participants: [String], mode: Session.Mode? = nil) -> [String: String] {
        // DEMO: Maymay is always side "a" (Affirmative, speaks first) in debates
        if mode == .debate, participants.contains(DemoConfig.maymayID) {
            var roles: [String: String] = [:]
            for id in participants {
                roles[id] = id == DemoConfig.maymayID ? SessionSide.a.rawValue : SessionSide.b.rawValue
            }
            return roles
        }

        var roles: [String: String] = [:]
        for (i, id) in participants.shuffled().enumerated() {
            roles[id] = i == 0 ? SessionSide.a.rawValue : SessionSide.b.rawValue
        }
        return roles
    }

    /// Reads the stored side. Falls back to a deterministic rule (sorted IDs) so
    /// both phones still agree if `roles` is missing on an older session.
    static func side(for userId: String, in session: Session) -> SessionSide {
        side(forUserID: userId, roles: session.roles, participants: session.participants)
    }

    /// Same as `side(for:in:)` but from primitives, so callers that only have the raw
    /// Firestore fields (e.g. `RecordingFinisher`) can resolve a side without a `Session`.
    static func side(forUserID userID: String, roles: [String: String]?, participants: [String]) -> SessionSide {
        if let raw = roles?[userID], let side = SessionSide(rawValue: raw) {
            return side
        }
        return participants.sorted().first == userID ? .a : .b
    }

    // MARK: - Per-turn analysis

    /// Interview and speech are two-turn, two-person formats where each side is the
    /// active speaker (the "floor") for exactly one turn, so their analysis should be
    /// scored on that turn only. Debates (scored head-to-head) and AI sessions are not.
    static func isPerUserScored(_ session: Session) -> Bool {
        session.opponentType == .human
            && session.participants.count == 2
            && (session.mode == .interview || session.mode == .speech)
    }

    /// The clip-relative time window during which `side` had the floor, so analysis can
    /// trim a clip to that person's speaking turn. Interview/speech have exactly two
    /// turns, so there's a single internal boundary (start of turn 1) = `turnStartedAt`;
    /// mapped into the clip via `clipStart`. Returns nil (→ analyze the whole clip) for
    /// other modes, or when the session ended before the second turn began.
    static func speakingWindow(
        mode: Session.Mode,
        side: SessionSide,
        clipStart: Date,
        turnStartedAt: Date?,
        turnIndex: Int?
    ) -> ClosedRange<TimeInterval>? {
        guard mode == .interview || mode == .speech else { return nil }
        let schedule = turns(for: mode)
        guard let floorTurn = schedule.firstIndex(where: { $0.floor == side }) else { return nil }

        // The boundary only exists once turn 1 actually started. If the session ended
        // during turn 0, analyze the whole clip rather than guessing.
        guard (turnIndex ?? 0) >= 1, let turnStart = turnStartedAt else { return nil }

        let boundary = max(0, turnStart.timeIntervalSince(clipStart))
        return floorTurn == 0 ? 0...boundary : boundary...TimeInterval.greatestFiniteMagnitude
    }

    /// Convenience over a full `Session`: the window for `userID`'s speaking turn, or nil
    /// to analyze the whole clip (non per-user session, or missing recording timing).
    static func speakingWindow(for userID: String, in session: Session) -> ClosedRange<TimeInterval>? {
        guard isPerUserScored(session), let clipStart = session.recordingStarts?[userID] else { return nil }
        return speakingWindow(
            mode: session.mode,
            side: side(for: userID, in: session),
            clipStart: clipStart,
            turnStartedAt: session.turnStartedAt,
            turnIndex: session.turnIndex
        )
    }

    // MARK: - Interviewer prompts

    static let interviewQuestions = [
        "Tell me about yourself.",
        "Why are you interested in this role?",
        "Describe a time you faced a difficult challenge. How did you handle it?",
        "Tell me about a time you worked on a team and disagreed with someone.",
        "What is your greatest strength, and how has it helped you?",
        "Describe a mistake you made and what you learned from it.",
        "Tell me about a time you had to learn something quickly.",
        "How do you prioritize when you have too much to do?",
        "Where do you see yourself in five years?",
        "Why should we hire you?",
        "What questions do you have for me?",
    ]
}

// MARK: - Firestore

/// Moves the shared turn pointer forward by one.
/// Safe to call from both phones at once: it only advances if the session is
/// still on `index`, so a double call is a no-op.
func advanceTurn(sessionID: String, from index: Int, turnCount: Int) async throws {
    let db = Firestore.firestore()
    let ref = db.collection("Sessions").document(sessionID)

    _ = try await db.runTransaction { txn, errorPointer in
        let snap: DocumentSnapshot
        do { snap = try txn.getDocument(ref) }
        catch { errorPointer?.pointee = error as NSError; return nil }

        guard let data = snap.data(),
              (data["status"] as? String) == "active",
              (data["turnIndex"] as? Int ?? 0) == index,
              index + 1 < turnCount else { return nil }

        txn.updateData([
            "turnIndex": index + 1,
            // server time so both phones measure from the same moment
            "turnStartedAt": FieldValue.serverTimestamp()
        ], forDocument: ref)
        return nil
    }
}
