//
//  FirestoreProfileRepository.swift
//  Sonora
//
//  Created by Evelyn on 11/27/26.
//

import FirebaseFirestore

/// Profile fields (full name, bio, topics, stats) live on the account document,
/// Users/{uid}, next to the fields `User` reads (username, email, streak).
/// Field names don't clash, and username/email are shared by both.
@MainActor
final class FirestoreProfileRepository: ProfileRepository {
    private static let collectionName = "Users"
    /// Where profiles were saved before they moved into Users. Read once per account
    /// and copied over, so profiles made before the move aren't lost.
    private static let legacyCollectionName = "users"

    private let db = Firestore.firestore()

    func fetchProfile(userId: String) async throws -> UserProfile {
        let snapshot = try await db.collection(Self.collectionName).document(userId).getDocument()
        guard let account = snapshot.data() else {
            throw NSError(domain: "FirestoreProfileRepository", code: 404,
                          userInfo: [NSLocalizedDescriptionKey: "Profile not found"])
        }

        // No profile fields yet: an account made before profiles moved into Users.
        if account["fullName"] == nil,
           let legacy = try? await db.collection(Self.legacyCollectionName).document(userId).getDocument().data() {
            // The old profile is the user's latest edit, so it wins; the account fills any gaps.
            let profile = UserProfile(firestoreData: legacy.merging(account) { old, _ in old }, id: userId)
            try? await saveProfile(profile)
            return profile
        }

        return UserProfile(firestoreData: account, id: userId)
    }

    /// Merges into the account document, so streak and other account fields are kept.
    func saveProfile(_ profile: UserProfile) async throws {
        let ref = db.collection(Self.collectionName).document(profile.id)
        try ref.setData(from: profile, merge: true)
        // Keep friend search in step with a changed username or email.
        try await ref.setData(UserService.searchKeys(username: profile.username, email: profile.email),
                              merge: true)
    }
}

extension UserProfile {
    /// Builds a profile from a Users document. Missing fields get defaults, since
    /// accounts made before profiles moved into Users only have username and email.
    init(firestoreData data: [String: Any], id: String) {
        self.init(
            id: id,
            fullName: data["fullName"] as? String ?? "",
            username: data["username"] as? String ?? "",
            email: data["email"] as? String ?? "",
            phoneNumber: data["phoneNumber"] as? String ?? "",
            bio: data["bio"] as? String ?? "",
            totalSessions: data["totalSessions"] as? Int ?? 0,
            totalSpeakingSeconds: data["totalSpeakingSeconds"] as? Int ?? 0,
            masteredTopics: data["masteredTopics"] as? [String] ?? [],
            challengingTopics: data["challengingTopics"] as? [String] ?? [],
            modes: data["modes"] as? [String] ?? [],
            pronouns: data["pronouns"] as? String ?? "",
            totalDrills: data["totalDrills"] as? Int ?? 0
        )
    }
}
