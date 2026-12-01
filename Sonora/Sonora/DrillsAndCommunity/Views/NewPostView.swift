//
//  NewPostView.swift
//  Sonora
//

import SwiftUI

/// Sheet for writing a post and choosing who can see it. Used for plain updates (which
/// can attach a session, drill or badge) and, with a prefilled `draft`, for sharing
/// something, where the caption is optional.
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
    /// A session, drill or badge the user attached here (plain posts only).
    @State private var attachment: NewPost?
    /// Which kind of thing the attach sheet lists (nil = closed).
    @State private var pickingKind: PostAttachmentKind?

    /// The post as it stands: the draft passed in, or what the user attached.
    private var currentDraft: NewPost { attachment ?? draft }
    private var isSharingSomething: Bool { currentDraft.kind != .manual }
    /// Plain posts can have something attached; shares already carry theirs.
    private var canAttach: Bool { draft.kind == .manual }

    private var canPost: Bool {
        guard !isPosting else { return false }
        return isSharingSomething || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                TextField(isSharingSomething ? "Add a caption (optional)" : "What did you practice today?",
                          text: $text, axis: .vertical)
                    .lineLimit(4...8)
                    .padding(14)
                    .background(.white, in: RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(HomeColor.border))

                if let snapshot = currentDraft.snapshot {
                    HStack(spacing: 6) {
                        Text(snapshot)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(HomeColor.text)
                            .lineLimit(1)
                        if attachment != nil {
                            Button {
                                attachment = nil
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(HomeColor.text.opacity(0.6))
                            }
                            .accessibilityLabel("Remove attachment")
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(HomeColor.yellow, in: Capsule())
                }

                if canAttach {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(attachment == nil ? "Attach" : "Replace attachment")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(HomeColor.inactive)
                        HStack(spacing: 8) {
                            ForEach(PostAttachmentKind.allCases, id: \.self) { kind in
                                Button {
                                    pickingKind = kind
                                } label: {
                                    Label(kind.title, systemImage: kind.icon)
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(HomeColor.purple)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 9)
                                        .background(.white, in: Capsule())
                                        .overlay(Capsule().stroke(HomeColor.border))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Attach a \(kind.title.lowercased())")
                            }
                        }
                    }
                }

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
        .presentationDetents(canAttach ? [.medium, .large] : [.medium])
        .sheet(item: $pickingKind) { kind in
            PostAttachmentPicker(kind: kind) { attachment = $0 }
        }
    }

    private func post() async {
        isPosting = true
        errorMessage = nil
        defer { isPosting = false }
        do {
            var newPost = currentDraft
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
