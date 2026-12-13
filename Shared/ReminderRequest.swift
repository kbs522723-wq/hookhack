import Foundation
import HookHackCore
import UserNotifications

nonisolated struct ReminderRequest: Sendable, Equatable {
    let identifier: String
    let planID: String
    let day: LocalDay
    let fire: Date
    let category: String
    let title: String
    let body: String

    init(identifier: String, plan: Plan, day: LocalDay, fire: Date, deferred: Bool, showName: Bool) {
        self.identifier = identifier
        planID = plan.id
        self.day = day
        self.fire = fire
        category = deferred ? HookReminder.deferred : HookReminder.category
        title = showName ? plan.content.title : "機会を記録"
        body = "もし\(plan.content.cue.text)なら、\(plan.content.firstAction)"
    }

    private init?(_ request: UNNotificationRequest) {
        let content = request.content
        guard [HookReminder.category, HookReminder.deferred].contains(content.categoryIdentifier),
              let id = content.userInfo["plan"] as? String,
              let raw = content.userInfo["day"] as? String, let day = LocalDay(raw),
              let trigger = request.trigger as? UNCalendarNotificationTrigger, let fire = trigger.nextTriggerDate() else { return nil }
        identifier = request.identifier
        planID = id
        self.day = day
        self.fire = fire
        category = content.categoryIdentifier
        title = content.title
        body = content.body
    }

    nonisolated struct Pending: Sendable {
        let identifier: String
        let parsed: ReminderRequest?
    }

    static func legacyDeferrals(in pending: [Pending], at date: Date) -> [PlannedNotification] {
        pending.compactMap(\.parsed).compactMap { request in
            guard request.category == HookReminder.deferred, request.fire > date,
                  request.identifier == "hook.later.\(request.day).\(request.planID)" else { return nil }
            return PlannedNotification(planID: request.planID, day: request.day, date: request.fire, deferred: true)
        }
    }

    static func pending() async -> [Pending] {
        await withCheckedContinuation { continuation in
            UNUserNotificationCenter.current().getPendingNotificationRequests { requests in
                let managed = requests.filter {
                    [HookReminder.category, HookReminder.deferred].contains($0.content.categoryIdentifier) ||
                    $0.identifier.hasPrefix("hook.time.") || $0.identifier.hasPrefix("hook.later.")
                }
                continuation.resume(returning: managed.map { Pending(identifier: $0.identifier, parsed: Self($0)) })
            }
        }
    }

    func schedule() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .autoupdatingCurrent
        var parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: fire)
        parts.calendar = calendar
        parts.timeZone = calendar.timeZone
        let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.categoryIdentifier = category
        content.userInfo = ["plan": planID, "day": day.description]
        try await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: identifier,
                                                                              content: content, trigger: trigger))
    }
}
