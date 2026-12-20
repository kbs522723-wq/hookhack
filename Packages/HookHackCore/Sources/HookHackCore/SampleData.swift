import Foundation

public struct SampleData: Equatable, Sendable {
    public let plans: [Plan]
    public let opportunities: [Opportunity]
    public let ritualStepSecondsByOpportunity: [String: [TimeInterval]]

    public static func make(reference: Date, calendar: Calendar) -> Self? {
        let today = calendar.startOfDay(for: reference)
        guard let firstDay = calendar.date(byAdding: .day, value: -20, to: today) else { return nil }
        let reading = Plan(id: "sample-reading", sort: 0, content: PlanContent(
            title: "読書", kind: .build, cue: Cue(kind: .routine, text: "夕食の食器を下げたら"),
            firstAction: "しおりのページを開く", fallbackCue: "帰宅して着替えたあと",
            environment: ["本を机に置く"], enjoyment: "好きな飲みものを用意する", unit: "ページ"
        ), createdAt: firstDay)
        let video = Plan(id: "sample-video", sort: 1, content: PlanContent(
            title: "動画", kind: .replace, cue: Cue(kind: .urge, text: "ベッドに入ったら"),
            firstAction: "枕元の本を1ページ開く", unit: "ページ", oldBehavior: "動画を開く",
            strategies: [.substitute]
        ), createdAt: firstDay)
        let bedtime = Plan(id: "sample-bedtime", sort: 2, content: PlanContent(
            title: "寝る準備", kind: .ritual, cue: Cue(kind: .time, text: "寝る時間になったら", time: "22:00"),
            firstAction: "明かりを落とす", steps: [
                RitualStep(id: "light", title: "明かりを落とす", essential: true),
                RitualStep(id: "clothes", title: "明日の服を置く"),
                RitualStep(id: "teeth", title: "歯を磨く", seconds: 120, essential: true)
            ], reminder: .thinned
        ), createdAt: firstDay)

        let plans = [reading, video, bedtime]
        var records: [Opportunity] = []
        for offset in 0..<21 {
            guard let date = calendar.date(byAdding: .day, value: offset, to: firstDay),
                  let day = LocalDay(date, calendar: calendar) else { return nil }
            for plan in plans {
                let hour: Int
                let outcome: Outcome
                switch plan.kind {
                case .build:
                    hour = 19
                    outcome = offset % 5 == 1 ? .skipped : .started
                case .replace:
                    guard offset.isMultiple(of: 2) else { continue }
                    hour = 21
                    outcome = offset.isMultiple(of: 6) ? .skipped : .started
                case .ritual:
                    hour = 22
                    outcome = offset.isMultiple(of: 7) ? .unknown : .started
                }
                guard let occurred = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: date)
                else { return nil }
                guard occurred <= reference, LocalDay(occurred, calendar: calendar) == day else { continue }
                let started = outcome == .started
                var record = Opportunity(
                    id: "\(plan.id)-\(day)", planID: plan.id, revision: plan.revision, localDay: day,
                    origin: plan.kind == .replace ? .manual : .scheduled, occurredAt: occurred,
                    outcome: outcome, startedAt: started ? occurred : nil
                )
                switch plan.kind {
                case .build:
                    if started && offset.isMultiple(of: 2) {
                        record.amount = Double(1 + offset % 5)
                        record.unit = reading.content.unit
                    }
                    if started { record.automatic = offset.isMultiple(of: 3) ? .partly : .yes }
                case .replace:
                    record.substitute = started ? .yes : .no
                    record.oldBehavior = offset.isMultiple(of: 4) || !started ? .yes : .no
                case .ritual:
                    if let week = WeekRange(containing: day) {
                        let scheduled = Schedule.days(for: bedtime, in: week, calendar: calendar)
                        let notified = Schedule.notificationDays(for: bedtime.id, mode: bedtime.content.reminder,
                                                                 in: week, scheduledDays: scheduled)
                        record.prompted = notified.contains(day)
                    }
                }
                records.append(record)
            }
        }
        // 当日の途中で未来の完了時刻を作らないよう、前日までの開始記録を使う。
        let recent = records.filter {
            $0.planID == bedtime.id && $0.outcome == .started && $0.occurredAt < today
        }.suffix(5)
        var times: [String: [TimeInterval]] = [:]
        for (row, brushing) in zip(recent, [150.0, 165.0, 160.0, 155.0, 170.0]) {
            times[row.id] = [15, 40, brushing]
        }
        return Self(plans: plans, opportunities: records, ritualStepSecondsByOpportunity: times)
    }
}
