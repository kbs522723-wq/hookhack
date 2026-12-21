import Darwin
import Foundation
import HookHackCore
import HookHackStore
import OSLog
import Synchronization
import UserNotifications

nonisolated enum HookReminder {
    static let category = "hook.time"
    static let deferred = "hook.later"
    static let started = "hook.started"
    static let later = "hook.snooze"
    static let none = "hook.none"

    static func authorization() async -> UNAuthorizationStatus {
        await withCheckedContinuation { continuation in
            UNUserNotificationCenter.current().getNotificationSettings {
                continuation.resume(returning: $0.authorizationStatus)
            }
        }
    }
}

// 本体の起動時にだけ登録する。拡張にはアラームの実装を含めない。
nonisolated protocol BreakAlarmHandling: Sendable {
    func cancel(for runID: String) async
    func reconcile(_ store: HookStore, notificationsAllowed: Bool) async
}

// 拡張は本体が控えた ID を読むだけで、AlarmKit を呼ばない。
nonisolated enum PlanAlarmStore {
    static let key = "planAlarmReservations"

    static func read() -> PlanAlarm.Remaining {
        guard let data = HookEnvironment.defaults.data(forKey: key) else { return [:] }
        return (try? JSONDecoder().decode(PlanAlarm.Remaining.self, from: data)) ?? [:]
    }
}

// 休憩の予約は計画の通知の再計算では作り直さない。
nonisolated enum BreakReminder: Equatable, Sendable {
    case off, denied, scheduled(RitualBreak.Reservation)

    private static let handler = Mutex<(any BreakAlarmHandling)?>(nil)

    static func install(_ alarms: any BreakAlarmHandling) {
        handler.withLock { $0 = alarms }
    }

    static var alarms: (any BreakAlarmHandling)? { handler.withLock { $0 } }

    static func pending() async -> [String: BreakReminder] {
        await withCheckedContinuation { continuation in
            UNUserNotificationCenter.current().getPendingNotificationRequests { requests in
                var result: [String: BreakReminder] = [:]
                for request in requests where request.content.categoryIdentifier == RitualBreak.category {
                    let info = request.content.userInfo
                    guard let minutes = info["minutes"] as? Int, let duration = RitualBreak(rawValue: minutes),
                          let fire = info["fire"] as? TimeInterval else { continue }
                    result[request.identifier] = .scheduled(.init(minutes: duration, fire: Date(timeIntervalSince1970: fire)))
                }
                continuation.resume(returning: result)
            }
        }
    }

    static func delivered() async -> Set<String> {
        await withCheckedContinuation { continuation in
            UNUserNotificationCenter.current().getDeliveredNotifications { notifications in
                let requests = notifications.map(\.request).filter { $0.content.categoryIdentifier == RitualBreak.category }
                continuation.resume(returning: Set(requests.map(\.identifier)))
            }
        }
    }

    static func cancel(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: Array(ids))
        center.removeDeliveredNotifications(withIdentifiers: Array(ids))
    }

    static func cancelAll() async {
        let requests = await pending()
        let shown = await delivered()
        cancel(shown.union(requests.keys))
    }

    #if !HOOK_WIDGET_EXTENSION
    static func current(for runID: String, previous: Self) async -> Self {
        let requests = await pending()
        let scheduled = requests[RitualBreak.identifier(for: runID)]
        if scheduled == nil, case let .scheduled(previousItem) = previous, previousItem.useAlarm == true {
            return .off
        }
        guard scheduled != nil || previous != .off else { return .off }
        if await HookReminder.authorization() == .denied { return .denied }
        return scheduled ?? .off
    }

    static func notify(_ duration: RitualBreak, for run: RitualRun, at selection: Date,
                       store: HookStore) async throws -> Self {
        let runID = run.id
        let id = RitualBreak.identifier(for: runID)
        let center = UNUserNotificationCenter.current()
        switch await HookReminder.authorization() {
        case .notDetermined:
            guard try await center.requestAuthorization(options: [.alert, .sound]) else { return .denied }
        case .authorized, .provisional, .ephemeral: break
        default: return .denied
        }
        // 許可を待っている間に実行が終わったり、休憩時間が過ぎたりすることがある。
        guard run.state == .paused, try await store.ritualRun(id: runID)?.stepProgress == run.stepProgress else { return .off }
        let fire = duration.fireDate(from: selection)
        let interval = fire.timeIntervalSinceNow
        guard interval > 0 else { return .off }
        let content = UNMutableNotificationContent()
        content.categoryIdentifier = RitualBreak.category
        content.title = "休憩の\(duration.rawValue)分が過ぎた"
        content.body = "儀式は休止のまま"
        content.sound = .default
        content.userInfo = ["run": runID, "minutes": duration.rawValue, "fire": fire.timeIntervalSince1970]
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
        try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
        // 予約のあいだにロック画面などから再開・終了されていたら、いま足した予約を取り消す。
        guard try await store.ritualRun(id: runID)?.stepProgress == run.stepProgress else {
            cancel([id])
            return .off
        }
        return .scheduled(.init(minutes: duration, fire: fire))
    }
    #endif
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
        let status = await HookReminder.authorization()
        let authorized = [UNAuthorizationStatus.authorized, .provisional, .ephemeral].contains(status)
        let breaks = await BreakReminder.pending()
        let delivered = await BreakReminder.delivered()
        let now = Date()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .autoupdatingCurrent
        let daily = try await db.today(at: now)
        // 計画・記録の削除で消えた実行も含めて取り消す。拒否後に古い予約も残さない。
        let paused = Set(daily.ongoingRuns.filter { $0.state == .paused }.map { RitualBreak.identifier(for: $0.id) })
        let kept = status == .denied ? Set<String>() : paused
        BreakReminder.cancel(delivered.union(breaks.keys).subtracting(kept))
        #if !HOOK_WIDGET_EXTENSION
        await BreakReminder.alarms?.reconcile(db, notificationsAllowed: authorized)
        #endif
        let remaining = PlanAlarmStore.read()
        let pendingBreaks = kept.intersection(breaks.keys).count
        let byID = Dictionary(uniqueKeysWithValues: daily.activePlans.map { ($0.id, $0) })
        let recorded = recordedPlans(daily)
        let slots = NotificationSchedule.upcoming(plans: daily.activePlans, recordedToday: recorded,
                                                  now: now, calendar: calendar, remaining: remaining)
        let pending = await ReminderRequest.pending()
        let showName = HookEnvironment.defaults.bool(forKey: HookEnvironment.lockTitleKey)
        let legacy = ReminderRequest.legacyDeferrals(in: pending, at: now)
        if !legacy.isEmpty { try await db.adoptPendingDeferrals(legacy) }
        let deferrals = try await db.pendingDeferrals(at: now, remaining: remaining)
        let reservations = NotificationSchedule.reservations(regular: slots, deferred: deferrals, pendingBreaks: pendingBreaks)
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
        let latestDeferrals = try await db.pendingDeferrals(at: .now, remaining: remaining)
        if latest.ongoingRuns != daily.ongoingRuns || latestDeferrals != deferrals || latest.day != daily.day ||
            PlanAlarmStore.read() != remaining ||
            latest.activePlans != daily.activePlans || recordedPlans(latest) != recorded ||
            HookEnvironment.defaults.bool(forKey: HookEnvironment.lockTitleKey) != showName {
            requested = db
        }
    }

    private func recordedPlans(_ daily: TodaySnapshot) -> Set<String> {
        Set(daily.opportunities.filter { $0.outcome != .unknown }.map(\.planID))
    }
}
