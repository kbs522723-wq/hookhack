import Darwin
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
        // The app and widget share one OS queue but have separate scheduler actors.
        let path = try HookEnvironment.storeDirectory().appendingPathComponent("reminders.lock").path
        let fd = Darwin.open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        defer { _ = Darwin.close(fd) }
        // flock は同じ名前の構造体と取り違えられてビルドが止まるので、lockf で排他を取る。
        // ファイルを閉じると鍵は外れる。
        while lockf(fd, F_TLOCK, 0) != 0 {
            let code = errno
            guard code == EAGAIN || code == EACCES || code == EINTR else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(code))
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        let center = UNUserNotificationCenter.current()
        let status: UNAuthorizationStatus = await withCheckedContinuation { continuation in
            center.getNotificationSettings { continuation.resume(returning: $0.authorizationStatus) }
        }
        let authorized = [UNAuthorizationStatus.authorized, .provisional, .ephemeral].contains(status)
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
        let legacy = ReminderRequest.legacyDeferrals(in: pending, at: now)
        if !legacy.isEmpty { try await db.adoptPendingDeferrals(legacy) }
        let deferrals = try await db.pendingDeferrals(at: now)
        let reservations = NotificationSchedule.reservations(regular: slots, deferred: deferrals)
        let desired = reservations.compactMap { slot -> ReminderRequest? in
            guard let plan = byID[slot.planID] else { return nil }
            return ReminderRequest(identifier: slot.identifier, plan: plan, day: slot.day, fire: slot.date,
                                   deferred: slot.deferred, showName: showName)
        }
        let existing = Dictionary(uniqueKeysWithValues: pending.compactMap(\.parsed).map { ($0.identifier, $0) })
        let changes = NotificationSchedule.changes(desired: Set(desired.map(\.identifier)),
            pending: Set(pending.map(\.identifier)), matching: Set(desired.filter { existing[$0.identifier] == $0 }.map(\.identifier)),
            invalid: Set(pending.filter { $0.parsed == nil }.map(\.identifier)), authorized: authorized)
        if !changes.remove.isEmpty { center.removePendingNotificationRequests(withIdentifiers: Array(changes.remove)) }
        for request in desired where changes.schedule.contains(request.identifier) { try await request.schedule() }

        // 別プロセスが予約中に記録・計画を変えた場合は、新しい状態で差分を取り直す。
        let latest = try await db.today(at: .now)
        let latestDeferrals = try await db.pendingDeferrals(at: .now)
        if latestDeferrals != deferrals || latest.day != daily.day || latest.activePlans != daily.activePlans || recordedPlans(latest) != recorded ||
            HookEnvironment.defaults.bool(forKey: HookEnvironment.lockTitleKey) != showName {
            requested = db
        }
    }

    private func recordedPlans(_ daily: TodaySnapshot) -> Set<String> {
        Set(daily.opportunities.filter { $0.outcome != .unknown }.map(\.planID))
    }
}
