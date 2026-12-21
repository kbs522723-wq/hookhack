public struct ReminderTrial: Codable, Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case running, awaitingChoice
    }

    public enum Action: Sendable {
        case start, keep, restore
    }

    public let startedOn: LocalDay
    public let firstDay: LocalDay
    public let lastDay: LocalDay
    public let previousReminder: ReminderMode

    public init?(startedOn: LocalDay, previousReminder: ReminderMode) {
        guard previousReminder != .off,
              let firstDay = startedOn.adding(days: 1),
              let lastDay = startedOn.adding(days: 7) else { return nil }
        self.startedOn = startedOn
        self.firstDay = firstDay
        self.lastDay = lastDay
        self.previousReminder = previousReminder
    }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        let start = try fields.decode(LocalDay.self, forKey: .startedOn)
        let previous = try fields.decode(ReminderMode.self, forKey: .previousReminder)
        guard let trial = Self(startedOn: start, previousReminder: previous),
              try fields.decode(LocalDay.self, forKey: .firstDay) == trial.firstDay,
              try fields.decode(LocalDay.self, forKey: .lastDay) == trial.lastDay else {
            throw DecodingError.dataCorruptedError(forKey: .startedOn, in: fields,
                                                   debugDescription: "Invalid reminder trial")
        }
        self = trial
    }

    public func state(on today: LocalDay) -> State {
        // 移動で現地の日付が開始日より前に戻っても、通知はオフのまま。
        today > lastDay ? .awaitingChoice : .running
    }
}

extension PlanContent {
    public func applyingReminderTrial(_ action: ReminderTrial.Action, on today: LocalDay) -> Self? {
        var updated = self
        switch action {
        case .start:
            guard useAlarm != true, reminderTrial == nil,
                  let trial = ReminderTrial(startedOn: today, previousReminder: reminder) else { return nil }
            updated.reminder = .off
            updated.reminderTrial = trial
        case .keep, .restore:
            guard let reminderTrial, reminderTrial.state(on: today) == .awaitingChoice else { return nil }
            // 予定の無いきっかけに変わっていたら、戻しても通知は出せないのでオフにする。
            updated.reminder = action == .restore && cue.kind.hasSchedule ? reminderTrial.previousReminder : .off
            updated.reminderTrial = nil
        }
        return updated
    }
}
