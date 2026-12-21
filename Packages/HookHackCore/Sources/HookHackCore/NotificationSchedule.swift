import Foundation

public enum RitualBreak: Int, CaseIterable, Codable, Sendable {
    case five = 5, ten = 10, fifteen = 15

    public static let category = "hook.break"

    public static func identifier(for runID: String) -> String { "\(category).\(runID)" }

    public func fireDate(from selection: Date) -> Date {
        selection.addingTimeInterval(TimeInterval(rawValue * 60))
    }
}

public struct PlannedNotification: Equatable, Sendable {
    public let planID: String
    public let day: LocalDay
    public let date: Date
    public let deferred: Bool

    public init(planID: String, day: LocalDay, date: Date, deferred: Bool = false) {
        self.planID = planID
        self.day = day
        self.date = date
        self.deferred = deferred
    }

    public var identifier: String { "hook.\(deferred ? "later.v2" : "time").\(day).\(planID)" }
}

public enum NotificationSchedule {
    public static let limit = 60

    static func time(_ text: String?) -> (hour: Int, minute: Int)? {
        let parts = text?.split(separator: ":", omittingEmptySubsequences: false) ?? []
        guard parts.count == 2, let hour = Int(parts[0]), let minute = Int(parts[1]),
              (0..<24).contains(hour), (0..<60).contains(minute) else { return nil }
        return (hour, minute)
    }

    // 選択を通知に戻しても、前のアラームが残る間は「あとで」も予約しない。
    static func enabled(_ plan: Plan, remaining: PlanAlarm.Remaining) -> Bool {
        plan.status == .active && plan.content.cue.kind == .time && plan.content.reminder != .off &&
            remaining[plan.id, default: []].isEmpty
    }

    public static func upcoming(plans: [Plan], recordedToday: Set<String>, now: Date,
                                calendar: Calendar, remaining: PlanAlarm.Remaining = [:]) -> [PlannedNotification] {
        var local = Calendar(identifier: .gregorian)
        local.timeZone = calendar.timeZone
        let start = local.startOfDay(for: now)
        guard let today = LocalDay(now, calendar: local),
              let end = local.date(byAdding: .day, value: 14, to: start) else { return [] }
        var weeks: [WeekRange] = []
        for offset in [0, 7, 13] {
            if let date = local.date(byAdding: .day, value: offset, to: start),
               let week = WeekRange(containing: date, calendar: local), weeks.last != week {
                weeks.append(week)
            }
        }
        var result: [PlannedNotification] = []
        for plan in plans where enabled(plan, remaining: remaining) {
            guard let (hour, minute) = time(plan.content.cue.time) else { continue }
            for week in weeks {
                let scheduled = Schedule.days(for: plan, in: week, calendar: local)
                let days = Schedule.notificationDays(for: plan.id, mode: plan.content.reminder,
                                                     in: week, scheduledDays: scheduled)
                for day in days where day >= today && !(day == today && recordedToday.contains(plan.id)) {
                    let parts = DateComponents(year: day.year, month: day.month, day: day.day, hour: hour, minute: minute)
                    guard let date = local.date(from: parts), date > now, date < end,
                          LocalDay(date, calendar: local) == day, local.component(.hour, from: date) == hour,
                          local.component(.minute, from: date) == minute else { continue }
                    result.append(PlannedNotification(planID: plan.id, day: day, date: date))
                }
            }
        }
        result.sort { ($0.date, $0.planID) < ($1.date, $1.planID) }
        return Array(result.prefix(limit))
    }
}
