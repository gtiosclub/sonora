//
//  FirestoreProfileRepository.swift
//  Sonora
//
//  Created by Evelyn on 11/27/26.
//

import FirebaseFirestore

@MainActor
final class FirestoreProfileRepository: ProfileRepository {
    private static let collectionName = "users"

    private let db = Firestore.firestore()

    func fetchProfile(userId: String) async throws -> UserProfile {
        let snapshot = try await db.collection(Self.collectionName).document(userId).getDocument()
        guard snapshot.exists else {
            throw NSError(domain: "FirestoreProfileRepository", code: 404,
                          userInfo: [NSLocalizedDescriptionKey: "Profile not found"])
        }
        return try snapshot.data(as: UserProfile.self)
    }

    func saveProfile(_ profile: UserProfile) async throws {
        try db.collection(Self.collectionName).document(profile.id).setData(from: profile, merge: true)
        try await UserService.updateSearchKeys(for: .init(
            userId: profile.id, username: profile.username,
            email: profile.email, lastLogin: Date(),
            streak: 0, streakFreezes: 0, pastDrills: []))
    }
}
