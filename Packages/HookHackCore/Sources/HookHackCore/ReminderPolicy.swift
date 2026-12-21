import Foundation

public enum ReminderAction: String, Sendable {
    case later, started, noneToday

    public func operationID(identifier: String, delivered: Date) -> String {
        "notification.\(rawValue).\(delivered.timeIntervalSinceReferenceDate.bitPattern).\(identifier)"
    }
}

public enum ReminderDecision: Equatable, Sendable {
    case ignore
    case deferUntil(Date)
    case record(Outcome, LocalDay)

    public static func resolve(_ action: ReminderAction, notificationDay: LocalDay, today: LocalDay,
                               now: Date, plan: Plan, recordedToday: Bool, alreadyDeferred: Bool,
                               isDeferredNotification: Bool) -> Self {
        guard plan.status == .active, !recordedToday else { return .ignore }
        switch action {
        case .later:
            guard notificationDay == today, plan.content.cue.kind == .time, plan.content.reminder != .off,
                  !alreadyDeferred, !isDeferredNotification else { return .ignore }
            return .deferUntil(Date(timeIntervalSinceReferenceDate: floor(now.timeIntervalSinceReferenceDate) + 1800))
        case .started: return .record(.started, today)
        case .noneToday: return .record(.none, today)
        }
    }
}

extension NotificationSchedule {
    public static func eligibleDeferrals(_ slots: [PlannedNotification], plans: [Plan], recordedToday: Set<String>,
                                         today: LocalDay, now: Date, calendar: Calendar,
                                         remaining: PlanAlarm.Remaining = [:]) -> [PlannedNotification] {
        let enabled = Set(plans.filter { Self.enabled($0, remaining: remaining) }.map(\.id))
        return slots.filter { slot in
            guard slot.date > now, enabled.contains(slot.planID) else { return false }
            let dueToday = slot.day == today || LocalDay(slot.date, calendar: calendar) == today
            return !dueToday || !recordedToday.contains(slot.planID)
        }
    }

    public static func reservations(regular: [PlannedNotification], deferred: [PlannedNotification],
                                    pendingBreaks: Int = 0) -> [PlannedNotification] {
        let first = deferred.sorted { ($0.date, $0.identifier) < ($1.date, $1.identifier) }
        let replaced = Set(first.map { PlannedNotification(planID: $0.planID, day: $0.day, date: $0.date).identifier })
        // upcoming returns the ordinary slots in firing order. Drop the farthest ones first.
        let available = max(0, limit - max(0, pendingBreaks))
        return Array((first + regular.filter { !replaced.contains($0.identifier) }).prefix(available))
    }

    public static func changes(desired: Set<String>, pending: Set<String>, matching: Set<String>,
                               invalid: Set<String>, authorized: Bool) -> (remove: Set<String>, schedule: Set<String>) {
        // Without permission a changed request cannot be replaced, so discard the stale copy.
        let keep = authorized ? desired : matching
        let remove = pending.subtracting(keep).union(invalid)
        let schedule = authorized ? desired.subtracting(matching.subtracting(invalid)) : []
        return (remove, schedule)
    }
}
