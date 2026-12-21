import ActivityKit
import AlarmKit
import Foundation
import HookHackCore
import HookHackStore
import SwiftUI

private nonisolated struct BreakAlarmMetadata: AlarmMetadata {}

/// 休憩のアラームはこの端末だけで扱う。予約 ID は保存せず、実行 ID から毎回求める。
actor BreakAlarms: BreakAlarmHandling {
    enum Call: Sendable {
        case schedule(UUID, Date)
        case cancel(UUID)
    }

    private nonisolated static let key = "ritualBreakReservations"
    private let sample: Bool
    private let fake: LaunchSettings.FakeAlarms?
    private(set) var calls: [Call] = []
    private var fakeIDs: Set<UUID> = []
    private var reservations: [String: RitualBreak.Reservation] {
        didSet {
            guard !sample, reservations != oldValue else { return }
            HookEnvironment.defaults.set(try? JSONEncoder().encode(reservations), forKey: Self.key)
        }
    }

    init(settings: LaunchSettings) {
        sample = settings.seed != nil
        fake = settings.fakeAlarms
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
            let attributes = AlarmAttributes(presentation: Self.presentation(for: item.minutes),
                                             metadata: BreakAlarmMetadata(), tintColor: Ink.accent)
            let configuration = AlarmManager.AlarmConfiguration<BreakAlarmMetadata>.alarm(
                schedule: .fixed(item.fire), attributes: attributes, stopIntent: nil,
                secondaryIntent: nil, sound: .default)
            _ = try await AlarmManager.shared.schedule(id: id, configuration: configuration)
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

    private nonisolated static func presentation(for duration: RitualBreak) -> AlarmPresentation {
        let title: LocalizedStringResource = switch duration {
        case .five: "休憩の5分が過ぎた"
        case .ten: "休憩の10分が過ぎた"
        case .fifteen: "休憩の15分が過ぎた"
        }
        let alert: AlarmPresentation.Alert
        if #available(iOS 26.1, *) {
            alert = AlarmPresentation.Alert(title: title, secondaryButton: nil, secondaryButtonBehavior: nil)
        } else {
            let stop = AlarmButton(text: "停止", textColor: .white, systemImageName: "stop.fill")
            alert = AlarmPresentation.Alert(title: title, stopButton: stop, secondaryButton: nil,
                                            secondaryButtonBehavior: nil)
        }
        return AlarmPresentation(alert: alert)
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
        // 明示的な全削除・置き換えでは、一覧が読めなくても端末に控えた分を取り消せる。
        var ids = Set(reservations.keys.map { RitualBreak.alarmID(for: $0) })
        if let scheduled = scheduledIDs() { ids.formUnion(scheduled) }
        reservations.removeAll()
        for id in ids { try? cancel(id: id) }
    }

    func reconcile(_ store: HookStore) async {
        // 通知の照合を待つ間にも選び直せるので、ここで実行を読み直す。
        var before: [String: RitualBreak.Reservation]
        var runs: [RitualRun]
        repeat {
            before = reservations
            guard let latest = try? await store.ongoingRuns() else { return }
            runs = latest
        } while before != reservations
        guard let scheduled = scheduledIDs() else { return }
        let now = Date()
        let remove = RitualBreak.alarmsToCancel(scheduled: scheduled, runs: runs,
                                                reservations: reservations, now: now)
        for id in remove { try? cancel(id: id) }
        let paused = Set(runs.filter { $0.state == .paused }.map(\.id))
        reservations = reservations.filter { paused.contains($0.key) && $0.value.fire > now }
    }
}
