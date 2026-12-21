import Foundation

public struct PlanContent: Codable, Equatable, Sendable {
    public static let reliefOptions = ["退屈", "不安", "行き詰まり", "疲れ", "なんとなく"]

    public var title: String
    public var kind: PlanKind
    public var cue: Cue
    public var firstAction: String
    public var miniAction: String?
    public var fallbackCue: String?
    public var environment: [String]
    public var enjoyment: String?
    public var unit: String?
    public var oldBehavior: String?
    public var relief: String?
    public var strategies: [ReplaceStrategy]
    public var steps: [RitualStep]
    public var reminder: ReminderMode
    public var useAlarm: Bool?
    public var reminderTrial: ReminderTrial?
    public var nextPlanID: String?

    public init(title: String, kind: PlanKind, cue: Cue, firstAction: String,
                miniAction: String? = nil, fallbackCue: String? = nil, environment: [String] = [],
                enjoyment: String? = nil, unit: String? = nil, oldBehavior: String? = nil,
                relief: String? = nil, strategies: [ReplaceStrategy] = [], steps: [RitualStep] = [],
                reminder: ReminderMode = .off, useAlarm: Bool? = nil,
                reminderTrial: ReminderTrial? = nil, nextPlanID: String? = nil) {
        self.title = title
        self.kind = kind
        self.cue = cue
        self.firstAction = firstAction
        self.miniAction = miniAction
        self.fallbackCue = fallbackCue
        self.environment = environment
        self.enjoyment = enjoyment
        self.unit = unit
        self.oldBehavior = oldBehavior
        self.relief = relief
        self.strategies = strategies
        self.steps = steps
        self.reminder = reminder
        self.useAlarm = useAlarm
        self.reminderTrial = reminderTrial
        self.nextPlanID = nextPlanID
    }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            title: try fields.decodeIfPresent(String.self, forKey: .title) ?? "",
            kind: try fields.decodeIfPresent(PlanKind.self, forKey: .kind) ?? .build,
            cue: try fields.decodeIfPresent(Cue.self, forKey: .cue) ?? Cue(),
            firstAction: try fields.decodeIfPresent(String.self, forKey: .firstAction) ?? "",
            miniAction: try fields.decodeIfPresent(String.self, forKey: .miniAction),
            fallbackCue: try fields.decodeIfPresent(String.self, forKey: .fallbackCue),
            environment: try fields.decodeIfPresent([String].self, forKey: .environment) ?? [],
            enjoyment: try fields.decodeIfPresent(String.self, forKey: .enjoyment),
            unit: try fields.decodeIfPresent(String.self, forKey: .unit),
            oldBehavior: try fields.decodeIfPresent(String.self, forKey: .oldBehavior),
            relief: try fields.decodeIfPresent(String.self, forKey: .relief),
            strategies: try fields.decodeIfPresent([ReplaceStrategy].self, forKey: .strategies) ?? [],
            steps: try fields.decodeIfPresent([RitualStep].self, forKey: .steps) ?? [],
            reminder: try fields.decodeIfPresent(ReminderMode.self, forKey: .reminder) ?? .off,
            useAlarm: try? fields.decodeIfPresent(Bool.self, forKey: .useAlarm),
            // 試しの記録が読めなくても、計画は読めるようにする。通知はオフのまま残る。
            reminderTrial: (try? fields.decodeIfPresent(ReminderTrial.self, forKey: .reminderTrial)) ?? nil,
            nextPlanID: try fields.decodeIfPresent(String.self, forKey: .nextPlanID)
        )
    }

    public func normalizingAlarm() -> Self {
        var saved = self
        if cue.kind != .time || reminder != .every { saved.useAlarm = nil }
        return saved
    }
}
