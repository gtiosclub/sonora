//
//  Post.swift
//  Sonora
//
//  Created by Yada Phongadulyasook on 11/28/26.
//

import Foundation
import FirebaseFirestore

/// What a post is about.
enum PostKind: String, Codable {
    case manual             // written by the user, nothing attached
    case drillCompleted
    case badgeEarned
    case sessionCompleted
}

/// Who can see a post.
enum PostVisibility: String, Codable {
    case friends            // only the poster's friends
    case everyone
}

struct Post: Identifiable, Equatable, Codable {
    var id: String
    var userId: String //id of user who posted
    /// The poster's display name when they posted (full name, or username if empty),
    /// so the feed can show it without loading every author. Not updated on rename.
    var authorName: String
    var cheers: [String] //string of user ids
    /// Comments live in the sub-collection Posts/{id}/Comments; this is their count for the card.
    var commentCount: Int
    /// Set by Firestore when the post is saved (leave nil when creating),
    /// so posts sort by the server's clock, not each phone's.
    @ServerTimestamp var date: Date?
    var visibility: PostVisibility
    var content: String
    var kind: PostKind
    /// Short label for what's attached, shown as a pill on the post,
    /// e.g. "Cut the Filler Words · 92/100". nil for a manual post.
    var snapshot: String?
    var associatedDrillId: String?
    var associatedSessionId: String?
    var associatedBadgeID: String?
    /// A drill recording shared with the post (a RecordingUploader path), if any.
    var recordingPath: String? = nil
    /// true = video, false = audio only.
    var recordingIsVideo: Bool? = nil
}

struct Comment: Identifiable, Equatable, Codable {
    var id: String
    var userId: String //id of user who posted
    /// The commenter's display name when they commented (see Post.authorName).
    var authorName: String
    var text: String
    /// Set by Firestore when the comment is saved (leave nil when creating).
    @ServerTimestamp var date: Date?
}
