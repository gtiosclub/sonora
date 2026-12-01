import SwiftUI

struct OpponentFeedbackSheet: View {
    let sessionId: String
    let raterId: String
    let opponentName: String
    /// The kind of session, which sets the wording and tags (debate, interview, presentation).
    var mode: Session.Mode = .debate
    var onFinish: () -> Void

    @State private var rating = 0
    @State private var selectedTags: Set<String> = []
    @State private var comment = ""
    @State private var isSubmitting = false
    @State private var errorMessage: String?

    private var copy: FeedbackCopy { FeedbackCopy(mode: mode, partnerName: opponentName) }

    var body: some View {
        NavigationStack {
            Form {
                Section(copy.question) {
                    HStack {
                        ForEach(1...5, id: \.self) { star in
                            Image(systemName: star <= rating ? "star.fill" : "star")
                                .font(.title2)
                                .foregroundStyle(.yellow)
                                .onTapGesture { rating = star }
                        }
                    }
                    .frame(maxWidth: .infinity)
                }

                Section("Tags (optional)") {
                    ForEach(copy.tags, id: \.self) { tag in
                        Button {
                            if selectedTags.contains(tag) {
                                selectedTags.remove(tag)
                            } else {
                                selectedTags.insert(tag)
                            }
                        } label: {
                            HStack {
                                Text(tag)
                                Spacer()
                                if selectedTags.contains(tag) {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                        .foregroundStyle(.primary)
                    }
                }

                Section("Comments (optional)") {
                    TextField(copy.commentPrompt, text: $comment, axis: .vertical)
                        .lineLimit(3...6)
                }

                if let errorMessage {
                    Text(errorMessage).foregroundStyle(.red)
                }
            }
            .navigationTitle(copy.title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Skip", action: onFinish)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Submit") { Task { await submit() } }
                        .disabled(rating == 0 || isSubmitting)
                }
            }
        }
    }

    private func submit() async {
        isSubmitting = true
        defer { isSubmitting = false }

        do {
            // Defined in OpponentFeedbackService.swift
            try await submitOpponentFeedback(
                userId: raterId,
                sessionID: sessionId,
                rating: rating,
                tags: Array(selectedTags).sorted(),
                comment: comment
            )
            onFinish()
        } catch {
            errorMessage = "Couldn't save feedback. Please try again."
        }
    }
}

/// The sheet's wording for each kind of session. A debate partner is an opponent;
/// in interview and presentation practice they're a practice partner.
private struct FeedbackCopy {
    let title: String
    let question: String
    let tags: [String]
    let commentPrompt: String

    init(mode: Session.Mode, partnerName: String) {
        switch mode {
        case .debate:
            title = "Opponent Feedback"
            question = "How was debating \(partnerName)?"
            tags = ["Good sport", "Challenging", "Respectful", "Strong arguments", "Would debate again"]
            commentPrompt = "Anything else about the debate?"
        case .interview:
            title = "Partner Feedback"
            question = "How was your interview practice with \(partnerName)?"
            tags = ["Asked good questions", "Thoughtful answers", "Respectful", "Helpful feedback", "Would practice again"]
            commentPrompt = "Anything else about the interview?"
        case .speech:
            title = "Partner Feedback"
            question = "How was presenting with \(partnerName)?"
            tags = ["Attentive listener", "Supportive", "Respectful", "Clear delivery", "Would practice again"]
            commentPrompt = "Anything else about the presentation?"
        }
    }
}
