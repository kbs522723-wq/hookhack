import SwiftUI
import Combine
import HookHackCore
import UIKit

extension EnvironmentValues {
    @Entry var hookReduceMotion = false
}

enum HomeTab: Hashable { case today, plans, review }

enum AppSheet: Identifiable {
    case editor(PlanKind, Plan?)
    case record(String, Opportunity?, Bool)

    var id: String {
        switch self {
        case let .editor(kind, plan): "editor.\(plan?.id ?? kind.rawValue)"
        case let .record(id, record, _): "record.\(record?.id ?? id)"
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var systemMotion
    @Environment(\.scenePhase) private var scene
    @State private var tab: HomeTab = .today

    var body: some View {
        TabView(selection: $tab) {
            Tab("今日", systemImage: "sun.max", value: HomeTab.today) { PlanStack(tab: .today) }
                .accessibilityIdentifier("tab.today")
            Tab("計画", systemImage: "list.bullet.rectangle", value: HomeTab.plans) { PlanStack(tab: .plans) }
                .accessibilityIdentifier("tab.plans")
            Tab("ふりかえり", systemImage: "calendar", value: HomeTab.review) {
                NavigationStack { ReviewScreen().navigationTitle("ふりかえり") }
            }
            .accessibilityIdentifier("tab.review")
        }
        .environment(\.hookReduceMotion, systemMotion || model.settings.reduceMotion)
        .foregroundStyle(Ink.ink)
        .tint(Ink.accent)
        .preferredColorScheme(.light)
        .task(id: model.retry) { await model.observe() }
        .onChange(of: scene) { _, phase in
            if phase == .active { Task { await model.reload() } }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            Task { await model.reload() }
        }
        .onAppear {
            if model.settings.capture == "review-empty" { tab = .review }
            if model.settings.capture == "plans" { tab = .plans }
        }
    }
}

private struct PlanStack: View {
    @Environment(AppModel.self) private var model
    @Environment(\.hookReduceMotion) private var reduced
    @Namespace private var cards
    @State private var path: [String] = []
    @State private var sheet: AppSheet?
    @State private var didRoute = false
    let tab: HomeTab

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if tab == .today {
                    TodayScreen(cards: cards, detail: open, sheet: { sheet = $0 })
                } else {
                    PlansScreen(cards: cards, detail: open, sheet: { sheet = $0 })
                }
            }
            .navigationTitle(tab == .today ? "今日" : "計画")
            .navigationDestination(for: String.self) { id in
                let detail = DetailScreen(id: id, sheet: { sheet = $0 })
                if reduced {
                    detail.modifier(DetailFade())
                } else {
                    detail.navigationTransition(.zoom(sourceID: id, in: cards))
                }
            }
        }
        .sheet(item: $sheet) { route in
            NavigationStack {
                switch route {
                case let .editor(kind, plan): EditorScreen(kind: kind, plan: plan)
                case let .record(id, record, choose): RecordScreen(planID: id, record: record, canChoose: choose)
                }
            }
            .foregroundStyle(Ink.ink)
            .tint(Ink.accent)
            .preferredColorScheme(.light)
        }
        .task(id: model.data != nil) {
            guard tab == .today, !didRoute, model.data != nil, let target = model.settings.capture else { return }
            didRoute = true
            let plan = model.data?.plans.first ?? Fixture.reading
            switch target {
            case "record-sheet": sheet = .record(plan.id, nil, true)
            case "editor-cue": sheet = .editor(.build, nil)
            case "editor-summary": sheet = .editor(plan.kind, plan)
            case "plan-detail": path = [plan.id]
            default: break
            }
        }
    }

    private func open(_ id: String) {
        var transaction = Transaction()
        transaction.disablesAnimations = reduced
        withTransaction(transaction) { path.append(id) }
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

struct ReviewScreen: View {
    var body: some View {
        ScreenState(key: "review-empty", empty: true) {
            page
        } placeholder: { page } emptyView: { page }
    }

    private var page: some View {
        PageColumn {
            EmptyMessage(title: "まだ記録がない", symbol: "calendar")
                .accessibilityIdentifier("review.empty")
        }
    }
}
