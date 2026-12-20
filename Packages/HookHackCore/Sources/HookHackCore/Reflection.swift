import Foundation

public struct ReflectionAnswers: Codable, Equatable, Sendable {
    public let scores: [Int]
    public var average: Double { scores.reduce(0.0) { $0 + Double($1) } / 4 }

    public init?(_ scores: [Int]) {
        guard scores.count == 4 else { return nil }
        self.scores = scores
    }

    public init(from decoder: Decoder) throws {
        let field = try decoder.singleValueContainer()
        guard let answers = Self(try field.decode([Int].self)) else {
            throw DecodingError.dataCorruptedError(in: field, debugDescription: "Expected four SRBAI scores")
        }
        self = answers
    }

    public func encode(to encoder: Encoder) throws {
        var field = encoder.singleValueContainer()
        try field.encode(scores)
    }
}

public struct Reflection: Codable, Equatable, Sendable {
    public let id: String
    public let planID: String
    public let weekStart: LocalDay
    public var srbai: ReflectionAnswers?
    public var changeNote: String?
    public let createdAt: Date

    public init(id: String, planID: String, weekStart: LocalDay, srbai: ReflectionAnswers? = nil,
                changeNote: String? = nil, createdAt: Date) {
        self.id = id
        self.planID = planID
        self.weekStart = weekStart
        self.srbai = srbai
        self.changeNote = changeNote
        self.createdAt = createdAt
    }
}

public struct ScratchNote: Codable, Equatable, Sendable {
    public let id: String
    public var text: String
    public let runID: String?
    public let createdAt: Date
    public var resolvedAt: Date?

    public init(id: String, text: String, runID: String? = nil, createdAt: Date, resolvedAt: Date? = nil) {
        self.id = id
        self.text = text
        self.runID = runID
        self.createdAt = createdAt
        self.resolvedAt = resolvedAt
    }

    public enum CaptureTarget: Sendable {
        case automatic
        /// 手前の儀式を特定できないときや、すでに終わったときは、別の実行に振り替えない。
        case presented(String?)

        public func runID(in runs: [RitualRun]) -> String? {
            let ongoing = runs.filter { $0.state == .running || $0.state == .paused }
            switch self {
            case .automatic: return ongoing.count == 1 ? ongoing.first?.id : nil
            case let .presented(id): return ongoing.first { $0.id == id }?.id
            }
        }
    }
}
