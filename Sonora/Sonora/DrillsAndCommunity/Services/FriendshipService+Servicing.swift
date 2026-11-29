//
//  FriendshipService+Servicing.swift
//  Sonora
//
//  Connects the Firestore FriendshipService to FriendshipServicing, the interface the
//  friend screens use (Friends list, Friend requests, other people's profiles), so the
//  app shows real friends instead of MockFriendshipService's sample people.
//

import Foundation
import FirebaseAuth
import FirebaseFirestore

extension FriendshipService: FriendshipServicing {

    // MARK: Other users

    /// Another user's profile as the profile screens show it: profile fields and streak
    /// from Users/{uid}, counts and XP from UserProgress/{uid}.
    func publicProfile(userId: String) async throws -> ProfileDisplayData {
        let snapshot = try await Firestore.firestore().collection("Users").document(userId).getDocument()
        guard let data = snapshot.data() else { throw FriendshipError.notFound }

        let profile = UserProfile(firestoreData: data, id: userId)
        let streak = data["streak"] as? Int ?? 0
        let progress = try? await UserProgressService.fetch(for: userId)
        let level = XPService.level(for: progress?.lifetimeXP ?? 0)
        // Best-effort: security rules may not let you read other people's friendships.
        let friendCount = try? await acceptedFriendshipCount(for: userId)

        return ProfileDisplayData(
            userId: userId,
            displayName: profile.fullName.isEmpty ? profile.username : profile.fullName,
            pronouns: profile.pronouns,
            initials: profile.initials,
            drills: "\(progress?.completedDrills ?? 0)",
            sessions: "\(progress?.completedSessions ?? 0)",
            friends: friendCount.map { "\($0)" } ?? "–",
            level: "T\(level.tier) L\(level.level)",
            xpProgress: "\(level.xpIntoLevel)/\(level.xpForLevel)",
            streak: "\(streak) day\(streak == 1 ? "" : "s")",
            bio: profile.bio,
            mastered: profile.masteredTopics,
            challenging: profile.challengingTopics
        )
    }

    func status(with userId: String) async throws -> FriendRelationship {
        guard let uid = Auth.auth().currentUser?.uid else { throw FriendshipError.notSignedIn }
        let snapshot = try await Firestore.firestore().collection("friendships")
            .document(Self.pairId(uid, userId))
            .getDocument()
        guard snapshot.exists,
              let friendship = try? snapshot.data(as: CommunityFriendship.self) else { return .none }

        switch friendship.status {
        case .accepted: return .friends
        case .pending: return friendship.requesterId == uid ? .requestSent : .requestReceived
        case .blocked: return .none
        }
    }

    // MARK: Actions
    // sendRequest(to:) is FriendshipService's own method. The rest act on the pair's
    // friendship document; the security rules check who may do what.

    func cancelRequest(to userId: String) async throws {
        try await delete(friendshipId: pairId(with: userId))
    }

    func acceptRequest(from userId: String) async throws {
        try await acceptRequest(friendshipId: pairId(with: userId))
    }

    func declineRequest(from userId: String) async throws {
        try await delete(friendshipId: pairId(with: userId))
    }

    func removeFriend(_ userId: String) async throws {
        try await delete(friendshipId: pairId(with: userId))
    }

    // MARK: Lists

    func friends() async throws -> [FriendSummary] {
        guard let uid = Auth.auth().currentUser?.uid else { throw FriendshipError.notSignedIn }
        let ids = try await fetchFriends().compactMap { $0.otherUserId(for: uid) }
        return await summaries(for: ids)
    }

    func incomingRequests() async throws -> [FriendSummary] {
        let requests = try await fetchIncomingRequests()
        return await summaries(for: requests.map(\.requesterId))
    }

    func outgoingRequests() async throws -> [FriendSummary] {
        let requests = try await fetchOutgoingRequests()
        return await summaries(for: requests.map(\.receiverId))
    }

    // MARK: Helpers

    private func pairId(with userId: String) throws -> String {
        guard let uid = Auth.auth().currentUser?.uid else { throw FriendshipError.notSignedIn }
        return Self.pairId(uid, userId)
    }

    /// Names for a list of users, from their Users documents. Users who can't be
    /// loaded (e.g. a deleted account) are left out.
    private func summaries(for userIds: [String]) async -> [FriendSummary] {
        let search = UserSearchService()
        var result: [FriendSummary] = []
        for id in userIds {
            if let user = try? await search.findUser(id: id) {
                result.append(FriendSummary(id: id, username: user.username, displayName: user.displayName))
            }
        }
        return result.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }

    private func acceptedFriendshipCount(for userId: String) async throws -> Int {
        let snapshot = try await Firestore.firestore().collection("friendships")
            .whereField("participants", arrayContains: userId)
            .whereField("status", isEqualTo: CommunityFriendshipStatus.accepted.rawValue)
            .getDocuments()
        return snapshot.count
    }
}
