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
    /// ロック画面のウィジェットからのリンクを受け取ったときに控える、読み取りの番号。まだ開いていないあいだだけ値が入る。
    /// この番号以降の読み取りが済んでから開く。裏にいたあいだにウィジェットで付けた記録を、取りこぼさないため。
    @State private var linkAfterRead: Int?
    /// 画面に出ているいまの区間で、通知やショートカットが決めた行き先を開いた。同じときに届いたリンクは開かない。
    @State private var routeWon = false
    /// 「今日」に記録のシートを開かせる。依頼ごとに値を変える。
    @State private var recordRequest: UUID?
    @State private var scratchFromControl = false
    @State private var scratchOverAction = false

    var body: some View {
        TabView(selection: $tab) {
            Tab("今日", systemImage: "sun.max", value: HomeTab.today) {
                PlanStack(tab: .today, selection: $tab, focusedPlanID: todayPlanID,
                          recordRequest: $recordRequest) { action = $0 }
            }
                .accessibilityIdentifier("tab.today")
            Tab("計画", systemImage: "list.bullet.rectangle", value: HomeTab.plans) {
                PlanStack(tab: .plans, selection: $tab, recordRequest: .constant(nil)) { action = $0 }
            }
                .accessibilityIdentifier("tab.plans")
            Tab("ふりかえり", systemImage: "calendar", value: HomeTab.review) {
                NavigationStack { ReviewScreen() }
            }
            .accessibilityIdentifier("tab.review")
        }
        .id(routeSession)
        .modifier(RitualAccessory(run: model.data?.ongoingRuns.first) { action = $0 })
        .modifier(AutoExportTrigger())
        .fullScreenCover(item: $action, onDismiss: { model.settings.presentedRitualID = nil }) { destination in
            NavigationStack {
                switch destination {
                case let .ritual(planID, runID): RitualScreen(planID: planID, requestedRunID: runID)
                case let .pause(id): PauseScreen(planID: id)
                }
            }
            .preferredColorScheme(model.settings.colorScheme)
            .sheet(isPresented: $scratchOverAction) {
                NavigationStack {
                    ScratchNotesScreen(quickEntry: scratchTarget(for: destination))
                }
            }
        }
        .sheet(isPresented: $scratchFromControl) {
            NavigationStack { ScratchNotesScreen(quickEntry: .automatic) }
        }
        .environment(\.hookReduceMotion, systemMotion || model.settings.reduceMotion)
        .environment(cache)
        .foregroundStyle(Ink.ink)
        .tint(Ink.accent)
        .preferredColorScheme(model.settings.colorScheme)
        .task(id: model.retry) { await model.observe() }
        .task(id: model.data != nil) {
            guard let data = model.data, !checkedRestoration else { return }
            if takePendingRoute() { return }
            checkedRestoration = true
            if action == nil, !model.settings.hold,
               let run = data.ongoingRuns.first(where: { $0.id == model.settings.presentedRitualID }) {
                action = .ritual(run.planID, run.id)
            }
            openRecordLink()
        }
        .onChange(of: scene) { old, phase in
            if phase == .active {
                Task { await model.reload() }
            } else {
                if old == .active {
                    // 画面を離れた。行き先を開いた印と、「今日」に渡したまま残った依頼を片づける。
                    routeWon = false
                    recordRequest = nil
                }
                // 裏へ回ったら、開かずに残ったリンクも捨てる。前に出てくる途中（.inactive）で届いたリンクは残す。
                if phase == .background { linkAfterRead = nil }
            }
        }
        .onChange(of: model.generation) {
            // 通知やショートカットが決めた行き先を先に見る。無ければ、ウィジェットからのリンクを開く。
            if !takePendingRoute() { openRecordLink() }
        }
        .onOpenURL { receive($0) }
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
            if let url = model.settings.openURL { receive(url) }
        }
    }

    private func receive(_ url: URL) {
        guard HookLink.opensRecord(url) else { return }
        // 通知などの行き先を開いた直後と、儀式、シート、確認の問いかけが出ているときは、受け取らない。
        guard !routeWon, action == nil, !Self.isPresenting else {
            linkAfterRead = nil
            return
        }
        // すぐには開かない。このあとに始めた読み取りが済んでから、開くかどうかと、選んでおく計画を決める。
        linkAfterRead = model.nextReadNumber
        if scene == .active { Task { await model.reload() } }
    }

    /// リンクが新しい読み取りを待っているあいだは偽。それより古い読み取りで行き先を決めないために使う。
    private var freshEnough: Bool {
        guard let after = linkAfterRead else { return true }
        return model.lastSuccessfulRead >= after
    }

    /// ロック画面のウィジェットから来たときに、「今日」の上に記録のシートを開く。
    /// 呼ぶのは、通知やショートカットの行き先（takePendingRoute）を見たすぐあとだけにする。
    private func openRecordLink() {
        guard let after = linkAfterRead else { return }
        // リンクのあとの読み取りが失敗したら、開くのをやめる。あとの別の読み直しで、不意に開かないようにする。
        if model.lastFailedRead >= after {
            linkAfterRead = nil
            return
        }
        // データが読めて、続きの儀式を戻すかどうかが決まり、リンクのあとに始めた読み取りが済むまで待つ。
        guard scene == .active, checkedRestoration, model.data != nil, freshEnough else { return }
        linkAfterRead = nil
        // 通知などの行き先を開いたときと、儀式、シート、確認の問いかけが出ているあいだは、割り込まない。
        guard !routeWon, action == nil, !Self.isPresenting else { return }
        tab = .today
        recordRequest = UUID()
    }

    /// シート、儀式の画面、確認の問いかけなど、何かが手前に出ているか。どのタブから出したものでも分かる。
    private static var isPresenting: Bool {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .contains { !$0.isHidden && $0.rootViewController?.presentedViewController != nil }
    }

    private func scratchTarget(for destination: ActionDestination) -> ScratchNote.CaptureTarget {
        guard case let .ritual(planID, requestedID) = destination else { return .automatic }
        let id = requestedID ?? model.settings.presentedRitualID
        let run = model.data?.ongoingRuns.first { $0.planID == planID && $0.id == id }
        return .presented(run?.id)
    }

    @discardableResult
    private func takePendingRoute() -> Bool {
        // 行き先は、取り出すと保存先から消える。リンクが待っている読み取りより古いデータでは、取り出さない。
        guard freshEnough, scene == .active, let data = model.data,
              let route = PendingRoute.take(from: HookPreferences.defaults(model.settings)) else { return false }
        if let runID = route.runID {
            guard data.ongoingRuns.contains(where: {
                $0.id == runID && $0.planID == route.planID && $0.state == .paused
            }) else { return false }
        } else if route.kind != .scratch, data.plan(route.planID) == nil {
            return false
        }
        // 通知やショートカットが決めた行き先を優先し、同じときに届いたウィジェットのリンクは捨てる。
        routeWon = true
        linkAfterRead = nil
        recordRequest = nil
        checkedRestoration = true
        tab = .today
        todayPlanID = route.kind == .today ? route.planID : nil
        routeSession = route.id
        switch route.kind {
        case .today: action = nil
        case .pause: action = .pause(route.planID)
        case .ritual: action = .ritual(route.planID, route.runID)
        case .scratch:
            // 全画面の儀式や「1拍おく」を閉じず、その上から入力できるようにする。
            if action == nil { scratchFromControl = true }
            else { scratchOverAction = true }
        }
        return true
    }
}

