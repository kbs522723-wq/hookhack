import SwiftUI
import UIKit
import HookHackCore
import HookHackStore

private enum PauseChoice: String {
    case substitute, refrain, original
}

private struct PauseStart: Identifiable {
    let id = UUID()
    let original: Opportunity?
    let usedMini: Bool
}

struct PauseScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.hookReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var textSize
    let planID: String
    @State private var relief: String?
    @State private var saving = false
    @State private var error: String?
    @State private var recorded: PauseChoice?
    @State private var breathFinished = false
    @State private var startSheet: PauseStart?
    @State private var savedStart = false

    var body: some View {
        let plan = model.data?.plan(planID)
        ScreenState(key: "pause", empty: plan?.kind == .ritual || plan?.status != .active) {
            if let plan { page(plan) }
        } placeholder: {
            if let plan = Fixture.plans.first(where: { $0.kind == .replace }) { page(plan) }
        } emptyView: {
            PageColumn {
                EmptyMessage(title: plan?.kind == .build ? "計画は休止中です" : "置き換えの計画がありません")
                    .accessibilityIdentifier("pause.empty")
            }
        }
        .navigationTitle("1拍おく").navigationBarTitleDisplayMode(.inline)
        .toolbar { SheetClose(id: "pause.close") }
        .operationAlert($error)
        .sheet(item: $startSheet, onDismiss: {
            if savedStart { dismiss() }
        }) { request in
            NavigationStack {
                RecordScreen(planID: planID, record: request.original, canChoose: false,
                             start: .init(usedMini: request.usedMini, onSaved: { savedStart = true }))
            }
        }
    }

    private func page(_ plan: Plan) -> some View {
        GeometryReader { area in
            ScrollView {
                VStack(spacing: Space.pad) {
                    Spacer(minLength: 0)
                    if plan.kind == .replace {
                        replacement(plan)
                    } else if breathFinished {
                        buildChoices(plan)
                    } else {
                        PauseBreath(skipID: "pause.breath.skip") { breathFinished = true }
                        Spacer(minLength: 0)
                    }
                }
                // 幅も広げる。広げないと、幅の狭い呼吸の枠だけの間、中身が画面の左に寄る。
                .frame(maxWidth: .infinity, minHeight: max(0, area.size.height - 2 * Space.page))
                .padding(Space.page)
            }
            .accessibilityIdentifier("pause.scroll")
        }
    }

    @ViewBuilder private func buildChoices(_ plan: Plan) -> some View {
        let mini = plan.content.miniAction?.nonempty
        PaperCard {
            Text("最初の一動作").font(.subheadline).foregroundStyle(Ink.sub(contrast)).skeletonInk()
            Text(plan.content.firstAction).font(.title2.weight(.semibold)).skeletonInk()
                .accessibilityIdentifier("pause.action")
            if let mini {
                Text(verbatim: "短縮版：\(mini)").font(.subheadline).foregroundStyle(Ink.sub(contrast)).skeletonInk()
            }
        }
        Spacer(minLength: 0)
        VStack(spacing: Space.small) {
            Button("始める") { record(.started, plan: plan) }
                .buttonStyle(ActionGlass(primary: true)).accessibilityIdentifier("pause.start")
            if mini != nil {
                Button("短縮版で始める") { record(.started, plan: plan, usedMini: true) }
                    .buttonStyle(ActionGlass()).accessibilityIdentifier("pause.mini")
            }
            Button("見送る") { record(.skipped, plan: plan) }
                .buttonStyle(ActionGlass()).accessibilityIdentifier("pause.skip")
        }
        .disabled(saving)
    }

    private func record(_ result: Outcome, plan: Plan, usedMini: Bool = false) {
        guard !saving, startSheet == nil, let data = model.data else { return }
        // 未確認の一覧には前日以前の候補もある。当日の新しいものから選ぶ。
        let candidate = data.candidates.first { $0.planID == plan.id && $0.localDay == data.day }
        let original = candidate ?? (plan.content.cue.kind.hasSchedule ? data.scheduled(for: plan) : nil)
        let version = original.flatMap { data.recordVersions[$0.id] } ?? plan.content
        if result == .started, (original?.unit ?? version.unit)?.nonempty != nil ||
            original?.amount != nil || original?.note?.nonempty != nil {
            startSheet = PauseStart(original: original, usedMini: usedMini)
            return
        }
        saving = true
        Task {
            defer { saving = false }
            do {
                let done: Bool
                if result == .started {
                    done = try await RecordWrite.start(in: model, plan: plan, usedMini: usedMini, replacing: original)
                } else {
                    let write = try RecordWrite(candidate: original, result: .skipped)
                    done = try await write.save(in: model, plan: plan, version: version,
                                                revision: original?.revision ?? plan.revision, original: original)
                }
                if done { dismiss() }
            } catch { self.error = error.localizedDescription }
        }
    }

    @ViewBuilder private func replacement(_ plan: Plan) -> some View {
        PauseBreath()
        PaperCard {
            Text("代わりの一動作").font(.subheadline).foregroundStyle(Ink.sub(contrast)).skeletonInk()
            Text(plan.content.firstAction).font(.title2.weight(.semibold)).skeletonInk()
                .accessibilityIdentifier("pause.action")
            if let enjoyment = plan.content.enjoyment?.nonempty {
                LabeledContent("実行中の楽しみ", value: enjoyment)
                    .font(.subheadline).skeletonInk().accessibilityIdentifier("pause.enjoyment")
            }
        }
        reliefOptions(for: plan)
        Spacer(minLength: 0)
        VStack(spacing: Space.small) {
            Button { save(.substitute, plan: plan) } label: {
                HStack {
                    StartMark(started: recorded == .substitute)
                    Text("代わりを始める")
                }
            }
            .buttonStyle(ActionGlass(primary: true)).accessibilityIdentifier("pause.substitute")
            AdaptiveActions {
                alternative("今回は控える", choice: .refrain, plan: plan)
                alternative("元の行動を取る", choice: .original, plan: plan)
            }
            .buttonStyle(ActionGlass())
        }
        .disabled(saving)
    }

    private func reliefOptions(for plan: Plan) -> some View {
        var options = PlanContent.reliefOptions
        if let custom = plan.content.relief, !custom.isEmpty, !options.contains(custom) {
            options.insert(custom, at: 0)
        }
        let column = GridItem(textSize.isAccessibilitySize ? .flexible() : .adaptive(minimum: 112),
                              spacing: Space.small, alignment: .leading)
        return VStack(alignment: .leading, spacing: Space.small) {
            Text("いま和らげたいもの（任意）").font(.headline).skeletonInk()
            LazyVGrid(columns: [column], alignment: .leading, spacing: Space.small) {
                ForEach(options, id: \.self) { tag in
                    Choice(title: tag, selected: relief == tag) { relief = relief == tag ? nil : tag }
                        .accessibilityIdentifier("pause.relief.\(tag)")
                }
            }
        }
    }

    private func alternative(_ title: String, choice: PauseChoice, plan: Plan) -> some View {
        Button { save(choice, plan: plan) } label: {
            HStack {
                if recorded == choice { Image(systemName: "checkmark") }
                Text(title)
            }
        }
        .accessibilityIdentifier("pause.\(choice.rawValue)")
    }

    private func save(_ choice: PauseChoice, plan: Plan) {
        guard !saving else { return }
        saving = true
        Task {
            defer { saving = false }
            do {
                let done = try await model.write("pause.\(plan.id)") { db, now in
                    if choice != .original {
                        try await db.confirmStart(planID: plan.id, at: now, operationID: UUID().uuidString,
                                                  details: .replacement(usedSubstitute: choice == .substitute, relief: relief))
                        return
                    }
                    guard let day = LocalDay(now, calendar: model.settings.calendar) else { throw CocoaError(.coderInvalidValue) }
                    let rows = try await db.opportunities(in: day...day, planID: plan.id)
                    let pending = rows.last { $0.origin == .signal && $0.outcome == .unknown }
                    let scheduled = plan.content.cue.kind.hasSchedule
                    let previous = scheduled ? (rows.last { $0.outcome != .unknown } ?? pending ?? rows.last) : pending
                    var row = previous ?? Opportunity(id: UUID().uuidString, planID: plan.id, revision: plan.revision,
                                                      localDay: day, origin: scheduled ? .scheduled : .manual,
                                                      occurredAt: now, unit: plan.content.unit)
                    row.oldBehavior = .yes
                    row.outcome = .skipped
                    row.startedAt = nil
                    if previous?.id == pending?.id, pending != nil { row.prompted = true }
                    if let relief { row.reliefTag = relief }
                    try await db.saveOpportunity(row, replacing: previous, at: now, operationID: UUID().uuidString)
                }
                if done {
                    recorded = choice
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    if !reduced { try? await Task.sleep(for: .milliseconds(220)) }
                    dismiss()
                }
            } catch { self.error = error.localizedDescription }
        }
    }
}
