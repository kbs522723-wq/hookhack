import Foundation

public enum Schedule: Sendable {
    // 過去週は保存層が日ごとの有効な版を渡す。休止・保管中や作成前の日は nil。
    public static func days(in week: WeekRange, activeContentOn: (LocalDay) -> PlanContent?) -> [LocalDay] {
        week.days.enumerated().compactMap { index, day in
            guard let cue = activeContentOn(day)?.cue, cue.kind.hasSchedule,
                  cue.weekdays.isEmpty || cue.weekdays.contains(index + 1) else { return nil }
            return day
        }
    }

    // 対象週に状態や版の切り替えがない計画に使う。
    public static func days(for plan: Plan, in week: WeekRange, calendar: Calendar) -> [LocalDay] {
        guard plan.status == .active, let created = LocalDay(plan.createdAt, calendar: calendar) else { return [] }
        return days(in: week) { day in day >= created ? plan.content : nil }
    }

    public static func notificationDays(for planID: String, mode: ReminderMode, in week: WeekRange,
                                        scheduledDays: [LocalDay]) -> [LocalDay] {
        let scheduled = Set(scheduledDays)
        let days = week.days.filter { scheduled.contains($0) }
        switch mode {
        case .off: return []
        case .every: return days
        case .thinned:
            guard !days.isEmpty else { return [] }
            // Swift の hashValue は起動ごとに変わるので、FNV-1a で巡回の開始位置を決める。
            var hash: UInt64 = 14695981039346656037
            for byte in "\(planID)/\(week.start)".utf8 {
                hash = (hash ^ UInt64(byte)) &* 1099511628211
            }
            let offset = Int(hash % UInt64(days.count))
            return stride(from: 0, to: days.count, by: 2)
                .map { days[(offset + $0) % days.count] }
                .sorted()
        }
    }
}
