import SwiftUI
import HookHackCore

struct RecordScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var selected: String
    let record: Opportunity?
    let canChoose: Bool

    init(planID: String, record: Opportunity?, canChoose: Bool) {
        _selected = State(initialValue: planID)
        self.record = record
        self.canChoose = canChoose
    }

    var body: some View {
        let data = model.data
        let plan = data?.plan(selected)
        let options = data?.plans.filter { $0.status == .active } ?? []
        let missing = plan == nil || (record.map { row in
            data?.records.contains { $0.id == row.id } != true && data?.candidates.contains { $0.id == row.id } != true
        } ?? false)
        ScreenState(key: "record-sheet", empty: missing) {
            if let plan {
                let existing = record ?? (plan.content.cue.kind.hasSchedule ? data?.scheduled(for: plan) : nil)
                let version = existing.flatMap { data?.recordVersions[$0.id] } ?? plan.content
                form(plan: plan, version: version, existing: existing, options: options, selection: $selected)
            }
        } placeholder: {
            form(plan: Fixture.reading, version: Fixture.reading.content, existing: nil, options: Fixture.plans,
                 selection: .constant(Fixture.plans.first?.id ?? selected))
        } emptyView: {
            PageColumn { EmptyMessage(title: "記録する計画が見つかりません", symbol: "square.and.pencil") }
        }
        .navigationTitle("記録")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("閉じる") { dismiss() }.accessibilityIdentifier("record.close")
            }
        }
    }

    private func form(plan: Plan, version: PlanContent, existing: Opportunity?, options: [Plan],
                      selection: Binding<String>) -> some View {
        PageColumn(scrollID: "record.scroll") {
            if canChoose {
                Picker("計画", selection: selection) {
                    ForEach(options, id: \.id) { option in Text(option.content.title).tag(option.id) }
                }
                .frame(minHeight: Space.hit)
                .accessibilityIdentifier("record.plan")
            }
            RecordForm(plan: plan, version: version, existing: existing)
                .id(plan.id)
        }
    }
}

private struct RecordForm: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let plan: Plan
    @State private var version: PlanContent
    @State private var revision: Int
    @State private var original: Opportunity?
    @State private var result: Outcome
    @State private var amount: String
    @State private var mini: Bool
    @State private var fallback: Bool
    @State private var prompted: Bool
    @State private var automatic: Automaticity?
    @State private var oldBehavior: TriState
    @State private var substitute: TriState
    @State private var note: String
    @State private var saving = false
    @State private var error: String?

    init(plan: Plan, version: PlanContent, existing: Opportunity?) {
        self.plan = plan
        _version = State(initialValue: version)
        _revision = State(initialValue: existing?.revision ?? plan.revision)
        _original = State(initialValue: existing)
        _result = State(initialValue: existing?.outcome ?? .unknown)
        _amount = State(initialValue: existing?.amount.map { String($0) } ?? "")
        _mini = State(initialValue: existing?.usedMini ?? false)
        _fallback = State(initialValue: existing?.usedFallback ?? false)
        _prompted = State(initialValue: existing?.prompted ?? false)
        _automatic = State(initialValue: existing?.automatic)
        _oldBehavior = State(initialValue: existing?.oldBehavior ?? .unknown)
        _substitute = State(initialValue: existing?.substitute ?? .unknown)
        _note = State(initialValue: existing?.note ?? "")
    }

    var body: some View {
        PaperCard {
            Text(version.title).font(.title3.weight(.semibold)).skeletonInk()
            Text(version.firstAction).skeletonInk()
            Text("結果").font(.headline).skeletonInk()
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Space.small) { choices }.fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: Space.small) { choices }
            }
        }
        PaperCard {
            HookField(title: (original?.unit ?? version.unit).map { "量（\($0)）" } ?? "量",
                      text: $amount, keyboard: .decimalPad, id: "record.amount")
            Toggle("短縮版で始めた", isOn: $mini)
                .frame(minHeight: Space.hit).accessibilityIdentifier("record.mini")
            Toggle("崩れた日の機会", isOn: $fallback)
                .frame(minHeight: Space.hit).accessibilityIdentifier("record.fallback")
            Toggle("促されて始めた", isOn: $prompted)
                .frame(minHeight: Space.hit).accessibilityIdentifier("record.prompted")
            Text("自然に始められたか").font(.headline).skeletonInk()
                .accessibilityIdentifier("record.automatic")
            AdaptiveActions {
                automaticChoice("はい", .yes)
                automaticChoice("少し", .partly)
                automaticChoice("いいえ", .no)
            }
            if version.kind == .replace {
                triState(version.oldBehavior.map { "元の行動（\($0)）" } ?? "元の行動", selection: $oldBehavior)
                    .accessibilityIdentifier("record.oldBehavior")
                triState("代わりの行動", selection: $substitute).accessibilityIdentifier("record.substitute")
            }
            HookField(title: "メモ", text: $note, id: "record.note")
        }
        Button("保存") { save() }
            .buttonStyle(HookButton(primary: true))
            .disabled(result == .unknown || saving).accessibilityIdentifier("record.save")
            .operationAlert($error)
    }

    private var choices: some View {
        ForEach([Outcome.started, .skipped, .none], id: \.self) { outcome in
            Choice(title: outcome.label, selected: result == outcome) { result = outcome }
                .accessibilityIdentifier("record.result.\(outcome.rawValue)")
        }
    }

    private func automaticChoice(_ title: String, _ answer: Automaticity) -> some View {
        Choice(title: title, selected: automatic == answer) {
            automatic = automatic == answer ? nil : answer
        }
        .accessibilityIdentifier("record.automatic.\(answer.rawValue)")
    }

    private func triState(_ title: String, selection: Binding<TriState>) -> some View {
        Picker(title, selection: selection) {
            Text("未回答").tag(TriState.unknown)
            Text("した").tag(TriState.yes)
            Text("しなかった").tag(TriState.no)
        }
        .frame(minHeight: Space.hit)
    }

    private func save() {
        guard result != .unknown, !saving else { return }
        let normalized = amount.trimmed.replacingOccurrences(of: Locale.current.decimalSeparator ?? ".", with: ".")
        let quantity = Double(normalized)
        if !normalized.isEmpty && !(quantity.map { $0.isFinite && $0 >= 0 } ?? false) {
            error = "量には0以上の数を入力してください。"
            return
        }
        saving = true
        Task {
            defer { saving = false }
            do {
                let done = try await model.write("record.\(plan.id)") { db, now in
                    guard let day = LocalDay(now, calendar: model.settings.calendar) else {
                        throw CocoaError(.coderInvalidValue)
                    }
                    var row = original ?? Opportunity(
                        id: UUID().uuidString, planID: plan.id, revision: revision, localDay: day,
                        origin: version.cue.kind.hasSchedule ? .scheduled : (fallback ? .fallback : .manual),
                        occurredAt: now, unit: version.unit
                    )
                    row.outcome = result
                    row.startedAt = result == .started ? (row.startedAt ?? now) : nil
                    row.amount = quantity
                    row.usedMini = mini
                    row.usedFallback = fallback
                    row.prompted = prompted
                    row.automatic = automatic
                    row.oldBehavior = oldBehavior
                    row.substitute = substitute
                    row.note = note.nonempty
                    try await db.saveOpportunity(row, replacing: original, at: now, operationID: UUID().uuidString)
                }
                if done { dismiss() }
            } catch { self.error = error.localizedDescription }
        }
    }
}
