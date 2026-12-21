import Foundation
import HookHackCore
import Testing

private func wakePlan(_ id: String = "起床:見本", time: String = "07:00", days: [Int] = []) -> Plan {
    let content = PlanContent(title: "起床", kind: .build, cue: Cue(kind: .time, time: time, weekdays: days),
                              firstAction: "カーテンを開ける", reminder: .every, useAlarm: true)
    return Plan(id: id, content: content, createdAt: Date(timeIntervalSinceReferenceDate: 0))
}

@Test func planAlarmRequiresAnActiveTimePlanWithEveryReminderAndNoTrial() throws {
    let f = try CoreFixture()
    let original = wakePlan()
    #expect(PlanAlarm(original) != nil)
    for status in [PlanStatus.paused, .archived] {
        var plan = original
        plan.status = status
        #expect(PlanAlarm(plan) == nil)
    }
    for kind in [CueKind.routine, .event, .urge] {
        var plan = original
        plan.content.cue.kind = kind
        #expect(PlanAlarm(plan) == nil)
        #expect(plan.content.normalizingAlarm().useAlarm == nil)
    }
    for mode in [ReminderMode.off, .thinned] {
        var plan = original
        plan.content.reminder = mode
        #expect(PlanAlarm(plan) == nil)
        #expect(plan.content.normalizingAlarm().useAlarm == nil)
    }
    for choice in [false, nil] as [Bool?] {
        var plan = original
        plan.content.useAlarm = choice
        #expect(PlanAlarm(plan) == nil)
    }
    var trial = original
    trial.content.reminderTrial = try #require(ReminderTrial(startedOn: f.week.start, previousReminder: .every))
    #expect(PlanAlarm(trial) == nil)
    #expect(original.content.applyingReminderTrial(.start, on: f.week.start) == nil)
}

@Test func planAlarmReadsOptionalChoiceAndPreservesItForEveryTimeReminder() throws {
    let decoder = JSONDecoder()
    for json in ["{}", #"{"useAlarm":null}"#, #"{"useAlarm":"true"}"#, #"{"useAlarm":1}"#] {
        let content = try decoder.decode(PlanContent.self, from: Data(json.utf8))
        #expect(content.useAlarm == nil)
    }
    for choice in [true, false, nil] as [Bool?] {
        var content = wakePlan().content
        content.useAlarm = choice
        let data = try JSONEncoder().encode(content.normalizingAlarm())
        #expect(try decoder.decode(PlanContent.self, from: data) == content)
    }
}

@Test func planAlarmValidatesTimeAndUsesSortedMondayBasedWeekdays() throws {
    let first = try #require(PlanAlarm(wakePlan(time: "00:00")))
    #expect(first.hour == 0 && first.minute == 0)
    #expect(first.weekdays == Array(1...7))
    let last = try #require(PlanAlarm(wakePlan(time: "23:59", days: [7, 1, 7])))
    #expect(last.hour == 23 && last.minute == 59)
    #expect(last.weekdays == [1, 7])
    for text in ["24:00", "-1:00", "07:60", "07:-1", "07:", "7", "07::00", "朝"] {
        #expect(PlanAlarm(wakePlan(time: text)) == nil)
    }
    var missing = wakePlan()
    missing.content.cue.time = nil
    #expect(PlanAlarm(missing) == nil)
    for days in [[1, 0], [7, 8], [-1]] {
        #expect(PlanAlarm(wakePlan(days: days)) == nil)
    }
}

@Test func planAlarmIDDependsOnlyOnPlanTimeAndNormalizedDays() throws {
    let alarm = try #require(PlanAlarm(wakePlan(days: [5, 1, 3, 1])))
    let id = alarm.id
    #expect(PlanAlarm(wakePlan(days: [5, 1, 3, 1]))?.id == id)
    #expect(PlanAlarm(wakePlan(days: [1, 3, 5]))?.id == id)
    #expect(PlanAlarm(wakePlan(days: Array(1...7)))?.id == PlanAlarm(wakePlan())?.id)
    #expect(PlanAlarm(wakePlan("別", days: [1, 3, 5]))?.id != id)
    #expect(PlanAlarm(wakePlan(time: "08:00", days: [1, 3, 5]))?.id != id)
    #expect(PlanAlarm(wakePlan(time: "07:01", days: [1, 3, 5]))?.id != id)
    #expect(PlanAlarm(wakePlan(days: [1, 3]))?.id != id)
    #expect(id.uuidString.split(separator: "-")[2].first == "8")
    #expect(id != RitualBreak.alarmID(for: "起床:見本:7:0:1,3,5"))
}

