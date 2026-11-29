//
//  NewPostView.swift
//  Sonora
//

import SwiftUI

/// Sheet for writing a post and choosing who can see it. Used for plain updates and,
/// with a prefilled `draft`, for sharing something (a badge, later a drill or session),
/// where the caption is optional.
struct NewPostView: View {
    let postService: any PostServicing
    var title = "New post"
    /// What's being shared (kind, pill, linked ID). Plain update by default.
    var draft = NewPost(content: "")
    var onPosted: (Post) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var visibility: PostVisibility = .friends
    @State private var isPosting = false
    @State private var errorMessage: String?

    private var isSharingSomething: Bool { draft.kind != .manual }

    private var canPost: Bool {
        guard !isPosting else { return false }
        return isSharingSomething || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                if let snapshot = draft.snapshot {
                    Text(snapshot)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(HomeColor.text)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(HomeColor.yellow, in: Capsule())
                }

                TextField(isSharingSomething ? "Add a caption (optional)" : "What did you practice today?",
                          text: $text, axis: .vertical)
                    .lineLimit(4...8)
                    .padding(14)
                    .background(.white, in: RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(HomeColor.border))

                VStack(alignment: .leading, spacing: 8) {
                    Text("Who can see this")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(HomeColor.inactive)
                    Picker("Who can see this", selection: $visibility) {
                        Text("Friends").tag(PostVisibility.friends)
                        Text("Everyone").tag(PostVisibility.everyone)
                    }
                    .pickerStyle(.segmented)
                }

                if let errorMessage {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }

                Spacer(minLength: 0)
            }
            .padding(20)
            .background(HomeColor.background.ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await post() }
                    } label: {
                        if isPosting { ProgressView() } else { Text("Post").bold() }
                    }
                    .disabled(!canPost)
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func post() async {
        isPosting = true
        errorMessage = nil
        defer { isPosting = false }
        do {
            var newPost = draft
            newPost.content = text
            newPost.visibility = visibility
            let post = try await postService.createPost(newPost)
            onPosted(post)
            dismiss()
        } catch {
            errorMessage = "Couldn't share your post. Try again."
        }
    }
}
