//
//  Session.swift
//  Sonora
//
//  Created by Shreeya Garg on 9/13/26.
//

import Foundation
import FirebaseFirestore

struct Session: Identifiable, Codable, Equatable {
    var id: String
    var participants: [String]  // array of userIDs
    var status: Status
    var acceptedBy: [String]  // array of userIDs to keep track of who has accepted the session
    var aIOpponent: AIOpponent?
    var mode: Mode
    var opponentType: OpponentType
    var startTime: Date?  // when the session becomes active
    var createdAt: Date // when a pending session is created

    var durationSeconds: Double?
    var topic: Topics?
    var sessionSkillScore: SessionSkillScore?
    /// Per-participant scores, keyed by userID. Used by debates (two people, two
    /// scores); solo sessions leave this nil and use `sessionSkillScore`.
    var userScores: [String: SessionSkillScore]? = nil
    /// Winning debater's userID, mirrored from the DebateReport so history rows can show
    /// a win/loss badge without loading the full report. Empty string = tie/undecided;
    /// nil = not a debate or analyzed before this was stored.
    var debateWinnerUserID: String? = nil
    var summary: String?
    var prompt: String?
    var analysis: String?
    var scores: [Int]? //analysis subteams scores
    
    var video: String?               // merged file with both partner's video / audio
    /// Each participant's own clip: userID -> storage path. RecordingFinisher writes
    /// these as `videos.{uid}`, which Firestore stores as a map, not an array.
    var videos: [String: String]?
    var transcript: String? // transcript of the video
    
    var roles: [String: String]?
    var turnIndex: Int?
    var turnStartedAt: Date?
    /// When each participant's own clip started recording, keyed by userID. Written by
    /// `RecordingFinisher` from the recording device's Agora start times. Used to map a
    /// turn boundary (`turnStartedAt`) into an offset within each clip, so interview and
    /// speech analysis can score only the turn where that person had the floor.
    var recordingStarts: [String: Date]? = nil

    /// The skill scores for one participant. Debates store a per-user map
    /// (`userScores`); solo sessions use the single `sessionSkillScore`. Falls back to
    /// the single field so existing solo reads keep working unchanged.
    func skillScore(for userID: String?) -> SessionSkillScore? {
        if let userID, let perUser = userScores?[userID] { return perUser }
        return sessionSkillScore
    }
    enum Mode: String, Codable {
        case interview, debate, speech

        var speechType: SpeechType {
            switch self {
            case .interview: .interview
            case .debate:    .debate
            case .speech:    .presentation
            }
        }
    }
    
    enum Status: String, Codable {
        case active, pending, deleted, completed
        case declined
    }
    
    enum OpponentType: String, Codable {
        case human, ai
    }
    
}
struct WaitingUser: Codable, Identifiable {
    @DocumentID var id: String?
    var userId: String
    var mode: String
    var joinedAt: Date?
    var topic: DebateTopic?
}




