//
//  CommentsView.swift
//  Sonora
//

import SwiftUI

/// Sheet with a post's comments and a box to add one. Long-press your own comment to delete it.
struct CommentsView: View {
    let post: Post
    let postService: any PostServicing
    let currentUserId: String?
    /// +1 / -1 so the post card's count stays in step.
    var onCountChange: (Int) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var comments: [Comment] = []
    @State private var isLoading = true
    @State private var draft = ""
    @State private var isSending = false
    @State private var errorMessage: String?

    private var canSend: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isSending
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        if isLoading {
                            ProgressView().tint(HomeColor.purple).frame(maxWidth: .infinity)
                        } else if comments.isEmpty {
                            VStack(spacing: 14) {
                                TuxelyImage(name: "Hmm")
                                    .frame(width: 100, height: 110)
                                Text("No comments yet. Be the first!")
                                    .font(.subheadline)
                                    .foregroundStyle(HomeColor.inactive)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.top, 30)
                        }
                        ForEach(comments) { comment in
                            commentRow(comment)
                        }
                    }
                    .padding(20)
                }

                if let errorMessage {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .padding(.horizontal, 20)
                }

                HStack(spacing: 10) {
                    TextField("Add a comment", text: $draft, axis: .vertical)
                        .lineLimit(1...4)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(.white, in: RoundedRectangle(cornerRadius: 18))
                        .overlay(RoundedRectangle(cornerRadius: 18).stroke(HomeColor.border))
                    Button {
                        Task { await send() }
                    } label: {
                        Image(systemName: "paperplane.fill")
                            .foregroundStyle(.white)
                            .frame(width: 40, height: 40)
                            .background(canSend ? HomeColor.purple : HomeColor.purple.opacity(0.4), in: Circle())
                    }
                    .disabled(!canSend)
                    .accessibilityLabel("Send comment")
                }
                .padding(12)
            }
            .background(HomeColor.background.ignoresSafeArea())
            .navigationTitle("Comments")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .task { await load() }
    }

    private func commentRow(_ comment: Comment) -> some View {
        HStack(alignment: .top, spacing: 10) {
            UserAvatar(userId: comment.userId, size: 32) {
                InitialsAvatar(name: comment.authorName, size: 32, fill: HomeColor.lavender)
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(comment.userId == currentUserId ? "You" : comment.authorName)
                        .font(.system(size: 14, weight: .semibold))
                    Text(timeAgo(comment.date))
                        .font(.caption)
                        .foregroundStyle(HomeColor.inactive)
                }
                Text(comment.text)
                    .font(.system(size: 14))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(HomeColor.text)
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .contextMenu {
            if comment.userId == currentUserId {
                Button("Delete comment", systemImage: "trash", role: .destructive) {
                    Task { await delete(comment) }
                }
            }
        }
    }

    private func load() async {
        defer { isLoading = false }
        do {
            comments = try await postService.comments(postId: post.id)
        } catch {
            errorMessage = "Couldn't load comments."
        }
    }

    private func send() async {
        isSending = true
        errorMessage = nil
        defer { isSending = false }
        do {
            let comment = try await postService.addComment(postId: post.id, text: draft)
            comments.append(comment)
            draft = ""
            onCountChange(1)
        } catch {
            errorMessage = "Couldn't post your comment. Try again."
        }
    }

    private func delete(_ comment: Comment) async {
        do {
            try await postService.deleteComment(postId: post.id, commentId: comment.id)
            comments.removeAll { $0.id == comment.id }
            onCountChange(-1)
        } catch {
            errorMessage = "Couldn't delete the comment. Try again."
        }
    }
}
