import SwiftUI
import HookHackCore

struct EditorOptions: View {
    @Binding var draft: PlanContent
    private let weekdayNames = ["月", "火", "水", "木", "金", "土", "日"]

    var body: some View {
        VStack(alignment: .leading, spacing: Space.pad) {
            HookField(title: "計画の名前", text: $draft.title, id: "editor.title")
            Picker("きっかけの種類", selection: $draft.cue.kind) {
                Text("日課のあと").tag(CueKind.routine)
                Text("時刻").tag(CueKind.time)
                Text("出来事").tag(CueKind.event)
                Text("気づいたとき").tag(CueKind.urge)
            }
            .frame(minHeight: Space.hit)
            .accessibilityIdentifier("editor.cueKind")
            .onChange(of: draft.cue.kind) { _, kind in
                if kind == .time, draft.cue.time == nil { draft.cue.time = "09:00" }
            }
            if draft.cue.kind == .time {
                HookField(title: "時刻", text: $draft.cue.time.fieldText, prompt: "22:00", id: "editor.time")
            }
            if draft.cue.kind.hasSchedule {
                Text(draft.cue.weekdays.isEmpty ? "曜日（毎日）" : "曜日").font(.headline)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: Space.hit))], alignment: .leading) {
                    ForEach(Array(weekdayNames.enumerated()), id: \.offset) { index, name in
                        Choice(title: name, selected: draft.cue.weekdays.contains(index + 1)) {
                            if draft.cue.weekdays.contains(index + 1) { draft.cue.weekdays.removeAll { $0 == index + 1 } }
                            else { draft.cue.weekdays.append(index + 1); draft.cue.weekdays.sort() }
                        }
                        .accessibilityIdentifier("editor.weekday.\(index + 1)")
                    }
                }
                // 通知を予約できるのは、きっかけが時刻の計画だけ。
                if draft.cue.kind == .time { reminder }
            }
            miniActionField
            HookField(title: "崩れた日の機会", text: $draft.fallbackCue.fieldText, id: "editor.fallback")
            environmentField
            HookField(title: "実行中の楽しみ", text: $draft.enjoyment.fieldText, id: "editor.enjoyment")
            if draft.kind != .ritual {
                HookField(title: "量の単位", text: $draft.unit.fieldText, prompt: "ページ", id: "editor.unit")
            }
            if draft.kind == .replace {
                HookField(title: "元の行動", text: $draft.oldBehavior.fieldText, id: "editor.oldBehavior")
                HookField(title: "その行動で和らぐもの", text: $draft.relief.fieldText, id: "editor.relief")
                Text("使う方法").font(.headline)
                ForEach([ReplaceStrategy.substitute, .friction, .notice], id: \.self) { strategy in
                    Choice(title: strategy.label, selected: draft.strategies.contains(strategy)) {
                        if draft.strategies.contains(strategy) { draft.strategies.removeAll { $0 == strategy } }
                        else { draft.strategies.append(strategy) }
                    }
                    .accessibilityIdentifier("editor.strategy.\(strategy.rawValue)")
                }
            }
            if draft.kind == .ritual { RitualStepsEditor(steps: $draft.steps) }
        }
    }

    var miniActionField: some View {
        HookField(title: "短縮版の一動作", text: $draft.miniAction.fieldText, id: "editor.mini")
    }

    @ViewBuilder func reviewFields(_ field: ReviewEditField) -> some View {
        switch field {
        case .cue, .environment, .time:
            HookField(title: "きっかけ", text: $draft.cue.text, id: "editor.cue")
            if field == .environment { environmentField }
            if field == .time, draft.cue.kind == .time {
                HookField(title: "時刻", text: $draft.cue.time.fieldText, id: "editor.time")
            }
        case .fallback:
            HookField(title: "崩れた日の機会", text: $draft.fallbackCue.fieldText, id: "editor.fallback")
        case .reminder: reminder
        }
    }

    private var reminder: some View {
        VStack(alignment: .leading, spacing: Space.small) {
            Text("通知").font(.headline)
            AdaptiveActions {
                reminderChoice("オフ", .off)
                reminderChoice("毎回", .every)
                reminderChoice("間引く", .thinned)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("editor.reminder")
    }

    private func reminderChoice(_ title: String, _ mode: ReminderMode) -> some View {
        Choice(title: title, selected: draft.reminder == mode) { draft.reminder = mode }
            .accessibilityIdentifier("editor.reminder.\(mode.rawValue)")
    }

    private var environmentField: some View {
        VStack(alignment: .leading, spacing: Space.small) {
            Text("環境の準備").font(.headline)
            TextField("1行に1つ", text: Binding(get: { draft.environment.joined(separator: "\n") },
                                           set: { draft.environment = $0.components(separatedBy: "\n") }),
                      axis: .vertical)
                .lineLimit(2...6).padding(Space.gap)
                .background(Ink.mutedSurface, in: .rect(cornerRadius: Radius.button))
                .accessibilityIdentifier("editor.environment")
        }
    }
}

extension Binding where Value == String? {
    var fieldText: Binding<String> {
        Binding<String>(get: { wrappedValue ?? "" }, set: { wrappedValue = $0.isEmpty ? nil : $0 })
    }
}

private extension ReplaceStrategy {
    var label: String {
        switch self {
        case .substitute: "代わりの行動"
        case .friction: "手に取りにくくする"
        case .notice: "気づいて控える"
        }
    }
}

private struct RitualStepsEditor: View {
    @Binding var steps: [RitualStep]
    var body: some View {
        Text("儀式の手順").font(.headline)
        ForEach($steps, id: \.id) { $step in
            PaperCard {
                HookField(title: "手順", text: $step.title, id: "editor.step.\(step.id)")
                Stepper(step.seconds.map { "\($0)秒" } ?? "時間を指定", onIncrement: {
                    step.seconds = (step.seconds ?? 0) + 5
                }, onDecrement: {
                    let next = (step.seconds ?? 0) - 5
                    step.seconds = next > 0 ? next : nil
                })
                .frame(minHeight: Space.hit)
                Toggle("短縮版に残す", isOn: $step.essential).frame(minHeight: Space.hit)
                AdaptiveActions {
                    Button("上へ") { move(step.id, -1) }.disabled(steps.first?.id == step.id)
                    Button("下へ") { move(step.id, 1) }.disabled(steps.last?.id == step.id)
                    Button("削除") { steps.removeAll { $0.id == step.id } }
                }
                .buttonStyle(HookButton())
            }
        }
        Button("手順を追加") { steps.append(RitualStep(id: UUID().uuidString, title: "")) }
            .buttonStyle(HookButton()).accessibilityIdentifier("editor.addStep")
    }

    private func move(_ id: String, _ delta: Int) {
        guard let index = steps.firstIndex(where: { $0.id == id }), steps.indices.contains(index + delta) else { return }
        steps.swapAt(index, index + delta)
    }
}
