//
//  UserSearchService.swift
//  Sonora
//
//  Created by Jocelyn Chen on 11/6/26.
//

import Foundation
import FirebaseFirestore

struct FoundUser: Identifiable, Equatable {
    let id: String          // Firebase UID (the user document's ID)
    let username: String
    let displayName: String
}

/// Finds users by username, phone number, or ID.
final class UserSearchService {

    // Accounts and profiles both live in Users/{uid} (AuthManager, FirestoreProfileRepository,
    // OnboardingService). The old lowercase "users" collection is only read to migrate profiles.
    private static let collectionName = "Users"
    private static let usernameField  = "username"
    private static let emailField     = "email"
    private static let phoneField = "phoneNumber"
    // Lowercase copies written by AuthManager (see UserService.searchKeys).
    private static let usernameKey    = "usernameLowercase"
    private static let emailKey       = "emailLowercase"
    private static let nameFields     = ["fullName", "displayName", "name"]

    // lazy so creating this object doesn't touch Firebase until it's used
    private lazy var db = Firestore.firestore()

    func findUser(username: String) async throws -> FoundUser? {
        let trimmed = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleaned = trimmed.hasPrefix("@") ? String(trimmed.dropFirst()) : trimmed
        return try await findUser(key: Self.usernameKey, fallbackField: Self.usernameField, value: cleaned)
    }

    func findUser(email: String) async throws -> FoundUser? {
        try await findUser(key: Self.emailKey, fallbackField: Self.emailField,
                           value: email.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Matches the phone number as onboarding stores it (digits and a leading "+").
    func findUser(phone: String) async throws -> FoundUser? {
        let normalized = PhoneNumberFormatter.normalize(phone)
        guard !normalized.isEmpty else { return nil }
        let snapshot = try await db.collection(Self.collectionName)
            .whereField(Self.phoneField, isEqualTo: normalized)
            .limit(to: 1)
            .getDocuments()
        return makeFoundUser(from: snapshot)
    }

    /// Look up a user by their UID (used for friends lists).
    func findUser(id: String) async throws -> FoundUser? {
        let doc = try await db.collection(Self.collectionName).document(id).getDocument()
        guard let data = doc.data() else { return nil }
        return makeUser(id: doc.documentID, data: data)
    }

    /// Case-insensitive: matches the lowercase search key first. Accounts that don't
    /// have the key yet (it's backfilled at their next sign-in) are matched on the
    /// original field in its common spellings: as typed, lower, UPPER and Capitalized.
    private func findUser(key: String, fallbackField: String, value: String) async throws -> FoundUser? {
        guard !value.isEmpty else { return nil }
        let lowered = value.lowercased()
        let snapshot = try await db.collection(Self.collectionName)
            .whereField(key, isEqualTo: lowered)
            .limit(to: 1)
            .getDocuments()
        if let user = makeFoundUser(from: snapshot) { return user }

        let spellings = Array(Set([value, lowered, value.uppercased(), lowered.capitalized]))
        let fallback = try await db.collection(Self.collectionName)
            .whereField(fallbackField, in: spellings)
            .getDocuments()
        // `in` can match several spellings; prefer the one typed, then any exact-ignoring-case match.
        let doc = fallback.documents.first { ($0.data()[fallbackField] as? String) == value }
            ?? fallback.documents.first { ($0.data()[fallbackField] as? String)?.lowercased() == lowered }
        return doc.map { makeUser(id: $0.documentID, data: $0.data()) }
    }

    private func makeFoundUser(from snapshot: QuerySnapshot) -> FoundUser? {
        guard let doc = snapshot.documents.first else { return nil }
        return makeUser(id: doc.documentID, data: doc.data())
    }

    private func makeUser(id: String, data: [String: Any]) -> FoundUser {
        let username = data[Self.usernameField] as? String ?? ""
        // Skip empty names: accounts start with fullName "" until it's filled in.
        let name = Self.nameFields
            .compactMap { data[$0] as? String }
            .first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? username
        return FoundUser(id: id, username: username, displayName: name)
    }
}
