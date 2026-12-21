import Foundation

/// 端末の時刻で毎週鳴らす予約。計画名や記録の有無は予約に含めない。
public struct PlanAlarm: Equatable, Sendable {
    public let planID: String
    public let id: UUID
    public let hour: Int
    public let minute: Int
    public let weekdays: [Int]

    public init?(_ plan: Plan) {
        let content = plan.content
        guard plan.status == .active, content.cue.kind == .time, content.reminder == .every,
              content.useAlarm == true, content.reminderTrial == nil,
              let time = NotificationSchedule.time(content.cue.time),
              content.cue.weekdays.allSatisfy({ (1...7).contains($0) }) else { return nil }
        planID = plan.id
        hour = time.hour
        minute = time.minute
        weekdays = content.cue.weekdays.isEmpty ? Array(1...7) : Set(content.cue.weekdays).sorted()
        let days = weekdays.map(String.init).joined(separator: ",")
        id = RitualBreak.stableAlarmID(namespace: "hook.plan", value: "\(planID):\(hour):\(minute):\(days)")
    }

    public typealias Remaining = [String: Set<UUID>]

    public enum Issue: Equatable, Sendable {
        case denied, failed, unconfirmed, previous
    }

    public enum ScheduleResult: Sendable { case scheduled, denied, failed }

    public struct Notice: Equatable, Sendable {
        public let issue: Issue
        public let usesNotification: Bool
    }

    /// 一覧の取得、取り消し、予約の順に結果を反映する。OS の処理は呼び出し側で行う。
    public struct Reconciliation: Sendable {
        public private(set) var remaining: Remaining
        public let cancellations: Set<UUID>
        private let missing: [PlanAlarm]
        private var targetPlanIDs: Set<String> = []
        private var issues: [String: Issue] = [:]

        public init(plans: [Plan], authorized: Bool, scheduled: Set<UUID>?, remaining: Remaining,
                    runs: [RitualRun] = [], reservations: [String: RitualBreak.Reservation] = [:], now: Date) {
            // 休止・保管中の計画には、選んだままでも状態を出さない。
            let targets = plans.compactMap(PlanAlarm.init)
            let selected = targets.map(\.planID)
            guard authorized else {
                // 許可が無い間は、OS に残る予約が鳴るか分からない。一覧が読めなくても控えを空にして通知に任せる。
                // 再び許可されたとき、本体を開く前に古い予約と通知が重ならないよう、計画の予約も取り消しておく。
                self.remaining = [:]
                cancellations = scheduled.map {
                    RitualBreak.alarmsToCancel(scheduled: $0, runs: runs, reservations: reservations, now: now)
                } ?? Set(remaining.values.joined())
                missing = []
                targetPlanIDs = Set(selected)
                for key in selected { issues[key] = .denied }
                return
            }
            guard let scheduled else {
                self.remaining = remaining
                cancellations = []
                missing = []
                for key in selected { issues[key] = .unconfirmed }
                for (key, ids) in remaining where !ids.isEmpty { issues[key] = .unconfirmed }
                return
            }
            var stored = Self.confirmed(remaining, in: scheduled)
            // 控えを書く前に止まった予約も、OS にあれば控え直す。通知と二重に鳴らさない。
            for target in targets where scheduled.contains(target.id) {
                stored[target.planID, default: []].insert(target.id)
            }
            self.remaining = stored
            targetPlanIDs = Set(selected)
            cancellations = RitualBreak.alarmsToCancel(scheduled: scheduled, runs: runs,
                reservations: reservations, now: now, keeping: Set(targets.map(\.id)))
            missing = targets.filter { !scheduled.contains($0.id) }
        }

        /// 全削除・置き換えだけは、一覧が読めなくても控えた ID で取り消しを試みる。
        public init(replacing remaining: Remaining, scheduled: Set<UUID>?, breakIDs: Set<UUID>) {
            self.remaining = scheduled.map { Self.confirmed(remaining, in: $0) } ?? remaining
            cancellations = breakIDs.union(remaining.values.joined()).union(scheduled ?? [])
            missing = []
        }

        private static func confirmed(_ remaining: Remaining, in scheduled: Set<UUID>) -> Remaining {
            remaining.compactMapValues { ids in
                let found = ids.intersection(scheduled)
                return found.isEmpty ? nil : found
            }
        }

        public mutating func recordCancellation(_ id: UUID, succeeded: Bool) {
            for (key, ids) in remaining where ids.contains(id) {
                if succeeded {
                    let rest = ids.subtracting([id])
                    remaining[key] = rest.isEmpty ? nil : rest
                } else {
                    issues[key] = .previous
                }
            }
        }

        /// 古い予約が消えたことを確認してから新しい時刻を足す。
        public var additions: [PlanAlarm] {
            missing.filter { remaining[$0.planID] == nil }
        }

        /// 予約を頼む直前に控える。頼んだあとに止まっても、拡張が通知を重ねない。
        public mutating func recordPending(_ alarm: PlanAlarm) {
            remaining[alarm.planID, default: []].insert(alarm.id)
        }

        public mutating func recordSchedule(_ alarm: PlanAlarm, result: ScheduleResult) {
            switch result {
            case .scheduled:
                remaining[alarm.planID, default: []].insert(alarm.id)
                return
            case .denied: issues[alarm.planID] = .denied
            case .failed: issues[alarm.planID] = .failed
            }
            // 予約できなかった分の控えを外し、通知で知らせられるようにする。
            if let rest = remaining[alarm.planID]?.subtracting([alarm.id]) {
                remaining[alarm.planID] = rest.isEmpty ? nil : rest
            }
        }

        public func notices(notificationsAllowed: Bool) -> [String: Notice] {
            var result: [String: Notice] = [:]
            for (key, issue) in issues {
                let fallback = notificationsAllowed && targetPlanIDs.contains(key) && remaining[key] == nil &&
                    (issue == .denied || issue == .failed)
                result[key] = Notice(issue: issue, usesNotification: fallback)
            }
            return result
        }
    }
}
