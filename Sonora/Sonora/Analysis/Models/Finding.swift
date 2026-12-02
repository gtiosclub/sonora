//
//  Finding.swift
//  Sonora
//
//  Created by Judy Hsu on 10/8/26.
//
import Foundation

struct Finding: Codable, Equatable {
    var start: TimeInterval
    var duration: TimeInterval  // 0 for instant things
    var message: String         // "You paused for 2.1 s"

    /// What kind of moment this is, so the UI can title it and give advice.
    /// Optional so older findings (e.g. loaded from Firestore) still decode;
    /// use `resolvedKind` to read it, which falls back to guessing from `message`.
    var kind: Kind? = nil

    /// The word or phrase the finding is about ("um", "I think", a repeated phrase).
    /// Nil for findings that aren't about a specific word (pauses, eye contact, ...).
    var term: String? = nil

    enum Kind: String, Codable, CaseIterable {
        case filler, hedge, pause, rushed, mumble, repetition, lookAway, lowEyeContact, volume, posture, other
    }

    /// `kind` if it was set, otherwise a best guess from the message text.
    var resolvedKind: Kind {
        if let kind { return kind }
        let text = message.lowercased()
        if text.hasPrefix("filler word") { return .filler }
        if text.hasPrefix("hedged") { return .hedge }
        if text.hasPrefix("paused") { return .pause }
        if text.hasPrefix("rushed") { return .rushed }
        if text.contains("mumbled") { return .mumble }
        if text.hasPrefix("repeated phrase") { return .repetition }
        if text.hasPrefix("looked away") { return .lookAway }
        if text.hasPrefix("low eye contact") { return .lowEyeContact }
        if text.hasPrefix("volume") { return .volume }
        if text.hasPrefix("sway") || text.hasPrefix("lean") || text.contains("posture") { return .posture }
        return .other
    }

    /// `term` if it was set, otherwise the first "quoted" text in the message.
    var resolvedTerm: String? {
        if let term { return term }
        let parts = message.split(separator: "\"", omittingEmptySubsequences: false)
        return parts.count >= 3 ? String(parts[1]) : nil
    }
}
