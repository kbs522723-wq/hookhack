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
            UNNotificationCategory(identifier: HookReminder.deferred, actions: [started, none], intentIdentifiers: []),
            UNNotificationCategory(identifier: RitualBreak.category, actions: [], intentIdentifiers: [])
        ])
        return true
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    // async 版で書くと、終わりの合図が裏のスレッドから UIKit に届く。アプリが裏にいるときに
    // 通知のボタンを押すと、UIKit がメインスレッドでないことを検出して強制終了する。合図は必ずメインで呼ぶ。
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping @Sendable () -> Void) {
        let reply = Reply(response)
        Task { @MainActor in
            await Self.handle(reply)
            completionHandler()
        }
    }

    private static func handle(_ reply: Reply) async {
        if reply.category == RitualBreak.category {
            guard reply.action == UNNotificationDefaultActionIdentifier,
                  let runID = reply.runID,
                  reply.identifier == RitualBreak.identifier(for: runID) else { return }
            do {
                let db = try HookEnvironment.openStore()
                guard let run = try await db.ongoingRuns().first(where: { $0.id == runID && $0.state == .paused }) else { return }
                try PendingRoute(.ritual, planID: run.planID, runID: run.id).save()
            } catch {
                Logger(subsystem: "HookHack", category: "Notifications").error("休止中の儀式を開けませんでした: \(error.localizedDescription, privacy: .private)")
            }
            return
        }
        guard let id = reply.planID, let day = reply.day else { return }
        let now = reply.receivedAt
        do {
            if reply.action == UNNotificationDefaultActionIdentifier {
                try PendingRoute(.today, planID: id).save()
                return
            }
            guard [HookReminder.category, HookReminder.deferred].contains(reply.category) else { return }
            let responseAction: ReminderAction
            switch reply.action {
            case HookReminder.later: responseAction = .later
            case HookReminder.started: responseAction = .started
            case HookReminder.none: responseAction = .noneToday
            default: return
            }
            let db = try HookEnvironment.openStore()
            if responseAction == .later {
                let pending = await ReminderRequest.pending()
                let legacy = ReminderRequest.legacyDeferrals(in: pending, at: now)
                if !legacy.isEmpty { try await db.adoptPendingDeferrals(legacy) }
            }
            try await db.respond(to: responseAction, planID: id, notificationDay: day,
                                 isDeferredNotification: reply.category == HookReminder.deferred, at: now,
                                 operationID: responseAction.operationID(identifier: reply.identifier, delivered: reply.delivered))
            await HookActions.didRecord(in: db)
        } catch {
            Logger(subsystem: "HookHack", category: "Notifications").error("通知の操作に失敗しました: \(error.localizedDescription, privacy: .private)")
        }
    }
}

/// 通知の返事から要る値だけを取り出したもの。`UNNotificationResponse` はスレッドをまたいで渡せない。
private nonisolated struct Reply: Sendable {
    let action: String
    let category: String
    let identifier: String
    let delivered: Date
    let receivedAt: Date
    let planID: String?
    let day: LocalDay?
    let runID: String?

    init(_ response: UNNotificationResponse) {
        let request = response.notification.request
        let info = request.content.userInfo
        action = response.actionIdentifier
        category = request.content.categoryIdentifier
        identifier = request.identifier
        delivered = response.notification.date
        receivedAt = Date()
        planID = info["plan"] as? String
        day = (info["day"] as? String).flatMap { LocalDay($0) }
        runID = info["run"] as? String
    }
}
