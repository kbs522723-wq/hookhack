import SwiftUI
import UIKit
import HookHackCore
import HookHackStore

private enum PauseChoice: String {
    case substitute, refrain, original

    func apply(to row: inout Opportunity, at now: Date) {
        switch self {
        case .substitute:
            row.substitute = .yes
            row.outcome = .started
        case .refrain:
            row.oldBehavior = .no
            row.outcome = .started
        case .original:
            row.oldBehavior = .yes
            row.outcome = .skipped
        }
        row.startedAt = row.outcome == .started ? (row.startedAt ?? now) : nil
    }
}

struct PauseScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.hookReduceMotion) private var reduced
    let planID: String
    @State private var relief: String?
    @State private var saving = false
    @State private var error: String?
    @State private var recorded: PauseChoice?

    var body: some View {
        let plan = model.data?.plan(planID)
        ScreenState(key: "pause", empty: plan?.kind != .replace || plan?.status != .active) {
            if let plan { page(plan) }
        } placeholder: {
            if let plan = Fixture.plans.first(where: { $0.kind == .replace }) { page(plan) }
        } emptyView: {
            PageColumn { EmptyMessage(title: "置き換えの計画がありません").accessibilityIdentifier("pause.empty") }
        }
        .navigationTitle("1拍おく").navigationBarTitleDisplayMode(.inline)
        .toolbar { SheetClose(id: "pause.close") }
        .operationAlert($error)
    }

    private func page(_ plan: Plan) -> some View {
        GeometryReader { area in
            ScrollView {
                VStack(spacing: Space.pad) {
                    Spacer(minLength: 0)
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
                    Menu {
                        ForEach(["退屈", "不安", "行き詰まり", "疲れ", "なんとなく"], id: \.self) { tag in
                            Button { relief = relief == tag ? nil : tag } label: {
                                if relief == tag { Label(tag, systemImage: "checkmark") } else { Text(tag) }
                            }
                            .accessibilityIdentifier("pause.relief.\(tag)")
                        }
                        if relief != nil { Button("選択を外す") { relief = nil } }
                    } label: {
                        HStack {
                            Text("いま和らげたいもの")
                            Spacer()
                            Text(relief ?? "任意")
                            Image(systemName: "chevron.up.chevron.down")
                        }
                        .font(.subheadline).skeletonInk()
                        .frame(minHeight: Space.hit).contentShape(Rectangle())
                    }
                    .foregroundStyle(Ink.ink).accessibilityIdentifier("pause.relief")
                    .accessibilityValue(relief ?? "未選択")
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
                .frame(minHeight: max(0, area.size.height - 2 * Space.page))
                .padding(Space.page)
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
                    guard let day = LocalDay(now, calendar: model.settings.calendar) else { throw CocoaError(.coderInvalidValue) }
                    let rows = try await db.opportunities(in: day...day, planID: plan.id)
                    let pending = rows.last { $0.origin == .signal && $0.outcome == .unknown }
                    let scheduled = plan.content.cue.kind.hasSchedule
                    let previous = pending ?? (scheduled ? rows.first { $0.origin == .scheduled } : nil)
                    var row = previous ?? Opportunity(id: UUID().uuidString, planID: plan.id, revision: plan.revision,
                                                      localDay: day, origin: scheduled ? .scheduled : .manual,
                                                      occurredAt: now, unit: plan.content.unit)
                    choice.apply(to: &row, at: now)
                    if pending != nil { row.prompted = true }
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
