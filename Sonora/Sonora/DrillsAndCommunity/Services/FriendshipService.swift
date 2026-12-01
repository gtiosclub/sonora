//
//  FriendshipService.swift
//  Sonora
//
//  Created by Jocelyn Chen on 10/27/26.
//

import Foundation
import FirebaseAuth
import FirebaseFirestore

enum FriendshipError: LocalizedError {
    case notSignedIn
    case invalidUser
    case alreadyExists
    case notFound
    case unavailable

    var errorDescription: String? {
        switch self {
        case .notSignedIn:   return "You need to be signed in."
        case .invalidUser:   return "You can't do that with yourself."
        case .alreadyExists: return "A request or friendship already exists."
        case .notFound:      return "Friendship not found."
        case .unavailable:   return "That action isn't available."
        }
    }
}

final class FriendshipService {
    private let db = Firestore.firestore()
    private var collection: CollectionReference { db.collection("friendships") }

    private var currentUserId: String? { Auth.auth().currentUser?.uid }

    /// Same sorted-pair ID the security rules expect: A_B == B_A.
    static func pairId(_ a: String, _ b: String) -> String {
        [a, b].sorted().joined(separator: "_")
    }

    // MARK: - 1. Send request

    /// Sends a friend request, or, when they've already sent you one, accepts theirs:
    /// both of you asked, so you become friends instead of leaving two crossed requests.
    /// Sending again while your request is still pending does nothing.
    func sendRequest(to receiverId: String) async throws {
        guard let uid = currentUserId else { throw FriendshipError.notSignedIn }
        guard receiverId != uid else { throw FriendshipError.invalidUser }

        let existing = try await pairDocuments(with: receiverId)
        if existing.contains(where: { Self.status(of: $0) == .blocked }) { throw FriendshipError.unavailable }
        if existing.contains(where: { Self.status(of: $0) == .accepted }) { throw FriendshipError.alreadyExists }
        if existing.contains(where: { Self.isPending($0, from: receiverId, to: uid) }) {
            try await acceptRequest(fromUser: receiverId)
            return
        }
        if existing.contains(where: { Self.isPending($0, from: uid, to: receiverId) }) { return }

        // In a transaction, because their request can land between the check above and
        // this write: then this accepts theirs rather than overwriting it with ours.
        let ref = collection.document(Self.pairId(uid, receiverId))
        _ = try await db.runTransaction { txn, errorPointer -> Any? in
            let snapshot: DocumentSnapshot
            do { snapshot = try txn.getDocument(ref) }
            catch { errorPointer?.pointee = error as NSError; return nil }

            if snapshot.exists {
                if Self.isPending(snapshot, from: receiverId, to: uid) {
                    txn.updateData([
                        "status": CommunityFriendshipStatus.accepted.rawValue,
                        "updatedAt": FieldValue.serverTimestamp()
                    ], forDocument: ref)
                }
                return nil   // anything else already there is left as it is
            }
            txn.setData([
                "requesterId": uid,
                "receiverId": receiverId,
                "participants": [uid, receiverId],
                "status": CommunityFriendshipStatus.pending.rawValue,
                "blockedBy": NSNull(),
                "createdAt": FieldValue.serverTimestamp(),
                "updatedAt": FieldValue.serverTimestamp()
            ], forDocument: ref)
            return nil
        }
    }

    /// Accepts `otherId`'s request and, in the same write, deletes any request the current
    /// user sent them (so it leaves their Outgoing list) and any duplicate pending ones.
    func acceptRequest(fromUser otherId: String) async throws {
        guard let uid = currentUserId else { throw FriendshipError.notSignedIn }
        let documents = try await pairDocuments(with: otherId)
        let pairPath = collection.document(Self.pairId(uid, otherId)).path
        let incoming = documents.filter { Self.isPending($0, from: otherId, to: uid) }
        // Keep the pair document when it's the incoming one (that's the one status reads).
        guard let accepted = incoming.first(where: { $0.reference.path == pairPath }) ?? incoming.first
        else { throw FriendshipError.notFound }

        let batch = db.batch()
        batch.updateData([
            "status": CommunityFriendshipStatus.accepted.rawValue,
            "updatedAt": FieldValue.serverTimestamp()
        ], forDocument: accepted.reference)
        for document in documents
        where document.reference.path != accepted.reference.path && Self.status(of: document) == .pending {
            batch.deleteDocument(document.reference)
        }
        try await batch.commit()
    }

    // MARK: - 2. Accept (pending -> accepted)

    func acceptRequest(friendshipId: String) async throws {
        guard currentUserId != nil else { throw FriendshipError.notSignedIn }

        // Rules enforce: only the receiver, and only while pending.
        try await collection.document(friendshipId).updateData([
            "status": CommunityFriendshipStatus.accepted.rawValue,
            "updatedAt": FieldValue.serverTimestamp()
        ])
    }

