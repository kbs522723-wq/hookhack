import Foundation

public enum PlanKind: String, Codable, Sendable {
    case build, replace, ritual
}

public enum CueKind: String, Codable, Sendable {
    case routine, time, event, urge

    public var hasSchedule: Bool { self == .routine || self == .time }
}

public struct Cue: Codable, Equatable, Sendable {
    public var kind: CueKind
    public var text: String
    public var time: String?
    public var weekdays: [Int]

    public init(kind: CueKind = .routine, text: String = "", time: String? = nil, weekdays: [Int] = []) {
        self.kind = kind
        self.text = text
        self.time = time
        self.weekdays = weekdays
    }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            kind: try fields.decodeIfPresent(CueKind.self, forKey: .kind) ?? .routine,
            text: try fields.decodeIfPresent(String.self, forKey: .text) ?? "",
            time: try fields.decodeIfPresent(String.self, forKey: .time),
            weekdays: try fields.decodeIfPresent([Int].self, forKey: .weekdays) ?? []
        )
    }
}

public enum ReminderMode: String, Codable, Sendable {
    case off, every, thinned
}

public enum ReplaceStrategy: String, Codable, Sendable {
    case substitute, friction, notice
}

public struct RitualStep: Codable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var seconds: Int?
    public var essential: Bool

    public init(id: String, title: String, seconds: Int? = nil, essential: Bool = false) {
        self.id = id
        self.title = title
        self.seconds = seconds
        self.essential = essential
    }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try fields.decodeIfPresent(String.self, forKey: .id) ?? "legacy-step-\(decoder.codingPath.last?.intValue ?? 0)",
            title: try fields.decodeIfPresent(String.self, forKey: .title) ?? "",
            seconds: try fields.decodeIfPresent(Int.self, forKey: .seconds),
            essential: try fields.decodeIfPresent(Bool.self, forKey: .essential) ?? false
        )
    }
}

public enum PlanStatus: String, Codable, Sendable {
    case active, paused, archived
}

public struct Plan: Codable, Equatable, Sendable {
    public let id: String
    public var kind: PlanKind { content.kind }
    public var status: PlanStatus
    public var sort: Int
    public var revision: Int
    public var content: PlanContent
    public let createdAt: Date
    public var updatedAt: Date

    public init(id: String, status: PlanStatus = .active, sort: Int = 0, revision: Int = 1,
                content: PlanContent, createdAt: Date, updatedAt: Date? = nil) {
        self.id = id
        self.status = status
        self.sort = sort
        self.revision = revision
        self.content = content
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
    }
}

public struct PlanRevision: Codable, Equatable, Sendable {
    public let planID: String
    public let revision: Int
    public let validFrom: Date
    public let content: PlanContent

    public init(planID: String, revision: Int, validFrom: Date, content: PlanContent) {
        self.planID = planID
        self.revision = revision
        self.validFrom = validFrom
        self.content = content
    }
}
