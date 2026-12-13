import Foundation

public enum HookSource: String, Codable, Sendable {
    case manual, widget, control, notification, shortcut, liveActivity
}

public struct HookBinding: Codable, Equatable, Sendable {
    public let id: String
    public let planID: String
    public var source: HookSource
    public var label: String
    public var enabled: Bool
    public var lastTestAt: Date?
    public let createdAt: Date

    public init(id: String, planID: String, source: HookSource, label: String, enabled: Bool = true,
                lastTestAt: Date? = nil, createdAt: Date) {
        self.id = id
        self.planID = planID
        self.source = source
        self.label = label
        self.enabled = enabled
        self.lastTestAt = lastTestAt
        self.createdAt = createdAt
    }
}

public struct Signal: Codable, Equatable, Sendable {
    public let id: String
    public let planID: String
    public let bindingID: String?
    public let source: HookSource
    public let receivedAt: Date
    public let isTest: Bool
    public let operationID: String
    public var opportunityID: String?

    public init(id: String, planID: String, bindingID: String? = nil, source: HookSource,
                receivedAt: Date, isTest: Bool = false, operationID: String, opportunityID: String? = nil) {
        self.id = id
        self.planID = planID
        self.bindingID = bindingID
        self.source = source
        self.receivedAt = receivedAt
        self.isTest = isTest
        self.operationID = operationID
        self.opportunityID = opportunityID
    }
}

public enum SignalDecision: Equatable, Sendable {
    case testOnly
    case merge(opportunityID: String)
    case create

    public static func resolve(_ signal: Signal, among opportunities: [Opportunity], calendar: Calendar = .autoupdatingCurrent) -> Self {
        guard let day = LocalDay(signal.receivedAt, calendar: calendar) else { return signal.isTest ? .testOnly : .create }
        return resolve(signal, among: opportunities, on: day)
    }

    public static func resolve(_ signal: Signal, among opportunities: [Opportunity], on day: LocalDay) -> Self {
        guard !signal.isTest else { return .testOnly }
        let latest = opportunities.lazy.filter { candidate in
            let elapsed = signal.receivedAt.timeIntervalSince(candidate.occurredAt)
            return candidate.localDay == day && candidate.planID == signal.planID && candidate.outcome == .unknown
                && (0...600).contains(elapsed)
        }.max { ($0.occurredAt, $0.id) < ($1.occurredAt, $1.id) }
        if let latest { return .merge(opportunityID: latest.id) }
        return .create
    }
}
