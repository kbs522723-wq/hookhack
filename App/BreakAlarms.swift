import ActivityKit
import AlarmKit
import Foundation
import HookHackCore
import HookHackStore
import SwiftUI

private nonisolated struct HookAlarmMetadata: AlarmMetadata {}

/// 休憩と計画のアラームは同じ OS の一覧で照合する。
actor BreakAlarms: BreakAlarmHandling {
    enum Call: Sendable {
        case schedule(UUID, Date)
        case schedulePlan(PlanAlarm)
        case cancel(UUID)
    }

    private nonisolated static let key = "ritualBreakReservations"
    private let sample: Bool
    private let fake: LaunchSettings.FakeAlarms?
    private(set) var calls: [Call] = []
    private var fakeIDs: Set<UUID> = []
    private var replacement = 0
    private(set) var notices: [String: PlanAlarm.Notice] = [:]
    private var remaining: PlanAlarm.Remaining {
        didSet {
            guard !sample, remaining != oldValue, let data = try? JSONEncoder().encode(remaining) else { return }
            HookEnvironment.defaults.set(data, forKey: PlanAlarmStore.key)
        }
    }
    private var reservations: [String: RitualBreak.Reservation] {
        didSet {
            guard !sample, reservations != oldValue else { return }
            HookEnvironment.defaults.set(try? JSONEncoder().encode(reservations), forKey: Self.key)
        }
    }

    init(settings: LaunchSettings) {
        sample = settings.seed != nil
        fake = settings.fakeAlarms
        remaining = settings.seed == nil ? PlanAlarmStore.read() : [:]
        if settings.seed == nil, let data = HookEnvironment.defaults.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode([String: RitualBreak.Reservation].self, from: data) {
            reservations = saved
        } else {
            reservations = [:]
        }
    }

    func isAuthorized() -> Bool {
        if sample { return fake == .authorized }
        return AlarmManager.shared.authorizationState == .authorized
    }

    /// 切り替えをオンにしたときだけ呼ぶ。
    func authorize() async -> Bool {
        if !sample, AlarmManager.shared.authorizationState == .notDetermined {
            return (try? await AlarmManager.shared.requestAuthorization()) == .authorized
        }
        return isAuthorized()
    }

    func current(for runID: String) -> RitualBreak.Reservation? {
        guard let item = reservations[runID], item.useAlarm == true, item.fire > .now,
              scheduledIDs()?.contains(RitualBreak.alarmID(for: runID)) == true else { return nil }
        return item
    }

    enum ScheduleResult: Equatable, Sendable { case scheduled, failed, cancelled }

    func schedule(_ item: RitualBreak.Reservation, for runID: String) async -> ScheduleResult {
        guard isAuthorized() else { return .failed }
        let id = RitualBreak.alarmID(for: runID)
        if sample {
            calls.append(.schedule(id, item.fire))
            fakeIDs.insert(id)
            reservations[runID] = item
            return .scheduled
        }
        // schedule が戻る前にも、記録の変更で照合が走る。
        reservations[runID] = item
        do {
            let title: LocalizedStringResource = switch item.minutes {
            case .five: "休憩の5分が過ぎた"
            case .ten: "休憩の10分が過ぎた"
            case .fifteen: "休憩の15分が過ぎた"
            }
            try await Self.schedule(id: id, at: .fixed(item.fire), title: title)
            // 予約待ちの間に再開・全削除された場合は、遅れて登録された分も消す。
            guard reservations[runID] == item else {
                if reservations[runID] == nil { try? cancel(id: id) }
                return .cancelled
            }
            return .scheduled
        } catch {
            guard reservations[runID] == item else { return .cancelled }
            reservations[runID] = nil
            return .failed
        }
    }

    private nonisolated static func schedule(id: UUID, at schedule: Alarm.Schedule,
                                             title: LocalizedStringResource) async throws {
        let alert: AlarmPresentation.Alert
        if #available(iOS 26.1, *) {
            alert = AlarmPresentation.Alert(title: title, secondaryButton: nil, secondaryButtonBehavior: nil)
        } else {
            let stop = AlarmButton(text: "停止", textColor: .white, systemImageName: "stop.fill")
            alert = AlarmPresentation.Alert(title: title, stopButton: stop, secondaryButton: nil,
                                            secondaryButtonBehavior: nil)
        }
        let attributes = AlarmAttributes(presentation: AlarmPresentation(alert: alert),
                                         metadata: HookAlarmMetadata(), tintColor: Ink.accent)
        let configuration = AlarmManager.AlarmConfiguration<HookAlarmMetadata>.alarm(
            schedule: schedule, attributes: attributes, stopIntent: nil, secondaryIntent: nil, sound: .default)
        _ = try await AlarmManager.shared.schedule(id: id, configuration: configuration)
    }

    private nonisolated static func schedulePlan(_ alarm: PlanAlarm) async throws {
        let days: [Locale.Weekday] = [.monday, .tuesday, .wednesday, .thursday, .friday, .saturday, .sunday]
        let time = Alarm.Schedule.Relative.Time(hour: alarm.hour, minute: alarm.minute)
        let schedule = Alarm.Schedule.relative(.init(time: time, repeats: .weekly(alarm.weekdays.map { days[$0 - 1] })))
        try await Self.schedule(id: alarm.id, at: schedule, title: "計画の時刻")
    }

    private func scheduledIDs() -> Set<UUID>? {
        if sample { return fakeIDs }
        do { return Set(try AlarmManager.shared.alarms.map(\.id)) }
        catch { return nil }
    }

    private func cancel(id: UUID) throws {
        if sample {
            calls.append(.cancel(id))
            fakeIDs.remove(id)
        } else {
            try AlarmManager.shared.cancel(id: id)
        }
    }

    /// 選び直しでは、前の予約が残ったまま次の通知やアラームを重ねない。
    func cancelBeforeReplacing(for runID: String) throws {
        let id = RitualBreak.alarmID(for: runID)
        guard reservations[runID] != nil || scheduledIDs()?.contains(id) == true else { return }
        do { try cancel(id: id) }
        catch {
            // すでに停止済みならそのまま選び直せる。
            guard scheduledIDs()?.contains(id) == false else { throw error }
        }
        reservations[runID] = nil
    }

    func cancel(for runID: String) {
        reservations[runID] = nil
        // 再開などで残った予約は次の照合でも取り消す。
        try? cancel(id: RitualBreak.alarmID(for: runID))
    }

    func cancelAll() {
        replacement += 1
        let ids = Set(reservations.keys.map { RitualBreak.alarmID(for: $0) })
        var changes = PlanAlarm.Reconciliation(replacing: remaining, scheduled: scheduledIDs(), breakIDs: ids)
        reservations.removeAll()
        applyCancellations(&changes)
        notices = changes.notices(notificationsAllowed: false)
    }

    private func applyCancellations(_ changes: inout PlanAlarm.Reconciliation) {
        remaining = changes.remaining
        for id in changes.cancellations {
            do {
                try cancel(id: id)
                changes.recordCancellation(id, succeeded: true)
                remaining = changes.remaining
            } catch {
                changes.recordCancellation(id, succeeded: false)
            }
        }
    }

    func reconcile(_ store: HookStore, notificationsAllowed: Bool) async {
        let version = replacement
        guard let plans = try? await store.plans() else { return }
        // 通知の照合を待つ間にも選び直せるので、ここで実行を読み直す。
        var before: [String: RitualBreak.Reservation]
        var runs: [RitualRun]
        repeat {
            before = reservations
            guard let latest = try? await store.ongoingRuns() else { return }
            runs = latest
        } while before != reservations
        guard version == replacement else { return }
        let authorized = isAuthorized()
        let scheduled = scheduledIDs()
        let now = Date()
        var changes = PlanAlarm.Reconciliation(plans: plans, authorized: authorized, scheduled: scheduled,
            remaining: remaining, runs: runs, reservations: reservations, now: now)
        // 許可が無いときは、一覧が読めなくても控えを空にし、控えた ID の取り消しを試みる。
        applyCancellations(&changes)
        guard scheduled != nil else {
            notices = changes.notices(notificationsAllowed: notificationsAllowed)
            return
        }
        let paused = Set(runs.filter { $0.state == .paused }.map(\.id))
        reservations = reservations.filter { paused.contains($0.key) && $0.value.fire > now }
        for alarm in changes.additions {
            // 先の予約を待つ間に設定で許可が取り消される場合がある。
            guard isAuthorized() else {
                changes.recordSchedule(alarm, result: .denied)
                continue
            }
            changes.recordPending(alarm)
            remaining = changes.remaining
            do {
                if sample {
                    calls.append(.schedulePlan(alarm))
                    fakeIDs.insert(alarm.id)
                } else {
                    try await Self.schedulePlan(alarm)
                }
                // OS の応答待ちに全削除・置き換えが済んだ場合は、遅れて成功した分だけを消す。
                guard version == replacement else {
                    var late = PlanAlarm.Reconciliation(replacing: remaining, scheduled: nil, breakIDs: [])
                    late.recordSchedule(alarm, result: .scheduled)
                    remaining = late.remaining
                    if (try? cancel(id: alarm.id)) != nil {
                        late.recordCancellation(alarm.id, succeeded: true)
                        remaining = late.remaining
                    }
                    return
                }
                changes.recordSchedule(alarm, result: .scheduled)
                remaining = changes.remaining
            } catch {
                guard version == replacement else { return }
                changes.recordSchedule(alarm, result: isAuthorized() ? .failed : .denied)
                remaining = changes.remaining
            }
        }
        notices = changes.notices(notificationsAllowed: notificationsAllowed)
    }
}
