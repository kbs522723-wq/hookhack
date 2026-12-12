import Foundation
import Testing
import HookHackCore

struct CoreFixture {
    let calendar: Calendar
    let monday: Date
    let week: WeekRange

    init() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Tokyo"))
        let monday = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 28)))
        self.calendar = calendar
        self.monday = monday
        week = try #require(WeekRange(containing: monday, calendar: calendar))
    }

    func plan(_ kind: PlanKind = .build, cue: Cue = Cue(), steps: [RitualStep] = []) -> Plan {
        Plan(id: "p", content: PlanContent(title: "計画", kind: kind, cue: cue,
                                           firstAction: "着手", steps: steps), createdAt: monday)
    }

    func record(_ id: String, _ outcome: Outcome, seconds: Int, planID: String = "p",
                prompted: Bool = false) throws -> Opportunity {
        let date = monday.addingTimeInterval(Double(seconds))
        let day = try #require(LocalDay(date, calendar: calendar))
        return Opportunity(id: id, planID: planID, revision: 1, localDay: day,
                           origin: .manual, occurredAt: date, outcome: outcome, prompted: prompted)
    }

    func metrics(_ records: [Opportunity], for plan: Plan) -> WeeklyMetrics {
        let days = Schedule.days(for: plan, in: week, calendar: calendar)
        return WeeklyMetrics.calculate(for: plan, in: week, scheduledDays: days, opportunities: records)
    }
}
