import UIKit
import UserNotifications
import HookHackCore
import HookHackStore
import OSLog

final class NotificationResponses: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let started = UNNotificationAction(identifier: HookReminder.started, title: "始めた")
        let later = UNNotificationAction(identifier: HookReminder.later, title: "あとで")
        let none = UNNotificationAction(identifier: HookReminder.none, title: "今日はしない")
        center.setNotificationCategories([
            UNNotificationCategory(identifier: HookReminder.category, actions: [started, later, none], intentIdentifiers: []),
            UNNotificationCategory(identifier: HookReminder.deferred, actions: [started, none], intentIdentifiers: [])
        ])
        return true
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let request = response.notification.request
        let info = request.content.userInfo
        guard let id = info["plan"] as? String, let raw = info["day"] as? String, let day = LocalDay(raw) else { return }
        let action = response.actionIdentifier
        let delivered = response.notification.date
        let category = request.content.categoryIdentifier
        do {
            if action == UNNotificationDefaultActionIdentifier {
                try PendingRoute(.today, planID: id).save()
                return
            }
            let db = try await HookActions.store(for: id)
            guard let plan = try await db.plan(id: id) else { return }
            let now = Date()
            let rows = try await db.opportunities(in: day...day, planID: id)
            if action == HookReminder.later {
                guard category == HookReminder.category, !rows.contains(where: { $0.outcome != .unknown }),
                      plan.content.cue.kind == .time, plan.content.reminder != .off else { return }
                let repeatID = "hook.later.\(day).\(id)"
                let pending = await ReminderRequest.pending()
                if !pending.contains(where: { $0.identifier == repeatID }) {
                    try await ReminderRequest(identifier: repeatID, plan: plan, day: day,
                        fire: now.addingTimeInterval(1800), deferred: true,
                        showName: HookEnvironment.defaults.bool(forKey: HookEnvironment.lockTitleKey)).schedule()
                }
                await ReminderScheduler.shared.refresh(db)
            } else if action == HookReminder.started || action == HookReminder.none {
                let previous = rows.first { $0.origin == .scheduled } ?? rows.last { $0.origin == .signal }
                guard !rows.contains(where: { $0.outcome != .unknown }) else { return }
                var row = previous ?? Opportunity(id: UUID().uuidString, planID: id, revision: plan.revision,
                    localDay: day, origin: .scheduled, occurredAt: delivered, unit: plan.content.unit)
                row.outcome = action == HookReminder.started ? .started : .none
                row.startedAt = action == HookReminder.started ? now : nil
                row.prompted = true
                try await db.saveOpportunity(row, replacing: previous, at: now, operationID: "notification.\(day).\(id).\(action)")
                await HookActions.didRecord(in: db)
            }
        } catch {
            Logger(subsystem: "HookHack", category: "Notifications").error("通知の操作に失敗しました: \(error.localizedDescription, privacy: .private)")
        }
    }
}
