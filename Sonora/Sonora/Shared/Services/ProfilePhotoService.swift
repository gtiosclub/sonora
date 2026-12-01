//
//  ProfilePhotoService.swift
//  Sonora
//
//  Profile photos everyone can see. A picked photo is uploaded to Supabase storage
//  ("avatars/{uid}/{uuid}.jpg" in the recordings bucket) and its path saved on the
//  user's doc (Users/{uid}.photoPath). Anyone's photo is then loaded from there, so it
//  shows on posts, the leaderboard and other people's phones, and survives reinstalls.
//  ProfilePhotoStore keeps a local copy of your own photo for instant display.
//

import SwiftUI
import FirebaseAuth
import FirebaseFirestore

@MainActor
enum ProfilePhotoService {
    /// Posted with the user id as `object` when that user's photo changes.
    static let didChange = Notification.Name("ProfilePhotoService.didChange")

    /// Photos found, by user id (nil = checked, has no photo).
    private static var cache: [String: UIImage?] = [:]
    /// When each user was last checked, so users without a photo aren't re-read
    /// every time a row appears.
    private static var checkedAt: [String: Date] = [:]
    private static var inFlight: [String: Task<UIImage?, Never>] = [:]
    private static let recheckAfter: TimeInterval = 5 * 60

    /// The photo already loaded for a user, if any (no network).
    static func cached(for userId: String) -> UIImage? {
        cache[userId] ?? nil
    }

    /// A user's photo, or nil if they haven't set one. Cached; concurrent calls for
    /// the same user share one load.
    static func photo(for userId: String) async -> UIImage? {
        if let checked = checkedAt[userId], Date().timeIntervalSince(checked) < recheckAfter {
            return cache[userId] ?? nil
        }
        if let task = inFlight[userId] { return await task.value }

        let task = Task { await fetch(userId: userId) }
        inFlight[userId] = task
        let photo = await task.value
        inFlight[userId] = nil
        cache[userId] = photo
        checkedAt[userId] = Date()
        return photo
    }

    /// Saves a new photo for the signed-in user: shown here straight away, then
    /// uploaded and recorded on their user doc.
    static func upload(_ image: UIImage, userId: String) async throws {
        let resized = image.resizedForAvatar()
        ProfilePhotoStore.save(resized, for: userId)
        cache[userId] = resized
        checkedAt[userId] = Date()
        NotificationCenter.default.post(name: didChange, object: userId)

        try await uploadToStorage(resized, userId: userId)
    }

    // MARK: Private

    private static func uploadToStorage(_ image: UIImage, userId: String) async throws {
        guard let data = image.jpegData(compressionQuality: 0.8) else { return }
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("avatar-\(UUID().uuidString).jpg")
        try data.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }

        // A new name each time: storage keeps files, and a fresh path means nobody
        // is shown an old cached copy.
        let path = "avatars/\(userId)/\(UUID().uuidString).jpg"
        try await RecordingUploader.upload(file: file, path: path, contentType: "image/jpeg")
        try await Firestore.firestore().collection("Users").document(userId)
            .setData(["photoPath": path], merge: true)
    }

    private static func fetch(userId: String) async -> UIImage? {
        let isMe = userId == Auth.auth().currentUser?.uid
        let doc = try? await Firestore.firestore().collection("Users").document(userId).getDocument()
        let path = (doc?.data()?["photoPath"] as? String).flatMap { $0.isEmpty ? nil : $0 }

        if let path,
           let url = try? await RecordingUploader.download(path: path),
           let data = try? Data(contentsOf: url),
           let image = UIImage(data: data) {
            if isMe { ProfilePhotoStore.save(image, for: userId) }
            return image
        }

        // Your own photo picked before photos were uploaded: show it, and upload it
        // now so everyone else sees it too.
        if isMe, let local = ProfilePhotoStore.load(for: userId) {
            if doc != nil, path == nil {
                Task {
                    do { try await uploadToStorage(local, userId: userId) }
                    catch { print("Uploading existing profile photo failed: \(error)") }
                }
            }
            return local
        }
        return nil
    }
}

private extension UIImage {
    /// At most 600 points on the long side, so avatars stay small to upload and load.
    func resizedForAvatar(maxSide: CGFloat = 600) -> UIImage {
        let longest = max(size.width, size.height)
        guard longest > maxSide else { return self }
        let scale = maxSide / longest
        let target = CGSize(width: size.width * scale, height: size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            draw(in: CGRect(origin: .zero, size: target))
        }
    }
}

/// A user's profile photo in a circle, or `placeholder` (their initials) until it
/// loads or when they have none. Updates when the photo changes.
struct UserAvatar<Placeholder: View>: View {
    let userId: String?
    var size: CGFloat = 40
    @ViewBuilder var placeholder: Placeholder

    @State private var photo: UIImage?

    var body: some View {
        Group {
            if let photo {
                Image(uiImage: photo)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(Circle())
            } else {
                placeholder
            }
        }
        .task(id: userId) { await load() }
        .onReceive(NotificationCenter.default.publisher(for: ProfilePhotoService.didChange)) { note in
            guard let userId, note.object as? String == userId else { return }
            photo = ProfilePhotoService.cached(for: userId)
        }
    }

    private func load() async {
        guard let userId, !userId.isEmpty else { photo = nil; return }
        photo = ProfilePhotoService.cached(for: userId)
        photo = await ProfilePhotoService.photo(for: userId)
    }
}
