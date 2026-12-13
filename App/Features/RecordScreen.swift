import SwiftUI
import HookHackCore
import HookHackStore

struct RecordScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var selected: String
    let record: Opportunity?
    let canChoose: Bool
    let fromHistory: Bool
    let completedRunID: String?

    init(planID: String, record: Opportunity?, canChoose: Bool, fromHistory: Bool = false, completedRunID: String? = nil) {
        _selected = State(initialValue: planID)
        self.record = record
        self.canChoose = canChoose
        self.fromHistory = fromHistory
        self.completedRunID = completedRunID
    }

    var body: some View {
        let data = model.data
        let plan = data?.plan(selected)
        let options = data?.plans.filter { $0.status == .active } ?? []
        let missing = plan == nil || (record.map { row in
            data?.records.contains { $0.id == row.id } != true && data?.candidates.contains { $0.id == row.id } != true
        } ?? false)
        Group {
            if fromHistory, let record {
                StorePage(key: "record-sheet", scope: record.id, load: { try await $0.historicalRecord(record.id) },
                          isEmpty: { $0 == nil || plan == nil }) { entry in
                    if let entry, let plan {
                        form(plan: plan, version: entry.version, existing: entry.row, options: [], selection: $selected)
                    }
                } placeholder: { placeholder } emptyView: {
                    PageColumn { EmptyMessage(title: "記録が見つかりません") }
                }
            } else {
                ScreenState(key: "record-sheet", empty: missing) {
                    if let plan {
                        let existing = record ?? (plan.content.cue.kind.hasSchedule ? data?.scheduled(for: plan) : nil)
                        let version = existing.flatMap { data?.recordVersions[$0.id] } ?? plan.content
                        form(plan: plan, version: version, existing: existing, options: options, selection: $selected)
                    }
                } placeholder: { placeholder } emptyView: {
                    PageColumn { EmptyMessage(title: "記録する計画が見つかりません", symbol: "square.and.pencil") }
                }
            }
        }
        .navigationTitle("記録")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("閉じる") { dismiss() }.accessibilityIdentifier("record.close")
            }
        }
    }

    private var placeholder: some View {
        form(plan: Fixture.reading, version: Fixture.reading.content, existing: nil, options: Fixture.plans,
             selection: .constant(Fixture.plans.first?.id ?? selected))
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
            RecordForm(plan: plan, version: version, existing: existing, fromHistory: fromHistory, completedRunID: completedRunID)
                .id(plan.id)
        }
    }
}

private struct RecordForm: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let plan: Plan
    let fromHistory: Bool
    let completedRunID: String?
    @State private var handoff = ""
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

    init(plan: Plan, version: PlanContent, existing: Opportunity?, fromHistory: Bool, completedRunID: String?) {
        self.plan = plan
        self.fromHistory = fromHistory
        self.completedRunID = completedRunID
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
            if completedRunID != nil {
                HookField(title: "次の最初の一手", text: $handoff, id: "record.handoff")
            }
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
                triState(version.oldBehavior.map { "元の行動（\($0)）" } ?? "元の行動", selection: $oldBehavior,
                         id: "record.oldBehavior")
                triState("代わりの行動", selection: $substitute, id: "record.substitute")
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

    // 見出しと2つの選択肢で見せる。選び直すと未回答へ戻る。読み上げには今の答えを値として渡す。
    private func triState(_ title: String, selection: Binding<TriState>, id: String) -> some View {
        let answer = selection.wrappedValue
        return VStack(alignment: .leading, spacing: Space.small) {
            Text(title).font(.headline).skeletonInk()
            AdaptiveActions {
                Choice(title: "した", selected: answer == .yes) {
                    selection.wrappedValue = answer == .yes ? .unknown : .yes
                }
                .accessibilityIdentifier("\(id).yes")
                Choice(title: "しなかった", selected: answer == .no) {
                    selection.wrappedValue = answer == .no ? .unknown : .no
                }
                .accessibilityIdentifier("\(id).no")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(id)
        .accessibilityValue(answer == .yes ? "した" : answer == .no ? "しなかった" : "未回答")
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
                    row.startedAt = result == .started ? (row.startedAt ?? (fromHistory ? row.occurredAt : now)) : nil
                    row.amount = quantity
                    if quantity != nil, row.unit == nil { row.unit = version.unit }
                    row.usedMini = mini
                    row.usedFallback = fallback
                    row.prompted = prompted
                    row.automatic = automatic
                    row.oldBehavior = oldBehavior
                    row.substitute = substitute
                    row.note = note.nonempty
                    if let completedRunID, let original, let next = handoff.nonempty {
                        row.updatedAt = now
                        try await db.saveCompletionRecord(row, replacing: original, handoff: next,
                                                          runID: completedRunID)
                    } else if result == .started, !fromHistory, completedRunID == nil, row.localDay == day {
                        try await db.confirmStart(planID: plan.id, at: now, prompted: prompted,
                                                  usedMini: mini, usedFallback: fallback, replacing: original,
                                                  operationID: UUID().uuidString,
                                                  details: .entry(amount: quantity, unit: row.unit, automatic: automatic,
                                                                  oldBehavior: oldBehavior, substitute: substitute, note: row.note))
                    } else {
                        try await db.saveOpportunity(row, replacing: original, at: now, operationID: UUID().uuidString)
                    }
                }
                if done { dismiss() }
            } catch { self.error = error.localizedDescription }
        }
    }
}
