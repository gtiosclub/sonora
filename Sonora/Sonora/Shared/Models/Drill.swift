//
//  Drill.swift
//  Sonora
//
//  Created by Yada Phongadulyasook on 9/21/26.
//


//Drill Model: skill, sub-skill, mode, difficulty, prompt, topic, success criteria, drill results, duration, source session, date, id, userId, transcript
import Foundation

struct Drill: Identifiable, Equatable, Codable {
    // MARK: MANDATORY
    var id: String
    var userId: String
    // MARK: MANDATORY
    
    //basic info from the drill session
    var transcript: String
    var summary: String
    var mode: Session.Mode
    var date: Date
    var duration: Double
    
    //how to determine improvement
    var successCriteria: String
    var results: String
    
    //skill that the drill focused on and how much it leveled up
    var skill: Skill
    var subSkill: String
    var improvement: Int
    var difficulty: String
    
    //notate which session it's from (nil for a starter drill)
    var sourceSession: Session?
    var topic: Topics?
    var prompt: String
    
    
    var taskType: DrillTaskType?
    /// rawValue of the drill type for any mode (DrillTaskType, InterviewDrillType, PresentationDrillType)
    var drillKind: String? = nil

    /// The recorded response in storage (a RecordingUploader path, e.g.
    /// "drills/{uid}/{id}.mov"). nil for drills saved before recordings were kept,
    /// or when the upload failed.
    var recordingPath: String? = nil
    /// true = video (.mov), false = audio only (.m4a).
    var recordingIsVideo: Bool? = nil

    /// All four skill scores of the recorded response. nil for drills saved before
    /// this was kept (their scores are only in `results`) and for unrecorded drills.
    var scores: SessionScores? = nil
    

}
