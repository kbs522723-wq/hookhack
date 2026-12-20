import Foundation
import HookHackCore
import Testing

@Test func breakAlarmUsesTheRunUUIDOrAStableIDForImportedRuns() throws {
    let uuid = try #require(UUID(uuidString: "bd6e1b60-5243-4b60-9039-b93f9415ba35"))
    #expect(RitualBreak.alarmID(for: uuid.uuidString.lowercased()) == uuid)
    #expect(RitualBreak.alarmID(for: "legacy-run").uuidString == "98788ABC-3724-8570-A2C0-F5404F2E4F0C")
    #expect(RitualBreak.alarmID(for: "legacy-run") != RitualBreak.alarmID(for: "legacy-run-2"))
}

@Test func breakReservationKeepsTheTimeWhenAlarmChoiceIsMissingOrInvalid() throws {
    let decoder = JSONDecoder()
    for json in [
        #"{"minutes":10,"fire":600}"#,
        #"{"minutes":10,"fire":600,"useAlarm":null}"#,
        #"{"minutes":10,"fire":600,"useAlarm":"true"}"#,
        #"{"minutes":10,"fire":600,"useAlarm":1}"#
    ] {
        let item = try decoder.decode(RitualBreak.Reservation.self, from: Data(json.utf8))
        #expect(item.minutes == .ten)
        #expect(item.fire == Date(timeIntervalSince1970: 600))
        #expect(item.useAlarm == nil)
    }
    for choice in [true, false, nil] as [Bool?] {
        let item = RitualBreak.Reservation(minutes: .five, fire: Date(timeIntervalSinceReferenceDate: 300),
                                           useAlarm: choice)
        let data = try JSONEncoder().encode(item)
        #expect(try decoder.decode(RitualBreak.Reservation.self, from: data) == item)
    }
}

@Test func breakAlarmCleanupKeepsOnlyFutureAlarmsForPausedRuns() throws {
    let f = try CoreFixture()
    let plan = f.plan(.ritual, steps: [RitualStep(id: "step", title: "本を開く")])
    let now = f.monday
    func run(_ id: String) throws -> RitualRun {
        try #require(RitualRun.start(id: id, plan: plan, opportunityID: id, at: now - 60))
    }
    let paused = try ["keep", "due", "past", "ordinary", "legacy", "off"].map { try run($0).pausing(at: now) }
    let other = try [run("running"), run("finished").completingStep(at: now), run("ended").abandoning(at: now)]
    let runs = paused + other
    let ids = runs.map(\.id) + ["deleted", "unknown"]
    let scheduled = Set(ids.map { RitualBreak.alarmID(for: $0) })
    let future = RitualBreak.Reservation(minutes: .ten, fire: now + 600, useAlarm: true)
    var items = Dictionary(uniqueKeysWithValues: ids.map { ($0, future) })
    items["due"] = .init(minutes: .five, fire: now, useAlarm: true)
    items["past"] = .init(minutes: .five, fire: now - 1, useAlarm: true)
    items["ordinary"] = .init(minutes: .five, fire: now + 300, useAlarm: false)
    items["legacy"] = .init(minutes: .five, fire: now + 300)
    items["off"] = nil
    items["unknown"] = nil
    let removed = RitualBreak.alarmsToCancel(scheduled: scheduled, runs: runs, reservations: items, now: now)
    #expect(removed == scheduled.subtracting([RitualBreak.alarmID(for: "keep")]))
    #expect(RitualBreak.alarmsToCancel(scheduled: nil, runs: runs, reservations: items, now: now).isEmpty)
    #expect(RitualBreak.alarmsToCancel(scheduled: scheduled, runs: [], reservations: items, now: now) == scheduled)
}
