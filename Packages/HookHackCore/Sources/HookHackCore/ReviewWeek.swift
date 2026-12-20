import Foundation

public struct ReviewWeek: Sendable {
    public let range: WeekRange
    public let metrics: WeeklyMetrics
    public let reflection: Reflection?

    public init(range: WeekRange, metrics: WeeklyMetrics, reflection: Reflection?) {
        self.range = range
        self.metrics = metrics
        self.reflection = reflection
    }

    public var scheduled: Int? { metrics.scheduled }
    public var promptedStarts: Int { metrics.started - metrics.unpromptedStarts }

    public var average: Double? {
        guard let answers = reflection?.srbai,
              answers.scores.allSatisfy({ (1...7).contains($0) }) else { return nil }
        return answers.average
    }

    public func amount(for unit: String?) -> Double? {
        guard let unit, !unit.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return metrics.amountsByUnit[unit]?.total
    }
}

// 古い順に並べ、選んだ期間の最終週までを渡す。
public extension ArraySlice where Element == ReviewWeek {
    func trend(since createdAt: Date, calendar: Calendar) -> Self {
        guard let day = LocalDay(createdAt, calendar: calendar) else { return [] }
        return suffix(12).drop(while: { $0.range.end < day })
    }

    var carryover: (start: LocalDay, note: String)? {
        guard let previous = dropLast().last,
              let note = previous.reflection?.changeNote?.trimmingCharacters(in: .whitespacesAndNewlines),
              !note.isEmpty else { return nil }
        return (previous.range.start, note)
    }
}
