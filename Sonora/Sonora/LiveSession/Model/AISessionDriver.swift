//
//  AISessionDriver.swift
//  Sonora
//
//  What `AISessionView` needs from whatever runs an AI session, so one screen can show
//  both kinds:
//  - `AIOpponentViewModel`: a live Realtime voice call (interview, AI audience).
//  - `TurnBasedDebateModel`: the debate, run turn by turn (record the user, write the
//    AI's reply, read it aloud).
//

import Foundation

@MainActor
protocol AISessionDriver: AnyObject, Observable {
    var status: AIOpponentViewModel.Status { get }
    var turns: [SessionTurn] { get }
    var turnIndex: Int { get }
    var turnStartedAt: Date { get }
    var turn: SessionTurn { get }
    /// True when the AI has the floor this round.
    var isAITurn: Bool { get }
    /// True while the AI's voice is playing.
    var isAISpeaking: Bool { get }
    var isMuted: Bool { get }
    /// Called once when the last round ends.
    var onFinished: (() -> Void)? { get set }

    /// A line under the prompt saying what's happening right now ("Tuxley is thinking…"),
    /// or nil to show nothing extra.
    var phaseText: String? { get }
    /// The main button under the controls. `finishTitle` is the mode's wording for
    /// ending the session on the last round.
    func turnButtonTitle(finishTitle: String) -> String
    func turnButtonTapped()
    /// An extra, smaller button (e.g. "End this round" during cross-examination), or nil.
    var secondaryButtonTitle: String? { get }
    func secondaryButtonTapped()

    func start(persona: Persona, topic: DebateTopic?) async
    func advance(from index: Int)
    func stop()
    func toggleMute()
    /// Everything both sides said, for saving on the session. Waits for any turn that's
    /// still being transcribed.
    func savedTranscript() async -> [[String: String]]
}

// MARK: - Realtime sessions keep their original behavior

extension AIOpponentViewModel: AISessionDriver {
    var phaseText: String? { nil }

    func turnButtonTitle(finishTitle: String) -> String {
        let last = turnIndex == turns.count - 1
        return isAITurn ? "Skip to next round" : (last ? finishTitle : "I'm done · Next round")
    }

    func turnButtonTapped() { advance(from: turnIndex) }

    var secondaryButtonTitle: String? { canAskNextQuestion ? "Next question" : nil }
    func secondaryButtonTapped() { askNextQuestion() }

    func savedTranscript() async -> [[String: String]] { transcriptRecords }
}
