import SwiftUI
import Combine
import HookHackCore
import UIKit

extension EnvironmentValues {
    @Entry var hookReduceMotion = false
}

enum HomeTab: Hashable { case today, plans, review }

enum PlanDestination: Hashable {
    case detail(String), history(String), hooks(String), recipe(String, RecipeSelection)
}

enum AppSheet: Identifiable {
    case editor(PlanKind, Plan?)
    case record(String, Opportunity?, Bool)
    case historyRecord(Opportunity)
    case settings
    case scratchNotes(String?)

    var id: String {
        switch self {
        case let .editor(kind, plan): "editor.\(plan?.id ?? kind.rawValue)"
        case let .record(id, record, _): "record.\(record?.id ?? id)"
        case let .historyRecord(row): "history.record.\(row.id)"
        case .settings: "settings"
        case let .scratchNotes(runID): "scratch.\(runID ?? "today")"
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var systemMotion
    @Environment(\.scenePhase) private var scene
    @State private var tab: HomeTab = .today
    @State private var cache = StorePageCache()
    @State private var action: ActionDestination?
    @State private var checkedRestoration = false
    @State private var routeSession = UUID()
    @State private var todayPlanID: String?

    var body: some View {
        TabView(selection: $tab) {
            Tab("今日", systemImage: "sun.max", value: HomeTab.today) {
                PlanStack(tab: .today, selection: $tab, focusedPlanID: todayPlanID) { action = $0 }
            }
                .accessibilityIdentifier("tab.today")
            Tab("計画", systemImage: "list.bullet.rectangle", value: HomeTab.plans) {
                PlanStack(tab: .plans, selection: $tab) { action = $0 }
            }
                .accessibilityIdentifier("tab.plans")
            Tab("ふりかえり", systemImage: "calendar", value: HomeTab.review) {
                NavigationStack { ReviewScreen() }
            }
            .accessibilityIdentifier("tab.review")
        }
        .id(routeSession)
        .modifier(RitualAccessory(run: model.data?.ongoingRuns.first) { action = $0 })
        .fullScreenCover(item: $action, onDismiss: { model.settings.presentedRitualID = nil }) { destination in
            NavigationStack {
                switch destination {
                case let .ritual(planID, runID): RitualScreen(planID: planID, requestedRunID: runID)
                case let .pause(id): PauseScreen(planID: id)
                }
            }
        }
        .environment(\.hookReduceMotion, systemMotion || model.settings.reduceMotion)
        .environment(cache)
        .foregroundStyle(Ink.ink)
        .tint(Ink.accent)
        .preferredColorScheme(.light)
        .task(id: model.retry) { await model.observe() }
        .task(id: model.data != nil) {
            guard let data = model.data, !checkedRestoration else { return }
            if takePendingRoute() { return }
            checkedRestoration = true
            if action == nil, !model.settings.hold,
               let run = data.ongoingRuns.first(where: { $0.id == model.settings.presentedRitualID }) {
                action = .ritual(run.planID, run.id)
            }
        }
        .onChange(of: scene) { _, phase in
            if phase == .active { Task { await model.reload() } }
        }
        .onChange(of: model.generation) {
            _ = takePendingRoute()
        }
        .onReceive(NotificationCenter.default.publisher(for: PendingRoute.changed).receive(on: RunLoop.main)) { _ in
            if scene == .active { Task { await model.reload() } }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            Task { await model.reload() }
        }
        .onAppear {
            if model.settings.capture == "ritual" { action = .ritual("skeleton", nil) }
            if model.settings.capture == "pause" { action = .pause("skeleton") }
            if let target = model.settings.capture,
               ["review", "review-empty", "review-row-open", "reflection-sheet"].contains(target) { tab = .review }
            if model.settings.capture == "plans" { tab = .plans }
        }
    }

    @discardableResult
    private func takePendingRoute() -> Bool {
        guard scene == .active, let data = model.data,
              let route = PendingRoute.take(from: HookPreferences.defaults(model.settings)),
              let plan = data.plan(route.planID) else { return false }
        checkedRestoration = true
        tab = .today
        todayPlanID = route.kind == .today ? plan.id : nil
        routeSession = route.id
        switch route.kind {
        case .today: action = nil
        case .pause: action = .pause(plan.id)
        case .ritual: action = .ritual(plan.id, nil)
        }
        return true
    }
}

private struct PlanStack: View {
    @Environment(AppModel.self) private var model
    @Environment(\.hookReduceMotion) private var reduced
    @Namespace private var cards
    @State private var path: [PlanDestination] = []
    @State private var sheet: AppSheet?
    @State private var didRoute = false
    let tab: HomeTab
    @Binding var selection: HomeTab
    var focusedPlanID: String? = nil
    let perform: (ActionDestination) -> Void

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if tab == .today {
                    TodayScreen(cards: cards, focusedPlanID: focusedPlanID, showPlans: { selection = .plans }, detail: open,
                                sheet: { sheet = $0 }, perform: perform)
                } else {
                    PlansScreen(cards: cards, detail: open, sheet: { sheet = $0 })
                }
            }
            .navigationTitle(tab == .today ? "今日" : "計画")
            .navigationDestination(for: PlanDestination.self) { destination in
                switch destination {
                case let .detail(id):
                    let detail = DetailScreen(id: id, sheet: { sheet = $0 }, open: { path.append($0) }, perform: perform)
                    if reduced {
                        detail.modifier(DetailFade())
                    } else {
                        detail.navigationTransition(.zoom(sourceID: id, in: cards))
                    }
                case let .history(id):
                    HistoryScreen(planID: id) { sheet = .historyRecord($0) }
                case let .hooks(id):
                    HookConnectionsScreen(planID: id) { path.append(.recipe(id, $0)) }
                case let .recipe(id, selection):
                    HookRecipeScreen(planID: id, selection: selection)
                }
            }
        }
        .sheet(item: $sheet) { route in
            NavigationStack {
                switch route {
                case let .editor(kind, plan):
                    EditorScreen(kind: kind, plan: plan, defaultReminder: HookPreferences.reminder(model.settings))
                case let .record(id, record, choose): RecordScreen(planID: id, record: record, canChoose: choose)
                case let .historyRecord(row):
                    RecordScreen(planID: row.planID, record: row, canChoose: false, fromHistory: true)
                case .settings: SettingsScreen().defaultAppStorage(HookPreferences.defaults(model.settings))
                case let .scratchNotes(runID): ScratchNotesScreen(runID: runID)
                }
            }
            .foregroundStyle(Ink.ink)
            .tint(Ink.accent)
            .preferredColorScheme(.light)
        }
        .task(id: model.data != nil) {
            if let focusedPlanID, let data = model.data, !data.today.contains(where: { $0.id == focusedPlanID }) {
                path = [.detail(focusedPlanID)]
            }
            guard tab == .today, !didRoute, model.data != nil, let target = model.settings.capture else { return }
            didRoute = true
            let plan = model.data?.plans.first ?? Fixture.reading
            switch target {
            case "record-sheet": sheet = .record(plan.id, nil, true)
            case "editor-cue": sheet = .editor(.build, nil)
            case "editor-summary": sheet = .editor(plan.kind, plan)
            case "plan-detail": path = [.detail(plan.id)]
            case "history": path = [.detail(plan.id), .history(plan.id)]
            case "hook-connections": path = [.detail(plan.id), .hooks(plan.id)]
            case "hook-recipe":
                path = [.detail(plan.id), .hooks(plan.id), .recipe(plan.id, RecipeSelection(recipe: .nfc))]
            case "settings": sheet = .settings
            case "scratch-notes": sheet = .scratchNotes(nil)
            default: break
            }
        }
    }

    private func open(_ id: String) {
        var transaction = Transaction()
        transaction.disablesAnimations = reduced
        withTransaction(transaction) { path.append(.detail(id)) }
    }
}

private struct DetailFade: ViewModifier {
    @State private var visible = false
    func body(content: Content) -> some View {
        content.opacity(visible ? 1 : 0).onAppear {
            withAnimation(Motion.fade) { visible = true }
        }
    }
}
