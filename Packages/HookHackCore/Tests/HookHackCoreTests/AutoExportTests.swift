import Foundation
import HookHackCore
import Testing

private func file(_ day: String, _ time: String = "081205", set: String = "1a2b3c4d") throws -> ExportFile {
    try #require(ExportFile(name: "HookHack-\(day)-\(time)-\(set).json"))
}

@Test func exportFileNameUsesLocalDayAndTimeAndReadsBack() throws {
    var tokyo = Calendar(identifier: .gregorian)
    tokyo.timeZone = try #require(TimeZone(identifier: "Asia/Tokyo"))
    // UTC では前の日の 23:12:05。
    let date = try #require(ISO8601DateFormatter().date(from: "2026-12-23T23:12:05Z"))
    let made = try #require(ExportFile(at: date, calendar: tokyo, setID: "1a2b3c4d"))
    #expect(made.name == "HookHack-2026-12-24-081205-1a2b3c4d.json")
    #expect(made.label == "12月24日 8:12")
    #expect(ExportFile(name: made.name) == made)
    #expect(ExportFile(name: "HookHack-2026-12-24-235959-1a2b3c4d.json")?.label == "12月24日 23:59")
    #expect(ExportFile(at: date, calendar: tokyo, setID: "ABCDEFGH") == nil)
}

@Test func exportFileRejectsNamesItDidNotMake() {
    let names = [
        "HookHack-3F2504E0-4F89-41D3-9A0C-0305E82C3301.json",
        "HookHack-2026-12-24-081205-1a2b3c4d (1).json",
        "HookHack-2026-12-24-081205-1a2b3c4d.json.icloud",
        ".HookHack-2026-12-24-081205-1a2b3c4d.json",
        "HookHack-2026-02-30-081205-1a2b3c4d.json",
        "HookHack-2026-12-24-0812-1a2b3c4d.json",
        "HookHack-2026-12-24-240000-1a2b3c4d.json",
        "HookHack-2026-12-24-086000-1a2b3c4d.json",
        "HookHack-2026-12-24-081260-1a2b3c4d.json",
        "HookHack-2026-12-24-999999-1a2b3c4d.json",
        "HookHack-2026-12-24-081205-1A2B3C4D.json",
        "HookHack-2026-12-24--081205-1a2b3c4d.json",
        "HookHack-2026-12-24-1a2b3c4d.json",
        "HookHack-.json", "HookHack.json", "日記.json", ""
    ]
    for name in names { #expect(ExportFile(name: name) == nil, "\(name)") }
}

@Test func obsoleteKeepsFourteenDaysAndNeverChoosesWithinAPastDay() throws {
    let days = (1...20).map { $0 < 10 ? "2026-12-0\($0)" : "2026-12-\($0)" }
    var names = try days.dropLast().map { try file($0).name }
    // 5日前の日には、朝と夜の2つがある。夜が書き損じでも、朝のファイルを残す。
    let night = try file("2026-12-15", "210000").name
    names.append(night)
    let written = try file("2026-12-20", "070000")
    let removed = Set(written.obsolete(among: names + [written.name]))
    let expected = try Set(days.prefix(6).map { try file($0).name })
    #expect(removed == expected)
}

@Test func obsoleteReplacesOnlyTheSameDayOfTheSameSet() throws {
    let morning = try file("2026-12-24", "070000")
    let written = try file("2026-12-24", "210000")
    let otherSet = try file("2026-12-24", "070000", set: "ffffffff")
    let names = [morning.name, written.name, otherSet.name, "HookHack-2026-12-24-070000-1a2b3c4d (1).json", "日記.json"]
    #expect(written.obsolete(among: names) == [morning.name])
    #expect(written.obsolete(among: []) == [])
}

@Test func obsoleteNeverRemovesTheFileJustWritten() throws {
    // 時計を戻したあとに書くと、いま書いたファイルがいちばん古い日付になる。
    let written = try file("2026-01-01")
    let later = try (10...30).map { try file("2026-12-\($0)").name }
    let removed = written.obsolete(among: later + [written.name])
    #expect(!removed.contains(written.name))
    #expect(removed.count == later.count - (AutoExport.keptDays - 1))
    // 同じ日の中で時計が戻っても、いま書いたほうを残す。
    let evening = try file("2026-12-24", "210000")
    let earlier = try file("2026-12-24", "070000")
    #expect(earlier.obsolete(among: [evening.name, earlier.name]) == [evening.name])
}

@Test func autoExportRunsOnceADayAndWarnsAfterAWeekOfFailures() throws {
    var state = AutoExport(id: AutoExport.newID(), bookmark: Data([1]), folder: "控え", last: try file("2026-12-10"))
    let before = try #require(LocalDay("2026-12-09"))
    let same = try #require(LocalDay("2026-12-10"))
    let sixth = try #require(LocalDay("2026-12-16"))
    let seventh = try #require(LocalDay("2026-12-17"))
    #expect(!state.isDue(on: same))
    #expect(state.isDue(on: sixth))
    #expect(state.isDue(on: before))
    // 開かなかっただけの日は、失敗に数えない。
    #expect(!state.needsAttention(on: seventh))
    state.failure = "書けない"
    #expect(!state.needsAttention(on: sixth))
    #expect(state.needsAttention(on: seventh))
    let restored = try JSONDecoder().decode(AutoExport.self, from: JSONEncoder().encode(state))
    #expect(restored == state)
}

@Test func newSetNumberFitsTheFileName() throws {
    let id = AutoExport.newID()
    #expect(try file("2026-12-24", set: id).setID == id)
}
