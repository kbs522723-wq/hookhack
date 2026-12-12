import SwiftUI
import Observation
import HookHackStore

// 画面ごとに最後の1件を保持する。書き込みや対象の変更をまたいで古いフォームを開かない。
@MainActor @Observable final class StorePageCache {
    private struct Entry {
        let scope: String
        let generation: Int
        let value: Any
    }
    @ObservationIgnored private var entries: [String: Entry] = [:]

    func read<Value>(_ key: String, scope: String, generation: Int) -> Value? {
        guard let entry = entries[key], entry.scope == scope, entry.generation == generation else { return nil }
        return entry.value as? Value
    }

    func save<Value>(_ value: Value, key: String, scope: String, generation: Int) {
        entries[key] = Entry(scope: scope, generation: generation, value: value)
    }
}

// 同じ画面の再読み込み中は前の内容を残し、世代が変わった読み取り結果は反映しない。
struct StorePage<Value: Sendable, Content: View, Placeholder: View, Empty: View>: View {
    @Environment(AppModel.self) private var model
    @Environment(StorePageCache.self) private var cache
    let key: String
    var scope = ""
    let load: @MainActor (HookStore) async throws -> Value
    let isEmpty: (Value) -> Bool
    @ViewBuilder let content: (Value) -> Content
    @ViewBuilder let placeholder: () -> Placeholder
    @ViewBuilder let emptyView: () -> Empty
    @State private var value: Value?
    @State private var failure: String?
    @State private var retry = 0

    var body: some View {
        let generation = model.generation
        let shown: Value? = value ?? cache.read(key, scope: scope, generation: generation)
        ScreenState(key: key, ready: shown != nil, failure: failure, retry: { retry += 1 },
                    empty: shown.map(isEmpty) ?? false) {
            if let shown { content(shown) }
        } placeholder: { placeholder() } emptyView: { emptyView() }
        .task(id: [generation, retry]) {
            guard let store = model.store, model.data != nil, !model.settings.hold else { return }
            do {
                let fresh = try await load(store)
                try Task.checkCancellation()
                guard generation == model.generation else { return }
                cache.save(fresh, key: key, scope: scope, generation: generation)
                value = fresh
                failure = nil
            } catch {
                if !Task.isCancelled, generation == model.generation { failure = error.localizedDescription }
            }
        }
    }
}

struct SheetClose: ToolbarContent {
    @Environment(\.dismiss) private var dismiss
    let id: String
    var body: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("閉じる") { dismiss() }.accessibilityIdentifier(id)
        }
    }
}
