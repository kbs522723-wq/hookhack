import SwiftUI
import WidgetKit
import HookHackCore
import HookHackStore

struct HookEntry: TimelineEntry, Sendable {
    let date: Date
    let plans: [Plan]
    let started: Int
    let showCue: Bool
    var unavailable = false
}

struct HookTimeline: TimelineProvider {
    func placeholder(in context: Context) -> HookEntry {
        let plan = Plan(id: "preview", content: PlanContent(title: "読書", kind: .build,
            cue: Cue(text: "夕食のあと"), firstAction: "本を開く"), createdAt: .now)
        return HookEntry(date: .now, plans: [plan], started: 0, showCue: false)
    }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (HookEntry) -> Void) {
        if context.isPreview { completion(placeholder(in: context)); return }
        Task { completion(await entry()) }
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<HookEntry>) -> Void) {
        Task {
            let value = await entry()
            let midnight = Calendar.current.dateInterval(of: .day, for: value.date)?.end
            let retry = value.date.addingTimeInterval(900)
            completion(Timeline(entries: [value], policy: .after(value.unavailable ? retry : midnight ?? retry)))
        }
    }

    private func entry() async -> HookEntry {
        let now = Date()
        do {
            let db = try HookEnvironment.openStore()
            let daily = try await db.today(at: now)
            let started = daily.opportunities.filter { $0.outcome == .started }
            let ids = Set(started.map(\.planID))
            let plans = daily.visiblePlans(calendar: .current).filter { !ids.contains($0.id) }
            return HookEntry(date: now, plans: Array(plans.prefix(3)), started: started.count,
                             showCue: HookEnvironment.defaults.bool(forKey: HookEnvironment.lockTitleKey))
        } catch {
            return HookEntry(date: now, plans: [], started: 0, showCue: false, unavailable: true)
        }
    }
}

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "hook.today", provider: HookTimeline()) { entry in
            TodayWidgetView(entry: entry)
                .containerBackground(for: .widget) { Ink.canvas }
        }
        .configurationDisplayName("今日の計画")
        .description("きっかけを確認し、始めたことを記録します。")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
    }
}

private struct TodayWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: HookEntry

    var body: some View {
        if family == .accessoryRectangular {
            Group {
                if entry.showCue, let plan = entry.plans.first {
                    Text(plan.content.cue.text).lineLimit(2).privacySensitive()
                } else {
                    Text("機会を記録")
                }
            }
            // 押すと、本体が記録の画面を開く。
            .widgetURL(HookLink.record)
        } else if entry.unavailable {
            Text("計画を読み込めません").font(.subheadline)
        } else if entry.plans.isEmpty {
            Text("今日始めた数 \(entry.started)").font(.headline).foregroundStyle(Ink.ink)
        } else if family == .systemSmall, let plan = entry.plans.first {
            VStack(alignment: .leading, spacing: 6) {
                Text("\(plan.content.cue.text) →").font(.caption).lineLimit(2)
                Text(plan.content.firstAction).font(.headline).lineLimit(2)
                Spacer(minLength: 0)
                Button(intent: RecordStartedIntent(plan: HookPlanEntity(plan))) {
                    Label("始めた", systemImage: "checkmark")
                }
                .buttonStyle(.plain).foregroundStyle(Ink.accent)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(spacing: 6) {
                ForEach(entry.plans, id: \.id) { plan in
                    HStack {
                        Text("\(plan.content.cue.text) → \(plan.content.firstAction)")
                            .font(.subheadline).lineLimit(2)
                        Spacer(minLength: 4)
                        Button(intent: RecordStartedIntent(plan: HookPlanEntity(plan))) {
                            Image(systemName: "checkmark.square").padding(4)
                        }
                        .buttonStyle(.plain).foregroundStyle(Ink.accent)
                        .accessibilityLabel("\(plan.content.title)を始めた")
                    }
                }
            }
        }
    }
}
