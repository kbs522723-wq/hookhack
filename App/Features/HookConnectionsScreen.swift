import SwiftUI
import HookHackCore
import HookHackStore

struct HookConnectionsScreen: View {
    @Environment(AppModel.self) private var model
    let planID: String
    let open: (RecipeSelection) -> Void

    var body: some View {
        let plan = model.data?.plan(planID)
        StorePage(key: "hook-connections", scope: planID, load: { try await $0.bindings(planID: planID) },
                  isEmpty: { $0.isEmpty || plan == nil }) { bindings in
            if let plan { page(plan, bindings) }
        } placeholder: { page(plan ?? Fixture.reading, []) } emptyView: {
            if let plan { page(plan, []) }
            else { PageColumn { EmptyMessage(title: "計画が見つかりません") } }
        }
        .navigationTitle("フックの接続").navigationBarTitleDisplayMode(.inline)
    }

    private func page(_ plan: Plan, _ bindings: [HookBinding]) -> some View {
        let choices = HookRecipe.ordered(for: plan.kind)
        let ordered = choices.filter { $0.availability(for: plan) == nil } + choices.filter { $0.availability(for: plan) != nil }
        return PageColumn(scrollID: "hooks.scroll") {
            Text(plan.content.title).font(.title3.weight(.semibold)).skeletonInk()
            if bindings.isEmpty {
                Text("追加した接続はありません").font(.subheadline).skeletonInk()
            } else {
                PaperCard {
                    Text("追加した接続").font(.headline).skeletonInk()
                    ForEach(bindings, id: \.id) { binding in
                        let recipe = ordered.first { $0.source == binding.source && $0.title == binding.label }
                            ?? HookRecipe.allCases.first { $0.source == binding.source } ?? .manual
                        row(binding.label, detail: binding.enabled ? "有効" : "停止中", id: "hooks.binding.\(binding.id)") {
                            open(RecipeSelection(recipe: recipe, bindingID: binding.id))
                        }
                    }
                }
            }
            PaperCard {
                Text("この計画の入口").font(.headline).skeletonInk()
                ForEach(ordered, id: \.self) { recipe in
                    if recipe != ordered.first { Divider() }
                    row(recipe.title, detail: recipe.availability(for: plan) ??
                        (recipe.condition == nil ? nil : "Shortcutsでつなげる出来事"), id: "hooks.recipe.\(recipe.rawValue)") {
                        open(RecipeSelection(recipe: recipe))
                    }
                }
            }
        }
    }

    private func row(_ title: String, detail: String?, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: Space.tiny) {
                    Text(title)
                    if let detail { Text(detail).font(.caption) }
                }
                Spacer()
                Image(systemName: "chevron.right")
            }
            .frame(minHeight: Space.hit).contentShape(Rectangle()).skeletonInk()
        }
        .buttonStyle(.plain).accessibilityIdentifier(id)
    }
}

private nonisolated struct RecipeStatus: Sendable {
    let binding: HookBinding?
    let received: Date?
}

private extension HookStore {
    func status(planID: String, selection: RecipeSelection) throws -> RecipeStatus {
        let bindings = try bindings(planID: planID)
        let recipe = selection.recipe
        let sourceCount = bindings.filter { $0.source == recipe.source }.count
        let binding = bindings.first {
            if let id = selection.bindingID { return $0.id == id }
            return $0.source == recipe.source && $0.label == recipe.title
        }
        let latest = try signals(planID: planID).first { signal in
            if let id = signal.bindingID { return id == binding?.id }
            // 入口の種類しかない信号を、同じ種類の複数のレシピに帰属させない。
            return recipe.source != .shortcut && signal.source == recipe.source &&
                sourceCount <= 1
        }?.receivedAt
        return RecipeStatus(binding: binding, received: [latest, binding?.lastTestAt].compactMap { $0 }.max())
    }

    func connect(planID: String, recipe: HookRecipe, source: HookSource, at date: Date) throws {
        if try bindings(planID: planID).contains(where: { $0.source == source && $0.label == recipe.title }) { return }
        try addBinding(planID: planID, source: source, label: recipe.title, at: date)
    }
}