@Test func planAlarmUnreadableListPreservesEveryIDAndReportsBothChoices() throws {
    let selected = wakePlan()
    var off = wakePlan("off")
    off.content.useAlarm = false
    let saved: PlanAlarm.Remaining = [off.id: [UUID(), UUID()], "empty": []]
    let changes = PlanAlarm.Reconciliation(plans: [selected, off], authorized: true, scheduled: nil,
                                           remaining: saved, now: .distantPast)
    #expect(changes.remaining == saved)
    #expect(changes.cancellations.isEmpty && changes.additions.isEmpty)
    let notices = changes.notices(notificationsAllowed: true)
    #expect(notices[selected.id]?.issue == .unconfirmed)
    #expect(notices[off.id]?.issue == .unconfirmed)
    #expect(notices[off.id]?.usesNotification == false)
    #expect(notices["empty"] == nil)
}

@Test func planAlarmDenialAndScheduleFailureOnlyOfferAvailableNotifications() throws {
    let plan = wakePlan()
    let alarm = try #require(PlanAlarm(plan))
    let saved: PlanAlarm.Remaining = [plan.id: [alarm.id]]
    let denied = PlanAlarm.Reconciliation(plans: [plan], authorized: false, scheduled: [],
                                          remaining: saved, now: .distantPast)
    #expect(denied.additions.isEmpty && denied.remaining.isEmpty)
    #expect(denied.notices(notificationsAllowed: true)[plan.id]?.issue == .denied)
    #expect(denied.notices(notificationsAllowed: true)[plan.id]?.usesNotification == true)
    #expect(denied.notices(notificationsAllowed: false)[plan.id]?.usesNotification == false)
    // 許可が無い間は OS に残る予約が鳴るか分からないので、控えを空にして通知に任せる。
    let existing = PlanAlarm.Reconciliation(plans: [plan], authorized: false, scheduled: [alarm.id],
                                            remaining: saved, now: .distantPast)
    // 再び許可されたとき、本体を開く前に古い予約と通知が重ならないよう、計画の予約も取り消す。
    #expect(existing.cancellations == [alarm.id] && existing.additions.isEmpty)
    #expect(existing.remaining.isEmpty)
    #expect(existing.notices(notificationsAllowed: true)[plan.id]?.usesNotification == true)
    // 許可が無いと一覧も読めない場合がある。そのときも控えを空にし、控えた ID の取り消しを試みる。
    let unreadable = PlanAlarm.Reconciliation(plans: [plan], authorized: false, scheduled: nil,
                                              remaining: saved, now: .distantPast)
    #expect(unreadable.remaining.isEmpty && unreadable.additions.isEmpty)
    #expect(unreadable.cancellations == [alarm.id])
    #expect(unreadable.notices(notificationsAllowed: true)[plan.id]?.issue == .denied)
    #expect(unreadable.notices(notificationsAllowed: true)[plan.id]?.usesNotification == true)
    var failed = PlanAlarm.Reconciliation(plans: [plan], authorized: true, scheduled: [],
                                          remaining: saved, now: .distantPast)
    #expect(failed.additions == [alarm])
    var revoked = failed
    revoked.recordSchedule(alarm, result: .denied)
    #expect(revoked.remaining.isEmpty)
    #expect(revoked.notices(notificationsAllowed: true)[plan.id]?.issue == .denied)
    #expect(revoked.notices(notificationsAllowed: true)[plan.id]?.usesNotification == true)
    // 予約を頼む直前に控え、失敗したら外す。
    failed.recordPending(alarm)
    #expect(failed.remaining == [plan.id: [alarm.id]])
    #expect(failed.additions.isEmpty)
    failed.recordSchedule(alarm, result: .failed)
    #expect(failed.remaining.isEmpty)
    #expect(failed.notices(notificationsAllowed: true)[plan.id]?.issue == .failed)
    #expect(failed.notices(notificationsAllowed: true)[plan.id]?.usesNotification == true)
    #expect(failed.notices(notificationsAllowed: false)[plan.id]?.usesNotification == false)
}

