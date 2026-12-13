import Foundation
import HookHackCore
import HookHackStore
import OSLog
import UserNotifications

nonisolated enum HookReminder {
    static let category = "hook.time"
    static let deferred = "hook.later"
    static let started = "hook.started"
    static let later = "hook.snooze"
    static let none = "hook.none"
}

actor ReminderScheduler {
    static let shared = ReminderScheduler()
    private var task: Task<Void, Never>?
    private var requested: HookStore?
    private let logger = Logger(subsystem: "HookHack", category: "Notifications")

    func refresh(_ db: HookStore) async {
        requested = db
        if let task { return await task.value }
        let work = Task { await drain() }
        task = work
        await work.value
    }

    private func drain() async {
        while let db = requested {
            requested = nil
            do { try await reconcile(db) }
            catch { logger.error("通知の予約を更新できませんでした: \(error.localizedDescription, privacy: .private)") }
        }
        task = nil
    }

    private func reconcile(_ db: HookStore) async throws {
        let center = UNUserNotificationCenter.current()
        let status: UNAuthorizationStatus = await withCheckedContinuation { continuation in
            center.getNotificationSettings { continuation.resume(returning: $0.authorizationStatus) }
        }
        guard [.authorized, .provisional, .ephemeral].contains(status) else { return }
        let now = Date()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .autoupdatingCurrent
        let daily = try await db.today(at: now)
        let byID = Dictionary(uniqueKeysWithValues: daily.activePlans.map { ($0.id, $0) })
        let recorded = recordedPlans(daily)
        let slots = NotificationSchedule.upcoming(plans: daily.activePlans, recordedToday: recorded,
                                                  now: now, calendar: calendar)
        let pending = await ReminderRequest.pending()
        let showName = HookEnvironment.defaults.bool(forKey: HookEnvironment.lockTitleKey)
        var desired: [ReminderRequest] = []
        for request in pending where request.category == HookReminder.deferred {
            let day = request.day
            let id = request.planID
            guard let plan = byID[id], plan.content.cue.kind == .time,
                  plan.content.reminder != .off, request.fire > now else { continue }
            let logged: Bool
            if day == daily.day {
                logged = recorded.contains(id)
            } else {
                let records = try await db.opportunities(in: day...day, planID: id)
                logged = records.contains { $0.outcome != .unknown }
            }
            if !logged {
                desired.append(ReminderRequest(identifier: request.identifier, plan: plan, day: day,
                                               fire: request.fire, deferred: true, showName: showName))
            }
        }
        desired.sort { ($0.fire, $0.identifier) < ($1.fire, $1.identifier) }
        let deferred = desired
        for slot in slots {
            if desired.count >= 60 { break }
            guard let plan = byID[slot.planID],
                  !deferred.contains(where: { $0.planID == slot.planID && $0.day == slot.day }) else { continue }
            desired.append(ReminderRequest(identifier: slot.identifier, plan: plan, day: slot.day,
                                           fire: slot.date, deferred: false, showName: showName))
        }
        let kept = desired.prefix(60)
        let ids = Set(kept.map(\.identifier))
        let existing = Dictionary(uniqueKeysWithValues: pending.map { ($0.identifier, $0) })
        let obsolete = pending.filter { !ids.contains($0.identifier) }
        let additions = kept.filter { existing[$0.identifier] != $0 }
        guard !obsolete.isEmpty || !additions.isEmpty else { return }
        if !obsolete.isEmpty { center.removePendingNotificationRequests(withIdentifiers: obsolete.map(\.identifier)) }
        for request in additions { try await request.schedule() }

        // 別プロセスが予約中に記録・計画を変えた場合は、新しい状態で差分を取り直す。
        let latest = try await db.today(at: .now)
        if latest.day != daily.day || latest.activePlans != daily.activePlans || recordedPlans(latest) != recorded ||
            HookEnvironment.defaults.bool(forKey: HookEnvironment.lockTitleKey) != showName {
            requested = db
        }
    }

    private func recordedPlans(_ daily: TodaySnapshot) -> Set<String> {
        Set(daily.opportunities.filter { $0.outcome != .unknown }.map(\.planID))
    }
}
