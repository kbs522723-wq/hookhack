import Foundation
import HookHackCore
import Testing

@Test func reminderTrialUsesSevenCalendarDaysAcrossMonthAndYearEnds() throws {
    for (start, first, last) in [
        ("2024-02-28", "2024-02-29", "2024-03-06"),
        ("2026-04-30", "2026-05-01", "2026-05-07"),
        ("2026-12-28", "2026-12-29", "2027-01-04"),
        ("2026-12-31", "2027-01-01", "2027-01-07")
    ] {
        let day = try #require(LocalDay(start))
        let trial = try #require(ReminderTrial(startedOn: day, previousReminder: .every))
        #expect(trial.startedOn == day)
        #expect(trial.firstDay.description == first)
        #expect(trial.lastDay.description == last)
    }
}

@Test func reminderTrialWaitsForAChoiceOnlyAfterTheLastDay() throws {
    let start = try #require(LocalDay("2026-12-20"))
    let trial = try #require(ReminderTrial(startedOn: start, previousReminder: .thinned))
    let next = try #require(LocalDay("2026-12-28"))
    #expect(trial.state(on: start) == .running)
    #expect(trial.state(on: trial.firstDay) == .running)
    #expect(trial.state(on: trial.lastDay) == .running)
    #expect(trial.state(on: next) == .awaitingChoice)
    #expect(ReminderTrial(startedOn: start, previousReminder: .off) == nil)
}

@Test func planContentReadsLegacyJSONAndPreservesReminderTrial() throws {
    let json = Data(#"{"title":"読書","kind":"build","firstAction":"本を開く","reminder":"thinned"}"#.utf8)
    let legacy = try JSONDecoder().decode(PlanContent.self, from: json)
    #expect(legacy.reminderTrial == nil)
    #expect(legacy.reminder == .thinned)

    let start = try #require(LocalDay("2026-12-20"))
    let content = try #require(legacy.applyingReminderTrial(.start, on: start))
    let data = try JSONEncoder().encode(content)
    let decoded = try JSONDecoder().decode(PlanContent.self, from: data)
    #expect(decoded == content)
    #expect(decoded.reminderTrial?.previousReminder == .thinned)
}

@Test func planContentDropsAnUnreadableReminderTrial() throws {
    let json = Data(#"{"title":"読書","kind":"build","firstAction":"本を開く","reminder":"off","reminderTrial":{"startedOn":"2026-12-20","firstDay":"2026-12-21","lastDay":"2026-12-30","previousReminder":"every"}}"#.utf8)
    let content = try JSONDecoder().decode(PlanContent.self, from: json)
    #expect(content.reminderTrial == nil)
    #expect(content.reminder == .off)
    #expect(content.title == "読書")
}

@Test(arguments: [ReminderMode.every, .thinned])
func reminderTrialKeepsLaterEditsAndOnlyRestoresByChoice(_ mode: ReminderMode) throws {
    let original = PlanContent(title: "読書", kind: .build, cue: Cue(kind: .time, time: "20:00"),
                               firstAction: "本を開く", reminder: mode)
    let day = try #require(LocalDay("2026-12-20"))
    var running = try #require(original.applyingReminderTrial(.start, on: day))
    let trial = try #require(running.reminderTrial)
    #expect(running.reminder == .off)
    #expect(running.applyingReminderTrial(.start, on: day) == nil)
    #expect(running.applyingReminderTrial(.restore, on: trial.lastDay) == nil)
    running.firstAction = "しおりを外す"
    let after = try #require(LocalDay("2026-12-28"))
    let kept = try #require(running.applyingReminderTrial(.keep, on: after))
    let restored = try #require(running.applyingReminderTrial(.restore, on: after))
    #expect(kept.reminder == .off && kept.reminderTrial == nil)
    #expect(restored.reminder == mode && restored.reminderTrial == nil)
    #expect(kept.firstAction == running.firstAction && restored.firstAction == running.firstAction)

    var unscheduled = running
    unscheduled.cue = Cue(kind: .event, text: "席に戻ったら")
    unscheduled.reminder = mode
    #expect(unscheduled.applyingReminderTrial(.keep, on: after)?.reminder == .off)
    #expect(unscheduled.applyingReminderTrial(.restore, on: after)?.reminder == .off)
}
