import SwiftUI

struct OpponentFeedbackSheet: View {
    let sessionId: String
    let raterId: String
    let opponentName: String

    var mode: Session.Mode = .debate
    var onFinish: () -> Void

    @State private var rating = 0
    @State private var selectedTags: Set<String> = []
    @State private var comment = ""
    @State private var isSubmitting = false
    @State private var errorMessage: String?

    private var copy: FeedbackCopy {
        FeedbackCopy(mode: mode, partnerName: opponentName)
    }

    private var canSubmit: Bool {
        rating > 0 && !selectedTags.isEmpty && !isSubmitting
    }

    // Soft tints built from the HomeColor palette
    private let paleOlive = Color(hex: 0xE6EED8)
    private let paleLavender = Color(hex: 0xEDEBF8)
    private let paleOrange = Color(hex: 0xF9E8D9)

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header
                    ratingCard
                    tagsCard
                    commentCard

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.red)
                            .padding(.horizontal, 4)
                    }

                    submitButton

                    Text("Your feedback helps make every practice session better.")
                        .font(.system(size: 12))
                        .foregroundStyle(HomeColor.inactive)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .padding(.bottom, 20)
                }
                .padding(.horizontal, 20)
                .padding(.top, 24)
            }
            .background(HomeColor.background.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
        }
        .interactiveDismissDisabled()
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                Text("How was your partner?")
                    .font(.system(size: 27, weight: .bold, design: .rounded))
                    .foregroundStyle(HomeColor.purple)

                Text("Share your experience with \(opponentName). Your feedback helps everyone grow.")
                    .font(.system(size: 14))
                    .foregroundStyle(HomeColor.text.opacity(0.65))
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)

            Tuxley(mood: rating > 0 ? TuxleyMood(score: rating * 20) : .wave)
                .padding(10)
                .frame(width: 76, height: 76)
                .background(HomeColor.lavender, in: Circle())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 12)
    }

    // MARK: - Rating

    // MARK: - Rating
    private var ratingCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            cardHeader(
                icon: "star.fill",
                chipFill: paleLavender,
                iconColor: HomeColor.purple,
                title: "Rate your experience",
                subtitle: copy.ratingDescription
            )

            VStack(spacing: 10) {
                HStack(spacing: 0) {
                    ForEach(1...5, id: \.self) { star in
                        Button {
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.65)) {
                                rating = star
                            }
                        } label: {
                            Image(systemName: star <= rating ? "star.fill" : "star")
                                .font(.system(size: 32))
                                .foregroundStyle(
                                    star <= rating
                                        ? HomeColor.purple
                                        : HomeColor.lavender
                                )
                                .frame(maxWidth: .infinity)
                                .scaleEffect(star == rating ? 1.12 : 1)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(star) out of 5 stars")
                    }
                }

                if rating > 0 {
                    Text(copy.ratingLabels[rating - 1])
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(HomeColor.purple)
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
        }
        .feedbackCard()
    }

    // MARK: - Tags

    private var tagsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            cardHeader(
                icon: "hand.thumbsup.fill",
                chipFill: paleOlive,
                iconColor: Color(hex: 0x5E7A3A),
                title: "What stood out?",
                subtitle: "Select all that describe your experience."
            )

            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 9),
                    GridItem(.flexible(), spacing: 9)
                ],
                alignment: .leading,
                spacing: 9
            ) {
                ForEach(Array(copy.tags.enumerated()), id: \.element) { index, tag in
                    tagButton(tag, index: index)
                }
            }

            if selectedTags.isEmpty {
                Text("Choose at least one.")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(HomeColor.inactive)
            }
        }
        .feedbackCard()
    }

    private func tagButton(_ tag: String, index: Int) -> some View {
        let isSelected = selectedTags.contains(tag)
        let green = Color(hex: 0x718747)

        return Button {
            withAnimation(.easeInOut(duration: 0.16)) {
                if isSelected {
                    selectedTags.remove(tag)
                } else {
                    selectedTags.insert(tag)
                }
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 14, weight: .semibold))

                Text(tag)
                    .font(.system(size: 12, weight: .semibold))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 0)
            }
            .foregroundStyle(isSelected ? Color.white : green)
            .padding(.horizontal, 11)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                isSelected
                    ? green
                    : Color(hex: 0xE6EED8),
                in: RoundedRectangle(cornerRadius: 13)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 13)
                    .stroke(
                        green.opacity(isSelected ? 0 : 0.2),
                        lineWidth: 1
                    )
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - Comment

    private var commentCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            cardHeader(
                icon: "heart.fill",
                chipFill: paleOrange,
                iconColor: HomeColor.orange,
                title: "Help them grow",
                subtitle: "A little encouragement or constructive advice can go a long way."
            )

            ZStack(alignment: .topLeading) {
                if comment.isEmpty {
                    Text(copy.commentPrompt)
                        .font(.system(size: 13))
                        .foregroundStyle(HomeColor.inactive)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 14)
                        .allowsHitTesting(false)
                }

                TextEditor(text: $comment)
                    .font(.system(size: 14))
                    .foregroundStyle(HomeColor.text)
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 7)
                    .frame(minHeight: 110)
                    .background(Color.clear)
            }
            .background(paleOrange.opacity(0.6), in: RoundedRectangle(cornerRadius: 13))
            .overlay {
                RoundedRectangle(cornerRadius: 13)
                    .stroke(HomeColor.orange.opacity(0.3), lineWidth: 1)
            }
        }
        .feedbackCard()
    }

    // MARK: - Submit

    private var submitButton: some View {
        Button {
            Task { await submit() }
        } label: {
            HStack(spacing: 10) {
                if isSubmitting {
                    ProgressView().tint(.white)
                } else {
                    Text("Submit Feedback")
                    Image(systemName: "arrow.right")
                        .font(.system(size: 13, weight: .bold))
                        .frame(width: 28, height: 28)
                        .background(
                            canSubmit ? HomeColor.olive : Color.white.opacity(0.25),
                            in: Circle()
                        )
                }
            }
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 54)
            .background(
                HomeColor.purple.opacity(canSubmit ? 1 : 0.45),
                in: RoundedRectangle(cornerRadius: 16)
            )
        }
        .buttonStyle(.plain)
        .disabled(!canSubmit)
    }

    // MARK: - Shared pieces

    private func cardHeader(
        icon: String,
        chipFill: Color,
        iconColor: Color,
        title: String,
        subtitle: String
    ) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(iconColor)
                .frame(width: 34, height: 34)
                .background(chipFill, in: Circle())

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .foregroundStyle(HomeColor.purple)

                Text(subtitle)
                    .font(.system(size: 13))
                    .foregroundStyle(HomeColor.inactive)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Tag colors (olive, lavender-purple, yellow, orange)

    private func tagAccent(_ index: Int) -> Color {
        switch index % 4 {
        case 0: return Color(hex: 0x7C8F45)
        case 1: return HomeColor.purple
        case 2: return Color(hex: 0x5E7A3A)
        default: return Color(hex: 0x6C67A8)
        }
    }

    private func tagTint(_ index: Int) -> Color {
        switch index % 4 {
        case 0: return paleOlive
        case 1: return paleLavender
        case 2: return paleOlive
        default: return paleLavender
        }
    }

    // MARK: - Submit action

    private func submit() async {
        guard canSubmit else { return }

        isSubmitting = true
        errorMessage = nil
        defer { isSubmitting = false }

        do {
            try await submitOpponentFeedback(
                userId: raterId,
                sessionID: sessionId,
                rating: rating,
                tags: Array(selectedTags).sorted(),
                comment: comment.trimmingCharacters(in: .whitespacesAndNewlines)
            )

            onFinish()
        } catch {
            errorMessage = "Couldn't save your feedback. Please try again."
        }
    }
}

