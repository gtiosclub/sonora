//
//  SkillProfile.swift
//  Sonora
//
//  Created by Shreeya Garg on 9/13/26.
//


import Foundation

struct SkillProfile: Identifiable, Equatable, Codable {
    var id: String
    var userId: String
    
    //4 dimensions of speaking skills
    var content: Skill
    var clarity: Skill
    var confidence: Skill
    var engaging: Skill

    /// false when none of the user's sessions has a Content score yet, so `content`
    /// is just the starting value and is left out of `overall`. nil (older documents)
    /// counts as true.
    var contentScored: Bool? = nil
    /// How many completed sessions and drills these averages are built from. nil =
    /// never built from practice (the sign-up defaults).
    var sessionCount: Int? = nil
    var drillCount: Int? = nil
    /// The user's overall score, saved with the skills (see `make`). nil on older documents.
    var overallScore: Int? = nil
}

struct Skill: Identifiable, Equatable, Codable {
    var id: String
    var score: Int
    var summary: String
}

extension SkillProfile {
    static func makeNew(userId: String) -> SkillProfile {
        func empty() -> Skill { Skill(id: UUID().uuidString, score: 50, summary: "") }
        func score(pScore: Int) -> Skill { Skill(id: UUID().uuidString, score: pScore, summary: "") }
        return SkillProfile(id: userId, userId: userId,
                            content: empty(), clarity: empty(), confidence: empty(), engaging: empty())
    }
}

// MARK: - Averages from sessions

extension SkillProfile {
    /// The user's overall score (0-100), the number the Profile shows: the same
    /// recency-and-kind weighted average as the skills, of each session's and drill's
    /// own overall (`SessionScorer.overall`). Older documents without it fall back to
    /// the average of the four skills.
    var overall: Int {
        if let overallScore { return overallScore }
        var scores = [clarity.score, confidence.score, engaging.score]
        if contentScored ?? true { scores.append(content.score) }
        return Int((Double(scores.reduce(0, +)) / Double(scores.count)).rounded())
    }

    /// How much one session counts compared with one drill.
    static let sessionWeight = 5.0
    static let drillWeight = 1.0

    /// One scored session or drill. A skill that wasn't scored is nil.
    struct Sample {
        enum Kind { case session, drill }
        var kind: Kind
        var date: Date
        var content: Int?
        var clarity: Int?
        var confidence: Int?
        var engagement: Int?
        /// The item's own overall (`SessionScorer.overall`, with its speech type).
        /// nil for a drill whose full scores aren't known.
        var overall: Int?

        init(session score: SessionSkillScore, date: Date, speechType: SpeechType) {
            kind = .session
            self.date = date
            overall = SessionScorer.overall(for: score, speechType: speechType)
            // 0 = not scored for content (see SessionScoreMapper).
            content = score.content.score > 0 ? score.content.score : nil
            clarity = score.clarity.score
            confidence = score.confidence.score
            engagement = score.engagement.score
        }

        /// nil when the drill has no usable score (e.g. saved without a recording).
        init?(drill: Drill) {
            kind = .drill
            date = drill.date
            if let scores = drill.scores ?? Self.parseScores(drill.results) {
                content = scores.content
                clarity = scores.clarity
                confidence = scores.confidence
                engagement = scores.engagement
                overall = SessionScorer.overall(for: scores, speechType: drill.mode.speechType)
            } else {
                // Only the drilled skill's score is known.
                guard drill.skill.score > 0 else { return nil }
                switch drill.skill.id.lowercased() {
                case "content": content = drill.skill.score
                case "clarity": clarity = drill.skill.score
                case "confidence": confidence = drill.skill.score
                case "engagement", "engaging": engagement = drill.skill.score
                default: return nil
                }
            }
        }

        /// Reads "Overall 78 · Clarity 80 · Confidence 74 · Engaging 70 · Content 82"
        /// (the drill results line), for drills saved before `Drill.scores` existed.
        private static func parseScores(_ results: String) -> SessionScores? {
            let line = results.split(separator: "\n").first.map(String.init) ?? ""
            var found: [String: Int] = [:]
            for part in line.components(separatedBy: " · ") {
                let words = part.split(separator: " ")
                guard words.count == 2, let value = Int(words[1]) else { continue }
                found[words[0].lowercased()] = value
            }
            guard let clarity = found["clarity"], let confidence = found["confidence"],
                  let engagement = found["engaging"] ?? found["engagement"] else { return nil }
            return SessionScores(engagement: engagement, confidence: confidence,
                                 clarity: clarity, content: found["content"])
        }
    }

    /// Builds a user's skill profile from their scored sessions and drills.
    ///
    /// Everything is put in date order and weighted by recency: the item at position
    /// i (oldest = 0) counts i + 1 times, so the newest of N counts N times the oldest.
    /// That is multiplied by `sessionWeight` for a session or `drillWeight` for a
    /// drill, so a session counts 5x a drill from the same point in time. Each skill
    /// averages only the items that scored it (e.g. Content is often unscored).
    ///
    /// `previous` keeps the skills' IDs and summaries, and supplies any skill nothing
    /// has scored yet. Returns nil when there are no samples.
    static func make(userId: String, from samples: [Sample],
                     previous: SkillProfile? = nil) -> SkillProfile? {
        guard !samples.isEmpty else { return nil }
        let base = previous ?? .makeNew(userId: userId)
        let ordered = samples.enumerated()
            .sorted { ($0.element.date, $0.offset) < ($1.element.date, $1.offset) }
            .map(\.element)

        func average(_ value: (Sample) -> Int?) -> Int? {
            var total = 0.0, weight = 0.0
            for (i, sample) in ordered.enumerated() {
                guard let v = value(sample) else { continue }
                let w = Double(i + 1) * (sample.kind == .session ? sessionWeight : drillWeight)
                total += Double(v) * w
                weight += w
            }
            return weight > 0 ? Int((total / weight).rounded()) : nil
        }
        func skill(_ old: Skill, _ score: Int?) -> Skill {
            Skill(id: old.id, score: score ?? old.score, summary: old.summary)
        }

        let content = average(\.content)
        let overall = average(\.overall)
        return SkillProfile(
            id: userId,
            userId: userId,
            content: skill(base.content, content),
            clarity: skill(base.clarity, average(\.clarity)),
            confidence: skill(base.confidence, average(\.confidence)),
            engaging: skill(base.engaging, average(\.engagement)),
            contentScored: content != nil,
            sessionCount: samples.filter { $0.kind == .session }.count,
            drillCount: samples.filter { $0.kind == .drill }.count,
            overallScore: overall
        )
    }

    /// The four skills in display order, with the names the app shows.
    var namedSkills: [(name: String, score: Int)] {
        var list: [(name: String, score: Int)] = []
        if contentScored ?? true { list.append(("Content", content.score)) }
        list += [("Clarity", clarity.score), ("Confidence", confidence.score), ("Engagement", engaging.score)]
        return list
    }
}