struct HookRecipeScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    let planID: String
    let selection: RecipeSelection
    @State private var testing = false
    @State private var error: String?
    @State private var busy = false
    private var recipe: HookRecipe { selection.recipe }

    var body: some View {
        let plan = model.data?.plan(planID)
        StorePage(key: "hook-recipe", scope: "\(planID).\(recipe.rawValue).\(selection.bindingID ?? "")",
                  load: { try await $0.status(planID: planID, selection: selection) },
                  isEmpty: { plan == nil || (selection.bindingID != nil && $0.binding == nil) }) { status in
            if let plan { page(plan, status) }
        } placeholder: {
            page(plan ?? Fixture.reading, RecipeStatus(binding: nil, received: nil))
        } emptyView: {
            PageColumn { EmptyMessage(title: "接続先が見つかりません") }
        }
        .navigationTitle("接続の手順").navigationBarTitleDisplayMode(.inline)
        .operationAlert($error)
    }

    private func page(_ plan: Plan, _ status: RecipeStatus) -> some View {
        let customShortcut = selection.bindingID != nil && recipe == .siri && status.binding?.label != recipe.title
        let steps = customShortcut
            ? ["Shortcutsでこの接続に使うショートカットかオートメーションを開く", "フックハックの操作と計画を確認する"]
            : recipe.steps(for: plan)
        return PageColumn(scrollID: "hook.scroll") {
            Text(status.binding?.label ?? recipe.title).font(.title2.weight(.semibold)).skeletonInk()
            if let reason = recipe.availability(for: plan) {
                EmptyMessage(title: reason)
                if let binding = status.binding, binding.enabled { toggle(binding) }
            } else {
                PaperCard {
                    Text("設定の手順").font(.headline).skeletonInk()
                    ForEach(steps, id: \.self) { Text($0).skeletonInk() }
                    Button("Shortcutsを開く") {
                        if let url = URL(string: "shortcuts://") {
                            openURL(url) { opened in
                                if !opened { error = "Shortcutsを開けませんでした。" }
                            }
                        }
                    }
                    .buttonStyle(HookButton()).accessibilityIdentifier("hook.openShortcuts")
                }
                PaperCard {
                    if let binding = status.binding {
                        Button("接続を試す") { testing.toggle() }
                            .buttonStyle(HookButton()).disabled(busy || !binding.enabled)
                            .accessibilityIdentifier("hook.test")
                        if testing && binding.enabled {
                            Button("試験信号を送る") {
                                write { db, date in
                                    try await db.receiveSignal(planID: planID, source: binding.source, bindingID: binding.id,
                                                               at: date, isTest: true, operationID: UUID().uuidString)
                                }
                            }
                            .buttonStyle(HookButton(primary: true)).disabled(busy)
                            .accessibilityIdentifier("hook.sendTest")
                        }
                    } else if let source = recipe.source {
                        Button("接続を追加") {
                            write { db, date in try await db.connect(planID: planID, recipe: recipe, source: source, at: date) }
                        }
                        .buttonStyle(HookButton(primary: true)).disabled(busy).accessibilityIdentifier("hook.add")
                    }
                    Text("最後に信号を受けた時刻").font(.subheadline).skeletonInk()
                    Text(verbatim: status.received.map { timestamp($0) } ?? "未受信")
                        .skeletonInk().accessibilityIdentifier("hook.received")
                }
                PaperCard {
                    Text("止め方").font(.headline).skeletonInk()
                    Text(customShortcut ? "Shortcutsで割り当てた操作を取り除く。" : recipe.stop).skeletonInk()
                    if let binding = status.binding {
                        toggle(binding)
                    }
                }
                Text("機種を替えたら、もう一度接続を試してください。").font(.footnote).skeletonInk()
            }
        }
    }

    private func timestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = model.settings.calendar.timeZone
        formatter.dateFormat = "yyyy/MM/dd HH:mm"
        return formatter.string(from: date)
    }

    private func toggle(_ binding: HookBinding) -> some View {
        Button(binding.enabled ? "接続を停止" : "接続を再開") {
            write { db, date in
                try await db.setBindingEnabled(id: binding.id, enabled: !binding.enabled, at: date)
            }
        }
        .buttonStyle(HookButton()).disabled(busy).accessibilityIdentifier("hook.toggle")
    }

    private func write(_ action: @escaping @MainActor (HookStore, Date) async throws -> Void) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do { _ = try await model.write("hook.\(planID).\(recipe.rawValue)", perform: action) }
            catch { self.error = error.localizedDescription }
        }
    }
}
