import Foundation

public enum OpportunityOrigin: String, Codable, Sendable {
    case scheduled, signal, manual, fallback
}

public enum Outcome: String, Codable, Sendable {
    case unknown, started, skipped, none
}

public enum TriState: String, Codable, Sendable {
    case unknown, yes, no
}

public enum Automaticity: String, Codable, Sendable {
    case yes, partly, no
}

public struct Opportunity: Codable, Equatable, Sendable {
    public let id: String
    public let planID: String
    public let revision: Int
    public var localDay: LocalDay
    public var origin: OpportunityOrigin
    public var occurredAt: Date
    public var outcome: Outcome
    public var prompted: Bool
    public var startedAt: Date?
    public var amount: Double?
    public var unit: String?
    public var usedMini: Bool
    public var usedFallback: Bool
    public var usedEnjoyment: Bool
    public var oldBehavior: TriState
    public var substitute: TriState
    public var reliefTag: String?
    public var automatic: Automaticity?
    public var note: String?
    public let createdAt: Date
    public var updatedAt: Date

    public init(id: String, planID: String, revision: Int, localDay: LocalDay,
                origin: OpportunityOrigin, occurredAt: Date, outcome: Outcome = .unknown,
                prompted: Bool = false, startedAt: Date? = nil, amount: Double? = nil,
                unit: String? = nil, usedMini: Bool = false, usedFallback: Bool = false,
                usedEnjoyment: Bool = false, oldBehavior: TriState = .unknown,
                substitute: TriState = .unknown, reliefTag: String? = nil,
                automatic: Automaticity? = nil, note: String? = nil,
                createdAt: Date? = nil, updatedAt: Date? = nil) {
        self.id = id
        self.planID = planID
        self.revision = revision
        self.localDay = localDay
        self.origin = origin
        self.occurredAt = occurredAt
        self.outcome = outcome
        self.prompted = prompted
        self.startedAt = startedAt
        self.amount = amount
        self.unit = unit
        self.usedMini = usedMini
        self.usedFallback = usedFallback
        self.usedEnjoyment = usedEnjoyment
        self.oldBehavior = oldBehavior
        self.substitute = substitute
        self.reliefTag = reliefTag
        self.automatic = automatic
        self.note = note
        self.createdAt = createdAt ?? occurredAt
        self.updatedAt = updatedAt ?? self.createdAt
    }
}
