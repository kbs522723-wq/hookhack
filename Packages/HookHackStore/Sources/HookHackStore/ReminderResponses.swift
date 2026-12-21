import Foundation
import HookHackCore

struct ReminderDeferral: Codable, SQLRecord {
    static let table = "reminder_deferral"
    let planID: String
    let day: LocalDay
    let fire: Date

    init(planID: String, day: LocalDay, fire: Date) {
        self.planID = planID
        self.day = day
        self.fire = fire
    }

    init(row: SQLRow) throws {
        try self.init(planID: row.string("plan_id"), day: row.day("local_day"), fire: row.date("fire_at"))
    }

    var fields: Fields { [("plan_id", .text(planID)), ("local_day", .text(day.description)), ("fire_at", .date(fire))] }
}

extension HookStore {
    // A v1 installation may still have a deferred request in the OS queue after migration.
    public func adoptPendingDeferrals(_ slots: [PlannedNotification]) throws {
        try db.transaction(write: true) {
            for slot in slots where slot.deferred {
                try db.execute("""
                    INSERT INTO reminder_deferral(plan_id, local_day, fire_at)
                    SELECT id, ?, ? FROM plan WHERE id = ?
                    ON CONFLICT(plan_id, local_day) DO NOTHING
                    """, [.text(slot.day.description), .date(slot.date), .text(slot.planID)])
            }
        }
    }

    public func pendingDeferrals(at date: Date, remaining: PlanAlarm.Remaining = [:]) throws -> [PlannedNotification] {
        let rows = try db.records(ReminderDeferral.self, """
            WHERE fire_at > ?
            AND NOT EXISTS (SELECT 1 FROM opportunity o WHERE o.plan_id = reminder_deferral.plan_id
                            AND o.local_day = reminder_deferral.local_day AND o.outcome != 'unknown')
            ORDER BY fire_at, plan_id
            """, [.date(date)])
        guard !rows.isEmpty else { return [] }
        let day = try localDay(at: date)
        let recorded = try opportunities(in: day...day).filter { $0.outcome != .unknown }
        let slots = rows.map { PlannedNotification(planID: $0.planID, day: $0.day, date: $0.fire, deferred: true) }
        return try NotificationSchedule.eligibleDeferrals(slots, plans: plans(status: .active), recordedToday: Set(recorded.map(\.planID)),
                                                          today: day, now: date, calendar: calendar, remaining: remaining)
    }

    @discardableResult
    public func respond(to action: ReminderAction, planID: String, notificationDay: LocalDay,
                        isDeferredNotification: Bool, at date: Date, operationID: String) throws -> Bool {
        try command("notificationResponse", operationID: operationID, at: date) {
            guard let plan = try plan(id: planID) else { return false }
            let today = try localDay(at: date)
            let rows = try opportunities(in: today...today, planID: planID)
            let used = try !db.rows("SELECT 1 FROM reminder_deferral WHERE plan_id = ? AND local_day = ?",
                                    [.text(planID), .text(today.description)]).isEmpty
            let decision = ReminderDecision.resolve(action, notificationDay: notificationDay, today: today,
                now: date, plan: plan, recordedToday: rows.contains { $0.outcome != .unknown },
                alreadyDeferred: used, isDeferredNotification: isDeferredNotification)
            switch decision {
            case .ignore: return false
            case let .deferUntil(fire):
                guard try pendingDeferrals(at: date).count < NotificationSchedule.limit else { return false }
                try db.insert(ReminderDeferral(planID: planID, day: today, fire: fire))
            case let .record(outcome, day):
                if outcome == .started {
                    _ = try startOpportunity(plan: plan, at: date, prompted: true, todayOnly: true)
                } else {
                    let previous = rows.last { $0.origin == .scheduled } ?? rows.last
                    var row = previous ?? Opportunity(id: UUID().uuidString, planID: planID, revision: plan.revision,
                        localDay: day, origin: .scheduled, occurredAt: date, unit: plan.content.unit)
                    row.outcome = outcome
                    row.startedAt = nil
                    row.prompted = true
                    row.updatedAt = date
                    if previous == nil { try db.insert(row) } else { try db.update(row, id: row.id) }
                }
            }
            return true
        }
    }
}
