//
//  AnalysisReport.swift
//  Sonora
//
//  Created by Judy Hsu on 10/8/26.
//
import Foundation

struct AnalysisReport: Codable, Equatable {
    var scores: SessionScores
    var summary: String         // 3 sentences
    var metrics: [Metric]
    var findings: [Finding]     // sorted by start
}

extension AnalysisReport {
    /// Drops "Volume dropped" moments from reports saved before they were removed from
    /// Moments to Review, so older sessions don't show them either.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        scores = try container.decode(SessionScores.self, forKey: .scores)
        summary = try container.decode(String.self, forKey: .summary)
        metrics = try container.decode([Metric].self, forKey: .metrics)
        findings = try container.decode([Finding].self, forKey: .findings)
            .filter { $0.resolvedKind != .volume }
    }
}
