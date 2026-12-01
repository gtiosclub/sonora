//
//  PostServicing.swift
//  Sonora
//
//  The interface the feed screens use for posts, cheers and comments, plus an
//  in-memory sample version for previews. The Firestore version is PostService.
//

import Foundation

enum PostError: LocalizedError {
    case notSignedIn
    case emptyContent
    case notFound
    case notAuthor

    var errorDescription: String? {
        switch self {
        case .notSignedIn:  return "You need to be signed in."
        case .emptyContent: return "Write something first."
        case .notFound:     return "That post couldn't be found."
        case .notAuthor:    return "You can only delete your own posts and comments."
        }
    }
}

/// What the app passes in to create a post. The service fills in the author,
/// time, cheers and comment count.
struct NewPost {
    var content: String
    var kind: PostKind = .manual
    var visibility: PostVisibility = .friends
    /// Pill label, e.g. "Cut the Filler Words · 92/100".
    var snapshot: String? = nil
    var drillId: String? = nil
    var sessionId: String? = nil
    var badgeId: String? = nil
    /// A drill recording to attach (see Drill.recordingPath).
    var recordingPath: String? = nil
    var recordingIsVideo: Bool? = nil
}

protocol PostServicing {
    /// Saves a post by the signed-in user. A manual post needs content; a drill, badge
    /// or session post can go without a caption.
    func createPost(_ newPost: NewPost) async throws -> Post
    /// Deletes one of the signed-in user's posts, with its comments.
    func deletePost(id: String) async throws

    /// The feed, newest first. `.friends`: the signed-in user's and their friends'
    /// posts. `.everyone`: those plus anyone's posts shared with everyone.
    func feed(limit: Int, scope: FeedScope) async throws -> [Post]
    /// One user's posts, newest first. Friends see all of them; anyone else sees
    /// only the ones shared with everyone.
    func posts(by userId: String) async throws -> [Post]

    /// Cheers the post, or takes the cheer back. Returns true if it's now cheered.
    func toggleCheer(postId: String) async throws -> Bool

    /// A post's comments, oldest first.
    func comments(postId: String) async throws -> [Comment]
    func addComment(postId: String, text: String) async throws -> Comment
    /// Deletes one of the signed-in user's comments.
    func deleteComment(postId: String, commentId: String) async throws
}

/// Sorts posts newest first. A post whose server time hasn't arrived yet counts as now.
nonisolated func newestFirst(_ a: Post, _ b: Post) -> Bool {
    (a.date ?? .distantFuture) > (b.date ?? .distantFuture)
}

// MARK: - Sample version (previews / offline dev)
//
// In-memory and stateful: creating, cheering and commenting really change the posts.
// Create one instance and share it, or the state resets.

actor MockPostService: PostServicing {
    static let me = "me"

    private var posts: [Post]
    private var commentsByPost: [String: [Comment]]

    init() {
        let now = Date()
        posts = [
            Post(id: "p1", userId: "1", authorName: "Joe Shmow",
                 cheers: (1...12).map { "fan\($0)" }, commentCount: 1,
                 date: now.addingTimeInterval(-2 * 3600), visibility: .friends,
                 content: "Yay no more stuttering", kind: .drillCompleted,
                 snapshot: "Cut the Filler Words · 92/100",
                 associatedDrillId: "d1", associatedSessionId: nil, associatedBadgeID: nil),
            Post(id: "p2", userId: "2", authorName: "Ada Lovelace",
                 cheers: (1...12).map { "fan\($0)" }, commentCount: 0,
                 date: now.addingTimeInterval(-3 * 3600), visibility: .everyone,
                 content: "", kind: .drillCompleted,
                 snapshot: "Vocal variety · 67/100",
                 associatedDrillId: "d2", associatedSessionId: nil, associatedBadgeID: nil),
        ]
        commentsByPost = [
            "p1": [Comment(id: "c1", userId: "2", authorName: "Ada Lovelace",
                           text: "So proud of you!", date: now.addingTimeInterval(-3600))]
        ]
    }

    func createPost(_ newPost: NewPost) async throws -> Post {
        let content = newPost.content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty || newPost.kind != .manual else { throw PostError.emptyContent }
        let post = Post(id: UUID().uuidString, userId: Self.me, authorName: "You",
                        cheers: [], commentCount: 0, date: Date(), visibility: newPost.visibility,
                        content: content, kind: newPost.kind, snapshot: newPost.snapshot,
                        associatedDrillId: newPost.drillId, associatedSessionId: newPost.sessionId,
                        associatedBadgeID: newPost.badgeId,
                        recordingPath: newPost.recordingPath,
                        recordingIsVideo: newPost.recordingIsVideo)
        posts.append(post)
        return post
    }

    func deletePost(id: String) async throws {
        guard let post = posts.first(where: { $0.id == id }) else { throw PostError.notFound }
        guard post.userId == Self.me else { throw PostError.notAuthor }
        posts.removeAll { $0.id == id }
        commentsByPost[id] = nil
    }

    func feed(limit: Int, scope: FeedScope) async throws -> [Post] {
        let shown = scope == .everyone ? posts : posts.filter { $0.visibility != .everyone || $0.userId == Self.me }
        return Array(shown.sorted(by: newestFirst).prefix(limit))
    }

    func posts(by userId: String) async throws -> [Post] {
        posts.filter { $0.userId == userId }.sorted(by: newestFirst)
    }

    func toggleCheer(postId: String) async throws -> Bool {
        guard let i = posts.firstIndex(where: { $0.id == postId }) else { throw PostError.notFound }
        if posts[i].cheers.contains(Self.me) {
            posts[i].cheers.removeAll { $0 == Self.me }
            return false
        }
        posts[i].cheers.append(Self.me)
        return true
    }

    func comments(postId: String) async throws -> [Comment] {
        commentsByPost[postId] ?? []
    }

    func addComment(postId: String, text: String) async throws -> Comment {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw PostError.emptyContent }
        guard let i = posts.firstIndex(where: { $0.id == postId }) else { throw PostError.notFound }
        let comment = Comment(id: UUID().uuidString, userId: Self.me, authorName: "You",
                              text: text, date: Date())
        commentsByPost[postId, default: []].append(comment)
        posts[i].commentCount += 1
        return comment
    }

    func deleteComment(postId: String, commentId: String) async throws {
        guard let comment = commentsByPost[postId]?.first(where: { $0.id == commentId }) else {
            throw PostError.notFound
        }
        guard comment.userId == Self.me else { throw PostError.notAuthor }
        commentsByPost[postId]?.removeAll { $0.id == commentId }
        if let i = posts.firstIndex(where: { $0.id == postId }) { posts[i].commentCount -= 1 }
    }
}

/// Whose posts the Community feed shows.
enum FeedScope: String, CaseIterable, Hashable {
    case friends, everyone

    var title: String {
        switch self {
        case .friends: "Friends"
        case .everyone: "Everyone"
        }
    }
}
