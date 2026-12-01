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
        // Same count as their Past sessions; UserProgress only counts analyzed sessions.
        let sessionCount = try? await SessionHistoryService.completedSessionCount(userID: userId)
        let level = XPService.level(for: progress?.lifetimeXP ?? 0)
        // Best-effort: security rules may not let you read other people's friendships.
        let friendCount = try? await acceptedFriendshipCount(for: userId)
        // Their sessions may not be readable; fall back to the stored total.
        let speakingSeconds = (try? await SpeakingTimeService.totalSeconds(userId: userId))
            ?? Double(profile.totalSpeakingSeconds)

        return ProfileDisplayData(
            userId: userId,
            displayName: profile.fullName.isEmpty ? profile.username : profile.fullName,
            pronouns: profile.pronouns,
            initials: profile.initials,
            drills: "\(progress?.completedDrills ?? 0)",
            sessions: "\(sessionCount ?? progress?.completedSessions ?? 0)",
            friends: friendCount.map { "\($0)" } ?? "–",
            // Same numbering as your own profile (ProfileViewModel.levelText).
            level: "\((level.tier - 1) * 10 + level.level)",
            xpProgress: "\(level.xpIntoLevel)/\(level.xpForLevel)",
            streak: "\(streak) Day\(streak == 1 ? "" : "s")",
            speakingTime: SpeakingTimeService.format(speakingSeconds),
            bio: profile.bio
        )
    }

    func status(with userId: String) async throws -> FriendRelationship {
        guard let uid = Auth.auth().currentUser?.uid else { throw FriendshipError.notSignedIn }
        let documents = try await pairDocuments(with: userId)

        if documents.contains(where: { Self.status(of: $0) == .accepted }) { return .friends }
        // An incoming request wins over a crossed outgoing one: accepting it settles both.
        if documents.contains(where: { Self.isPending($0, from: userId, to: uid) }) { return .requestReceived }
        if documents.contains(where: { Self.isPending($0, from: uid, to: userId) }) { return .requestSent }
        return .none
    }

    // MARK: Actions
    // sendRequest(to:) and acceptRequest(fromUser:) are FriendshipService's own methods.
    // The rest delete the matching documents between the pair; the security rules check
    // who may do what.

    func cancelRequest(to userId: String) async throws {
        guard let uid = Auth.auth().currentUser?.uid else { throw FriendshipError.notSignedIn }
        try await deleteDocuments(with: userId) { Self.isPending($0, from: uid, to: userId) }
    }

    func acceptRequest(from userId: String) async throws {
        try await acceptRequest(fromUser: userId)
    }

    func declineRequest(from userId: String) async throws {
        guard let uid = Auth.auth().currentUser?.uid else { throw FriendshipError.notSignedIn }
        try await deleteDocuments(with: userId) { Self.isPending($0, from: userId, to: uid) }
    }

    func removeFriend(_ userId: String) async throws {
        try await deleteDocuments(with: userId) { Self.status(of: $0) == .accepted }
    }

    // MARK: Lists

    func friends() async throws -> [FriendSummary] {
        guard let uid = Auth.auth().currentUser?.uid else { throw FriendshipError.notSignedIn }
        let ids = try await fetchFriends().compactMap { $0.otherUserId(for: uid) }
        return await summaries(for: Self.unique(ids))
    }

    func incomingRequests() async throws -> [FriendSummary] {
        let requests = try await fetchIncomingRequests()
        return await summaries(for: Self.unique(requests.map(\.requesterId)))
    }

    /// People you've asked who haven't asked you back. A crossed request (they asked you
    /// too) shows only under Incoming, where accepting it clears both.
    func outgoingRequests() async throws -> [FriendSummary] {
        async let outgoing = fetchOutgoingRequests()
        async let incoming = fetchIncomingRequests()
        let askedMe = Set(try await incoming.map(\.requesterId))
        let ids = try await outgoing.map(\.receiverId).filter { !askedMe.contains($0) }
        return await summaries(for: Self.unique(ids))
    }

    // MARK: Helpers

    /// Deletes the friendship documents with `userId` that match, in one write.
    private func deleteDocuments(with userId: String,
                                 where matches: (DocumentSnapshot) -> Bool) async throws {
        let matching = try await pairDocuments(with: userId).filter(matches)
        guard !matching.isEmpty else { return }
        let batch = Firestore.firestore().batch()
        matching.forEach { batch.deleteDocument($0.reference) }
        try await batch.commit()
    }

    private static func unique(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }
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