@Test func planAlarmChangesTimeOnlyAfterCancellationAndKeepsPausedBreaks() throws {
    let f = try CoreFixture()
    let ritual = f.plan(.ritual, steps: [RitualStep(id: "step", title: "本を開く")])
    let run = try #require(RitualRun.start(id: "run", plan: ritual, opportunityID: "o", at: f.monday))
    let paused = run.pausing(at: f.monday)
    let item = RitualBreak.Reservation(minutes: .five, fire: f.monday + 300, useAlarm: true)
    let kept = RitualBreak.alarmID(for: run.id)
    let old = try #require(PlanAlarm(wakePlan()))
    let plan = wakePlan(time: "08:00")
    let new = try #require(PlanAlarm(plan))
    func compare(_ id: UUID) -> PlanAlarm.Reconciliation {
        PlanAlarm.Reconciliation(plans: [plan], authorized: true, scheduled: [id, kept],
            remaining: [plan.id: [id]], runs: [paused], reservations: [run.id: item], now: f.monday)
    }
    var failed = compare(old.id)
    #expect(failed.cancellations == [old.id])
    #expect(failed.additions.isEmpty)
    failed.recordCancellation(old.id, succeeded: false)
    #expect(failed.remaining == [plan.id: [old.id]])
    #expect(failed.additions.isEmpty)
    #expect(failed.notices(notificationsAllowed: true)[plan.id]?.issue == .previous)
    #expect(failed.notices(notificationsAllowed: true)[plan.id]?.usesNotification == false)

    var retry = compare(old.id)
    retry.recordCancellation(old.id, succeeded: true)
    #expect(retry.additions == [new])
    retry.recordSchedule(new, result: .scheduled)
    #expect(retry.remaining == [plan.id: [new.id]])
    #expect(retry.notices(notificationsAllowed: true).isEmpty)
    let unchanged = compare(new.id)
    #expect(unchanged.cancellations.isEmpty && unchanged.additions.isEmpty)
    #expect(unchanged.remaining == retry.remaining)
    #expect(unchanged.notices(notificationsAllowed: true).isEmpty)
}

@Test func planAlarmRecordsAnAlarmFoundInTheListAndIgnoresPausedPlans() throws {
    let plan = wakePlan()
    let alarm = try #require(PlanAlarm(plan))
    // 予約の直後に止まり、控えを書けなかった場合。
    let recovered = PlanAlarm.Reconciliation(plans: [plan], authorized: true, scheduled: [alarm.id],
                                             remaining: [:], now: .distantPast)
    #expect(recovered.remaining == [plan.id: [alarm.id]])
    #expect(recovered.cancellations.isEmpty && recovered.additions.isEmpty)
    #expect(recovered.notices(notificationsAllowed: true).isEmpty)
    var paused = wakePlan("休止")
    paused.status = .paused
    let unreadable = PlanAlarm.Reconciliation(plans: [paused], authorized: true, scheduled: nil,
                                              remaining: [:], now: .distantPast)
    #expect(unreadable.notices(notificationsAllowed: true).isEmpty)
    let denied = PlanAlarm.Reconciliation(plans: [paused], authorized: false, scheduled: [],
                                          remaining: [:], now: .distantPast)
    #expect(denied.notices(notificationsAllowed: true).isEmpty)
}

@Test func planAlarmCleanupRetriesOnlyIDsThatMayStillExist() throws {
    let alarm = try #require(PlanAlarm(wakePlan()))
    let other = UUID()
    let saved: PlanAlarm.Remaining = [alarm.planID: [alarm.id, other]]
    let removed = PlanAlarm.Reconciliation(plans: [], authorized: true, scheduled: [alarm.id],
                                           remaining: saved, now: .distantPast)
    #expect(removed.cancellations == [alarm.id])
    #expect(removed.remaining == [alarm.planID: [alarm.id]])
    let pause = UUID()
    var all = PlanAlarm.Reconciliation(replacing: saved, scheduled: nil, breakIDs: [pause])
    #expect(all.cancellations == [alarm.id, other, pause])
    #expect(all.remaining == saved)
    all.recordCancellation(alarm.id, succeeded: false)
    all.recordCancellation(other, succeeded: true)
    #expect(all.remaining == [alarm.planID: [alarm.id]])
    let orphan = UUID()
    let readable = PlanAlarm.Reconciliation(replacing: saved, scheduled: [other, orphan], breakIDs: [])
    #expect(readable.cancellations == [alarm.id, other, orphan])
    #expect(readable.remaining == [alarm.planID: [other]])
}

@Test func planAlarmExcludesRegularAndDeferredNotificationsBeforeTheLimit() throws {
    let f = try CoreFixture()
    var plans = (0...60).map { wakePlan(String(format: "%02d", $0)) }
    plans[0].content.useAlarm = false
    let saved: PlanAlarm.Remaining = ["00": [UUID()], "01": []]
    let slots = NotificationSchedule.upcoming(plans: plans, recordedToday: [], now: f.monday,
                                              calendar: f.calendar, remaining: saved)
    #expect(slots.count == 60)
    #expect(slots.first?.planID == "01" && slots.last?.planID == "60")
    #expect(slots.allSatisfy { $0.day == f.week.start })
    let later = ["00", "01", "02"].map {
        PlannedNotification(planID: $0, day: f.week.start, date: f.monday + 1800, deferred: true)
    }
    let eligible = NotificationSchedule.eligibleDeferrals(later, plans: plans, recordedToday: [],
        today: f.week.start, now: f.monday, calendar: f.calendar, remaining: saved)
    #expect(eligible.map(\.planID) == ["01", "02"])
}