private extension View {
    func feedbackCard() -> some View {
        padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard(cornerRadius: 20)
    }
}

// MARK: - Mode-specific copy

private struct FeedbackCopy {
    let ratingDescription: String
    let ratingLabels: [String]
    let tags: [String]
    let commentPrompt: String

    init(mode: Session.Mode, partnerName: String) {
        ratingLabels = [
            "Needs improvement",
            "Could be better",
            "Good experience",
            "Great experience",
            "Excellent partner!"
        ]

        switch mode {
        case .debate:
            ratingDescription = "How was your experience debating \(partnerName)?"
            tags = [
                "Good sport",
                "Challenging",
                "Respectful",
                "Strong arguments",
                "Would debate again"
            ]
            commentPrompt = "What did your partner do well? Is there anything they could improve for next time?"

        case .interview:
            ratingDescription = "How was your interview practice with \(partnerName)?"
            tags = [
                "Asked good questions",
                "Thoughtful answers",
                "Respectful",
                "Helpful feedback",
                "Would practice again"
            ]
            commentPrompt = "What did your partner do well? What could make your next practice session even better?"

        case .speech:
            ratingDescription = "How was presenting with \(partnerName)?"
            tags = [
                "Attentive listener",
                "Supportive",
                "Respectful",
                "Clear delivery",
                "Would practice again"
            ]
            commentPrompt = "What did your partner do well? What could they improve for the next session?"
        }
    }
}

