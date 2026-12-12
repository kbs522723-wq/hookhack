import SwiftUI
import HookHackCore

struct PlansScreen: View {
    @Environment(AppModel.self) private var model
    @State private var ordering = false
    @State private var choosing = false
    @State private var error: String?
    let cards: Namespace.ID
    let detail: (String) -> Void
    let sheet: (AppSheet) -> Void

    var body: some View {
        let plans = model.data?.plans ?? []
        ScreenState(key: "plans", empty: plans.isEmpty) {
            groups(plans)
        } placeholder: { groups(Fixture.plans) } emptyView: {
            PageColumn {
                EmptyMessage(title: "計画がありません", symbol: "list.bullet.rectangle")
                KindEntries(prefix: "plans.create") { sheet(.editor($0, nil)) }
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                if !plans.isEmpty {
                    Button(ordering ? "完了" : "並べ替え") { ordering.toggle() }
                        .accessibilityIdentifier("plans.reorder")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("計画を作成", systemImage: "plus") { choosing = true }
                    .accessibilityIdentifier("plans.add")
            }
        }
        .confirmationDialog("計画を作成", isPresented: $choosing) {
            ForEach(PlanKind.ordered, id: \.self) { kind in
                Button(kind.entry) { sheet(.editor(kind, nil)) }.accessibilityIdentifier("plans.new.\(kind.rawValue)")
            }
        }
        .operationAlert($error)
    }

    private func groups(_ plans: [Plan]) -> some View {
        PageColumn {
            ForEach(PlanKind.ordered, id: \.self) { kind in
                let group = plans.filter { $0.kind == kind }
                if !group.isEmpty {
                    Text(kind.label).font(.title3.weight(.semibold)).skeletonInk()
                    ForEach(Array(group.enumerated()), id: \.element.id) { index, plan in
                        VStack(spacing: Space.small) {
                            Button { detail(plan.id) } label: {
                                PaperCard { PlanHeading(plan: plan) }
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("plans.detail.\(plan.id)")
                            .accessibilityValue(plan.status == .paused ? "休止中" : "")
                            .contextMenu {
                                Button(plan.status == .paused ? "再開" : "休止") { toggle(plan) }
                                    .accessibilityIdentifier("plans.status.\(plan.id)")
                            }
                            .matchedTransitionSource(id: plan.id, in: cards)
                            if ordering {
                                AdaptiveActions {
                                    Button("上へ") { move(group, index, -1) }.disabled(index == 0)
                                        .accessibilityIdentifier("plans.up.\(plan.id)")
                                    Button("下へ") { move(group, index, 1) }.disabled(index + 1 == group.count)
                                        .accessibilityIdentifier("plans.down.\(plan.id)")
                                }
                                .buttonStyle(HookButton())
                            }
                        }
                        .enterRow("plans.\(plan.id)", index: plans.firstIndex { $0.id == plan.id } ?? index)
                    }
                }
            }
        }
    }

    private func move(_ group: [Plan], _ index: Int, _ delta: Int) {
        var ids = group.map(\.id)
        ids.swapAt(index, index + delta)
        Task {
            do {
                _ = try await model.write("order") { db, date in try await db.reorderPlans(ids, at: date) }
            } catch { self.error = error.localizedDescription }
        }
    }

    private func toggle(_ plan: Plan) {
        Task {
            do {
                _ = try await model.write("status.\(plan.id)") { db, date in
                    try await db.setPlanStatus(id: plan.id, status: plan.status == .active ? .paused : .active, at: date)
                }
            } catch { self.error = error.localizedDescription }
        }
    }
}
