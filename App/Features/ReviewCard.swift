import Charts
import SwiftUI
import HookHackCore

struct ReviewCard: View {
    @Environment(\.hookReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var typeSize
    let review: PlanReview
    let period: ReviewPeriod
    let expanded: Bool
    let toggle: () -> Void
    let sheet: (ReviewSheet) -> Void

    private var weeks: ArraySlice<ReviewWeek> { review.selected(period) }
    private var plan: Plan { review.plan }

    var body: some View {
        PaperCard {
            Button(action: toggle) {
                HStack {
                    Text(plan.content.title).font(.title3.weight(.semibold)).skeletonInk()
                    Spacer()
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                }
                .frame(minHeight: Space.hit).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(expanded ? "割合を表示中" : "割合を表示")
            .accessibilityIdentifier("review.row.\(plan.id)")

            if expanded {
                details
                if plan.kind == .replace { replacementDetails }
            }

            let columns = Array(repeating: GridItem(.flexible(), alignment: .topLeading), count: typeSize.isAccessibilitySize ? 1 : 2)
            LazyVGrid(columns: columns, alignment: .leading, spacing: Space.small) {
                let scheduled = weeks.compactMap(\.scheduled)
                metric("予定", scheduled.isEmpty ? "対象外" : "\(scheduled.reduce(0, +))日", "scheduled")
                count("機会", \.opportunities, "opportunities")
                count("始めた", \.started, "started")
                count("見送り", \.skipped, "skipped")
                count("結果不明", \.unknown, "unknown")
                metric("実行量", amount, "amount")
                count("通知なしで始めた", \.unpromptedStarts, "unprompted")
                metric("戻れた", "\(weeks.total(\.returned))回（保留\(weeks.total(\.pending))）", "returned")
                if plan.kind == .replace {
                    metric("元の行動", "\(weeks.reduce(0) { $0 + ($1.metrics.replacement?.oldBehavior ?? 0) })回", "old")
                    metric("代わりの行動", "\(weeks.reduce(0) { $0 + ($1.metrics.replacement?.substitute ?? 0) })回", "substitute")
                }
            }

            let finding = weeks.finding(reminders: plan.content.reminder != .off)
            if plan.content.reminderTrial != nil {
                Divider()
                ReviewReminderTrial(review: review)
            } else if let edit = finding.edit {
                Divider()
                Button {
                    sheet(.edit(plan, edit.field))
                } label: {
                    HStack {
                        Text(edit.text).multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Image(systemName: "pencil")
                    }
                    .frame(minHeight: Space.hit).contentShape(Rectangle()).skeletonInk()
                }
                .accessibilityHint("計画の該当する項目を編集")
                .accessibilityIdentifier("review.finding.\(plan.id)")
                if plan.status == .active, plan.content.reminder != .off,
                   finding == .reminderDependent || finding == .stableStarts {
                    ReviewReminderTrial(review: review)
                }
            }

            Text("週ごとの開始回数").font(.subheadline.weight(.medium)).skeletonInk()
            Chart(Array(review.trend(period)), id: \.range.start) { week in
                let start = week.range.start
                BarMark(x: .value("週の始まり", "\(start.month)/\(start.day)"),
                        y: .value("始めた回数", week.metrics.started))
                    .foregroundStyle(Ink.accent)
            }
            .tint(Ink.accent).frame(height: 86).skeletonInk()
            .accessibilityIdentifier("review.chart.\(plan.id)")

            if period == .four {
                Menu("週のふりかえり") {
                    ForEach(Array(weeks.reversed()), id: \.range.start) { week in
                        Button("\(week.range.start.month)/\(week.range.start.day)の週") {
                            sheet(.reflection(plan, week.range))
                        }
                    }
                }
                .buttonStyle(HookButton()).accessibilityIdentifier("review.reflect.\(plan.id)")
            } else if let week = weeks.last {
                Button("週のふりかえり") { sheet(.reflection(plan, week.range)) }
                    .buttonStyle(HookButton()).accessibilityIdentifier("review.reflect.\(plan.id)")
            }
        }
    }

    private var amount: String {
        var sums: [String: Double] = [:]
        for week in weeks {
            for group in week.metrics.amountsByUnit.values { sums[group.unit, default: 0] += group.total }
        }
        guard !sums.isEmpty else { return "記録なし" }
        let unit = plan.content.unit ?? ""
        let primary = sums.removeValue(forKey: unit).map { "\($0.formatted())\(unit)" }
        let others = sums.sorted { $0.key < $1.key }.map { "\($0.value.formatted())\($0.key)" }.joined(separator: "、")
        guard let primary else { return others }
        return others.isEmpty ? primary : "\(primary)（ほかに \(others)）"
    }

    private func count(_ label: String, _ key: KeyPath<WeeklyMetrics, Int>, _ id: String) -> some View {
        metric(label, "\(weeks.total(key))回", id)
    }

    private func metric(_ label: String, _ value: String, _ id: String) -> some View {
        VStack(alignment: .leading, spacing: Space.tiny) {
            Text(label).font(.caption).skeletonInk()
            Text(value).font(.headline).monospacedDigit().skeletonInk()
                .contentTransition(reduced ? .identity : .numericText())
                .animation(reduced ? nil : Motion.quick, value: value)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label)、\(value)")
        .accessibilityIdentifier("review.\(id).\(plan.id)")
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: Space.small) {
            ratio("始めた", weeks.total(\.started), of: weeks.total(\.opportunities), meaning: "結果が分かる機会")
            ratio("通知なし", weeks.total(\.unpromptedStarts), of: weeks.total(\.started), meaning: "始めた機会")
            let returned = weeks.total(\.returned)
            ratio("戻れた", returned, of: returned + weeks.total(\.didNotReturn), meaning: "次の結果が分かる見送り")
            let counts = weeks.reduce(into: [Automaticity: Int]()) { result, week in
                for (answer, count) in week.metrics.automaticity { result[answer, default: 0] += count }
            }
            Text("自然に始められたか　はい\(counts[.yes, default: 0])・少し\(counts[.partly, default: 0])・いいえ\(counts[.no, default: 0])")
            ForEach(Array(weeks), id: \.range.start) { week in
                if let answers = week.reflection?.srbai, answers.scores.allSatisfy({ (1...7).contains($0) }) {
                    Text("\(week.range.start.month)/\(week.range.start.day)の週　4問の平均 \(answers.average.formatted())")
                }
            }
        }
        .font(.subheadline).skeletonInk().accessibilityElement(children: .combine)
        .accessibilityIdentifier("review.rates.\(plan.id)")
    }

    private func ratio(_ label: String, _ value: Int, of denominator: Int, meaning: String) -> Text {
        guard denominator > 0 else { return Text("\(label)　記録なし") }
        let rate = (Double(value) / Double(denominator)).formatted(.percent.precision(.fractionLength(0)))
        return Text("\(label)　\(meaning)\(denominator)回中\(value)回（\(rate)）")
    }

    @ViewBuilder private var replacementDetails: some View {
        let breakdown = weeks.replacementBreakdown()
        if breakdown.recordCount >= 3 {
            VStack(alignment: .leading, spacing: Space.small) {
                Text("和らげたいもの別").font(.subheadline.weight(.medium)).skeletonInk()
                ForEach(breakdown.sortedReliefs, id: \.key) { row in
                    breakdownRow(row.key.isEmpty ? "選ばなかった" : row.key, row.value)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("review.relief.\(plan.id)")

            VStack(alignment: .leading, spacing: Space.small) {
                Text("時間帯別").font(.subheadline.weight(.medium)).skeletonInk()
                ForEach(TimeBand.allCases, id: \.self) { band in
                    if let counts = breakdown.byBand[band], counts.total > 0 {
                        breakdownRow(band.title, counts)
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("review.band.\(plan.id)")
        }
    }

    private func breakdownRow(_ label: String, _ counts: ReplacementCounts) -> some View {
        VStack(alignment: .leading, spacing: Space.tiny) {
            Text(label).font(.caption)
            if typeSize.isAccessibilitySize {
                Text("元の行動 \(counts.oldBehavior)回")
                Text("代わり \(counts.substitute)回")
                Text("控えた \(counts.refrained)回")
            } else {
                Text("元の行動 \(counts.oldBehavior)回・代わり \(counts.substitute)回・控えた \(counts.refrained)回")
            }
        }
        .font(.subheadline).monospacedDigit().skeletonInk()
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}

private extension TimeBand {
    var title: String {
        switch self {
        case .morning: "朝"
        case .midday: "昼"
        case .evening: "夜"
        case .lateNight: "深夜"
        }
    }
}

enum ReviewEditField { case cue, environment, fallback, reminder, time }

private extension Finding {
    var edit: (text: String, field: ReviewEditField)? {
        switch self {
        case .fewOpportunities: ("記録が少ない。まず機会を記録する", .cue)
        case .fewStarts: ("始めた回数が少ない。合図と置き場所を見直す", .environment)
        case .difficultyReturning: ("休んだあとに戻りにくい。崩れた日の次の機会を決める", .fallback)
        case .reminderDependent: ("通知がある日に偏っている。通知を間引いて様子を見る", .reminder)
        case .stableStarts: ("開始は安定している。量を増やすなら、時間を取れる場面を探す", .time)
        case .none: nil
        }
    }
}
