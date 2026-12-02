//
//  PostService.swift
//  Sonora
//
//  Posts, cheers and comments in Firestore:
//    Posts/{postId}                     a Post
//    Posts/{postId}/Comments/{commentId} a Comment
//

import Foundation
import FirebaseAuth
import FirebaseFirestore

final class PostService: PostServicing {
    // lazy so creating this object (e.g. in a preview) doesn't touch Firebase until it's used
    private lazy var db = Firestore.firestore()
    private var postsCollection: CollectionReference { db.collection("Posts") }
    private var currentUserId: String? { Auth.auth().currentUser?.uid }

    // MARK: Posting

    func createPost(_ newPost: NewPost) async throws -> Post {
        guard let uid = currentUserId else { throw PostError.notSignedIn }
        let content = newPost.content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty || newPost.kind != .manual else { throw PostError.emptyContent }

        let ref = postsCollection.document()
        let post = Post(
            id: ref.documentID,
            userId: uid,
            authorName: try await displayName(of: uid),
            cheers: [],
            commentCount: 0,
            date: nil, // filled in by Firestore
            visibility: newPost.visibility,
            content: content,
            kind: newPost.kind,
            snapshot: newPost.snapshot,
            associatedDrillId: newPost.drillId,
            associatedSessionId: newPost.sessionId,
            associatedBadgeID: newPost.badgeId,
            recordingPath: newPost.recordingPath,
            recordingIsVideo: newPost.recordingPath == nil ? nil : newPost.recordingIsVideo
        )
        try ref.setData(from: post)
        return post
    }

    func deletePost(id: String) async throws {
        guard let uid = currentUserId else { throw PostError.notSignedIn }
        // Posts are saved under their own id, but fall back to matching the stored
        // `id` field in case a document was created another way.
        var snapshot = try await postsCollection.document(id).getDocument()
        if !snapshot.exists,
           let match = try await postsCollection.whereField("id", isEqualTo: id)
            .limit(to: 1).getDocuments().documents.first {
            snapshot = match
        }
        guard snapshot.exists else { throw PostError.notFound }
        guard snapshot.get("userId") as? String == uid else { throw PostError.notAuthor }
        let ref = snapshot.reference

        // Firestore doesn't delete a document's sub-collections with it, so remove the
        // comments too. Best-effort: a problem there shouldn't stop the post going.
        if let comments = try? await ref.collection("Comments").getDocuments(),
           !comments.documents.isEmpty {
            for chunk in stride(from: 0, to: comments.documents.count, by: 450) {
                let batch = db.batch()
                comments.documents[chunk..<min(chunk + 450, comments.documents.count)]
                    .forEach { batch.deleteDocument($0.reference) }
                try? await batch.commit()
            }
        }
        try await ref.delete()
    }

    // MARK: Reading

    func feed(limit: Int, scope: FeedScope) async throws -> [Post] {
        guard let uid = currentUserId else { throw PostError.notSignedIn }
        let friendIds = (try? await FriendshipService().fetchFriends().compactMap { $0.otherUserId(for: uid) }) ?? []
        let authors = [uid] + friendIds

        // Firestore matches at most 30 values per "in" query. Sorting happens here, not in
        // the query, so no composite index is needed (fine at a club's scale).
        var result: [Post] = []
        for start in stride(from: 0, to: authors.count, by: 30) {
            let chunk = Array(authors[start..<min(start + 30, authors.count)])
            let snapshot = try await postsCollection.whereField("userId", in: chunk).getDocuments()
            result += snapshot.documents.compactMap { try? $0.data(as: Post.self) }
        }

        // "Everyone": posts shared with everyone show up too, friends or not.
        // Best-effort, so a problem here never hides your own and friends' posts.
        if scope == .everyone {
            do {
                let publicPosts = try await postsCollection
                    .whereField("visibility", isEqualTo: PostVisibility.everyone.rawValue)
                    .getDocuments()
                result += publicPosts.documents.compactMap { try? $0.data(as: Post.self) }
            } catch {
                print("Couldn't load public posts: \(error.localizedDescription)")
            }
        }

        // A friend's public post comes back from both queries; keep one.
        var seen = Set<String>()
        result = result.filter { seen.insert($0.id).inserted }
        return Array(result.sorted(by: newestFirst).prefix(limit))
    }

    func posts(by userId: String) async throws -> [Post] {
        guard let uid = currentUserId else { throw PostError.notSignedIn }
        var query: Query = postsCollection.whereField("userId", isEqualTo: userId)
        if userId != uid, try await FriendshipService().status(with: userId) != .friends {
            query = query.whereField("visibility", isEqualTo: PostVisibility.everyone.rawValue)
        }
        let snapshot = try await query.getDocuments()
        return snapshot.documents
            .compactMap { try? $0.data(as: Post.self) }
            .sorted(by: newestFirst)
    }

    // MARK: Cheers

    func toggleCheer(postId: String) async throws -> Bool {
        guard let uid = currentUserId else { throw PostError.notSignedIn }
        let ref = postsCollection.document(postId)
        let snapshot = try await ref.getDocument()
        guard snapshot.exists else { throw PostError.notFound }

        let cheered = (snapshot.get("cheers") as? [String] ?? []).contains(uid)
        // arrayUnion / arrayRemove only touch this user's ID, so other cheers aren't lost.
        try await ref.updateData([
            "cheers": cheered ? FieldValue.arrayRemove([uid]) : FieldValue.arrayUnion([uid])
        ])
        return !cheered
    }

    // MARK: Comments

    func comments(postId: String) async throws -> [Comment] {
        let snapshot = try await postsCollection.document(postId).collection("Comments").getDocuments()
        return snapshot.documents
            .compactMap { try? $0.data(as: Comment.self) }
            .sorted { ($0.date ?? .distantFuture) < ($1.date ?? .distantFuture) }
    }

    func addComment(postId: String, text: String) async throws -> Comment {
        guard let uid = currentUserId else { throw PostError.notSignedIn }
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw PostError.emptyContent }

        let postRef = postsCollection.document(postId)
        let ref = postRef.collection("Comments").document()
        let comment = Comment(id: ref.documentID, userId: uid,
                              authorName: try await displayName(of: uid),
                              text: text, date: nil) // date filled in by Firestore

        // One batch: the comment and the post's count change together (fails if the post is gone).
        let batch = db.batch()
        try batch.setData(from: comment, forDocument: ref)
        batch.updateData(["commentCount": FieldValue.increment(Int64(1))], forDocument: postRef)
        try await batch.commit()
        return comment
    }

    func deleteComment(postId: String, commentId: String) async throws {
        guard let uid = currentUserId else { throw PostError.notSignedIn }
        let postRef = postsCollection.document(postId)
        let ref = postRef.collection("Comments").document(commentId)
        let snapshot = try await ref.getDocument()
        guard snapshot.exists else { throw PostError.notFound }
        guard snapshot.get("userId") as? String == uid else { throw PostError.notAuthor }

        let batch = db.batch()
        batch.deleteDocument(ref)
        batch.updateData(["commentCount": FieldValue.increment(Int64(-1))], forDocument: postRef)
        try await batch.commit()
    }

    // MARK: Helpers

    /// Full name from Users/{uid}, or the username if the full name is empty.
    private func displayName(of userId: String) async throws -> String {
        let data = try await db.collection("Users").document(userId).getDocument().data() ?? [:]
        if let name = data["fullName"] as? String, !name.trimmingCharacters(in: .whitespaces).isEmpty {
            return name
        }
        return data["username"] as? String ?? ""
    }
}
