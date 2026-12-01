//
//  PartnerFeedback.swift
//  Sonora
//
//  Created by Shreeya Garg on 12/1/26.
//
//

import SwiftUI
import FirebaseFirestore

// MARK: - Model

struct PartnerFeedback: Equatable {
    let rating: Int
    let tags: [String]
    let comment: String
    let createdAt: Date
}

// MARK: - Store (one-time fetch, no listener)

enum PartnerFeedbackStore {
    /// Feedback your partner left ABOUT `aboutUserID` for this session.
    /// Reads `Sessions/{sessionID}/feedback` where `opponentId == aboutUserID`.
    /// Returns the most recent one, or nil if none exists (or the read fails).
    static func latest(sessionID: String, aboutUserID: String) async -> PartnerFeedback? {
        let ref = Firestore.firestore()
            .collection("Sessions").document(sessionID)
            .collection("Feedback")

        do {
            let snapshot = try await ref
                .whereField("opponentId", isEqualTo: aboutUserID)
                .getDocuments()
            print("PartnerFeedback: \(snapshot.documents.count) docs for \(aboutUserID) in \(sessionID)")

            return snapshot.documents
                .compactMap { doc -> PartnerFeedback? in
                    let data = doc.data()
                    guard let rating = (data["rating"] as? NSNumber)?.intValue, rating > 0 else {
                        print("PartnerFeedback: skipped \(doc.documentID), bad rating: \(String(describing: data["rating"]))")
                        return nil
                    }
                    return PartnerFeedback(
                        rating: min(rating, 5),
                        tags: data["tags"] as? [String] ?? [],
                        comment: (data["comment"] as? String ?? "")
                            .trimmingCharacters(in: .whitespacesAndNewlines),
                        createdAt: (data["createdAt"] as? Timestamp)?.dateValue() ?? .distantPast
                    )
                }
                .max { $0.createdAt < $1.createdAt }
        } catch {
            print("PartnerFeedback fetch failed: \(error)")
            return nil
        }
    }}

// MARK: - Card

struct PartnerFeedbackCard: View {
    let feedback: PartnerFeedback

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "person.2.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(FeedbackColor.plum)
                    .frame(width: 34, height: 34)
                    .background(FeedbackColor.lavender, in: Circle())

                VStack(alignment: .leading, spacing: 3) {
                    Text("Your partner's take")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(FeedbackColor.plum)
                    HStack(spacing: 2) {
                        ForEach(1...5, id: \.self) { star in
                            Image(systemName: star <= feedback.rating ? "star.fill" : "star")
                                .font(.system(size: 12))
                                .foregroundStyle(
                                    star <= feedback.rating ? FeedbackColor.orange : FeedbackColor.lavender
                                )
                        }
                    }
                }

                Spacer(minLength: 0)

                Text("\(feedback.rating)/5")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(FeedbackColor.plum)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(FeedbackColor.lavenderLight, in: Capsule())
            }

            if !feedback.tags.isEmpty {
                PartnerFlowLayout(spacing: 8) {
                    ForEach(feedback.tags, id: \.self) { tag in
                        Text(tag)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(FeedbackColor.plum)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(FeedbackColor.lavenderLight, in: Capsule())
                    }
                }
            }

            if !feedback.comment.isEmpty {
                HStack(alignment: .top, spacing: 10) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(FeedbackColor.lavender)
                        .frame(width: 3)
                    Text(feedback.comment)
                        .font(.system(size: 13))
                        .foregroundStyle(FeedbackColor.plum)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .feedbackCard()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Partner feedback, \(feedback.rating) out of 5 stars")
    }
}

// MARK: - Wrapping layout for tag pills

private struct PartnerFlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, usedWidth: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                y += rowHeight + spacing
                x = 0
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            usedWidth = max(usedWidth, x - spacing)
        }
        return CGSize(width: usedWidth, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                y += rowHeight + spacing
                x = bounds.minX
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: .unspecified)
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