/// 画面に出て、記録が読めたら、自動の書き出しを1回だけ見る。失敗した日も、記録のたびにはやり直さない。
private struct AutoExportTrigger: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scene

    func body(content: Content) -> some View {
        content.onChange(of: scene == .active && model.data != nil, initial: true) { _, ready in
            if ready { model.exportIfDue() }
        }
    }
}

private struct PlanStack: View {
    @Environment(AppModel.self) private var model
    @Environment(\.hookReduceMotion) private var reduced
    @Environment(\.scenePhase) private var scene
    @Namespace private var cards
    @State private var path: [PlanDestination] = []
    @State private var sheet: AppSheet?
    @State private var didRoute = false
    let tab: HomeTab
    @Binding var selection: HomeTab
    var focusedPlanID: String? = nil
    @Binding var recordRequest: UUID?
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
                    // 「視差効果を減らす」ではカードからの拡大を使わず、OS の標準の遷移に任せる。
                    // 動きを止めて押し込み、自前で薄く現す作りは、中身が数秒出ないことがあったのでやめた。
                    if reduced {
                        detail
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
            .preferredColorScheme(model.settings.colorScheme)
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
        .task(id: recordRequest) { openRecord() }
    }

    /// 「操作」→「記録」と同じシートを開く。今日まだ始めていない最初の計画を選んでおく。
    /// 今日の計画がどれも始めてあれば今日の先頭を、今日の計画が無ければ使っている計画の先頭を選ぶ。
    private func openRecord() {
        guard tab == .today, recordRequest != nil else { return }
        recordRequest = nil
        guard scene == .active, selection == .today, sheet == nil, let data = model.data else { return }
        let started = Set(data.records.filter { $0.outcome == .started }.map(\.planID))
        let plan = data.today.first(where: { !started.contains($0.id) }) ?? data.today.first
            ?? data.plans.first(where: { $0.status == .active })
        if let plan { sheet = .record(plan.id, nil, true) }
    }

    private func open(_ id: String) {
        path.append(.detail(id))
    }
}

private extension LaunchSettings {
    /// 無ければ端末の設定に従う。試験の起動でだけ決める。
    var colorScheme: ColorScheme? { darkAppearance.map { $0 ? .dark : .light } }
}