    // MARK: - 3. Block

    func block(userId targetId: String) async throws {
        guard let uid = currentUserId else { throw FriendshipError.notSignedIn }
        guard targetId != uid else { throw FriendshipError.invalidUser }

        let ref = collection.document(Self.pairId(uid, targetId))
        let snapshot = try await ref.getDocument()

        if snapshot.exists {
            if let existing = try? snapshot.data(as: CommunityFriendship.self),
               existing.status == .blocked, existing.blockedBy != uid {
                throw FriendshipError.unavailable
            }
            try await ref.updateData([
                "status": CommunityFriendshipStatus.blocked.rawValue,
                "blockedBy": uid,
                "updatedAt": FieldValue.serverTimestamp()
            ])
        } else {
            try await ref.setData([
                "requesterId": uid,
                "receiverId": targetId,
                "participants": [uid, targetId],
                "status": CommunityFriendshipStatus.blocked.rawValue,
                "blockedBy": uid,
                "createdAt": FieldValue.serverTimestamp(),
                "updatedAt": FieldValue.serverTimestamp()
            ])
        }
    }

    // MARK: - 4. Delete (unfriend / cancel / decline / unblock)

    func delete(friendshipId: String) async throws {
        guard currentUserId != nil else { throw FriendshipError.notSignedIn }
        // Rules enforce: participants only, and only the blocker can remove a block.
        try await collection.document(friendshipId).delete()
    }

    // MARK: - Reading

    /// Every friendship document between the current user and `otherId`. Normally just
    /// the pair document (pairId), but documents saved under other IDs are included so
    /// a crossed or duplicate request can't be missed.
    func pairDocuments(with otherId: String) async throws -> [DocumentSnapshot] {
        guard let uid = currentUserId else { throw FriendshipError.notSignedIn }
        let snapshot = try await collection
            .whereField("participants", arrayContains: uid)
            .getDocuments()
        return snapshot.documents.filter {
            ($0.get("participants") as? [String])?.contains(otherId) == true
        }
    }

    static func status(of document: DocumentSnapshot) -> CommunityFriendshipStatus? {
        (document.get("status") as? String).flatMap(CommunityFriendshipStatus.init(rawValue:))
    }

    static func isPending(_ document: DocumentSnapshot, from requester: String, to receiver: String) -> Bool {
        status(of: document) == .pending
            && document.get("requesterId") as? String == requester
            && document.get("receiverId") as? String == receiver
    }

    /// All friendships (any status) involving the current user.
    func fetchMyFriendships() async throws -> [CommunityFriendship] {
        guard let uid = currentUserId else { throw FriendshipError.notSignedIn }
        let snapshot = try await collection
            .whereField("participants", arrayContains: uid)
            .getDocuments()
        return try snapshot.documents.map { try $0.data(as: CommunityFriendship.self) }
    }

    // MARK: - 5. Get all friends (accepted)

    /// Accepted friendships for the current user.
    func fetchFriends() async throws -> [CommunityFriendship] {
        try await fetchMyFriendships().filter { $0.status == .accepted }
    }

    // MARK: - 6. Get friend requests

    /// Pending requests other people sent to the current user.
    func fetchIncomingRequests() async throws -> [CommunityFriendship] {
        guard let uid = currentUserId else { throw FriendshipError.notSignedIn }
        let snapshot = try await collection
            .whereField("receiverId", isEqualTo: uid)
            .whereField("status", isEqualTo: CommunityFriendshipStatus.pending.rawValue)
            .getDocuments()
        return try snapshot.documents.map { try $0.data(as: CommunityFriendship.self) }
    }

    /// Pending requests the current user sent that haven't been answered yet.
    func fetchOutgoingRequests() async throws -> [CommunityFriendship] {
        guard let uid = currentUserId else { throw FriendshipError.notSignedIn }
        let snapshot = try await collection
            .whereField("requesterId", isEqualTo: uid)
            .whereField("status", isEqualTo: CommunityFriendshipStatus.pending.rawValue)
            .getDocuments()
        return try snapshot.documents.map { try $0.data(as: CommunityFriendship.self) }
    }

    // MARK: - 7. Check if A has blocked B

    /// True only if `blockerId` is the one who blocked `blockedId`.
    func hasBlocked(blocker blockerId: String, blocked blockedId: String) async throws -> Bool {
        let snapshot = try await collection
            .document(Self.pairId(blockerId, blockedId))
            .getDocument()
        guard snapshot.exists,
              let friendship = try? snapshot.data(as: CommunityFriendship.self) else { return false }
        return friendship.status == .blocked && friendship.blockedBy == blockerId
    }

    /// Convenience: has the current user blocked this person?
    func hasBlockedUser(_ userId: String) async throws -> Bool {
        guard let uid = currentUserId else { throw FriendshipError.notSignedIn }
        return try await hasBlocked(blocker: uid, blocked: userId)
    }
}
