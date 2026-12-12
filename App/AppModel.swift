import Darwin
#if canImport(DarwinNotify)
import DarwinNotify
#endif
import Foundation
import Observation
import HookHackCore
import HookHackStore

@MainActor @Observable
final class AppModel {
    let settings: LaunchSettings
    private(set) var store: HookStore?
    private(set) var data: StoreSnapshot?
    private(set) var loadError: String?
    private(set) var generation = 0
    var retry = 0
    var presented = Set<String>()
    @ObservationIgnored var appearedRows = Set<String>()
    @ObservationIgnored var previousMetrics: [String: WeeklyMetrics] = [:]
    @ObservationIgnored private var readNumber = 0
    @ObservationIgnored private var lastAppliedRead = 0
    @ObservationIgnored private var writes = Set<String>()

    init(settings: LaunchSettings = LaunchSettings()) { self.settings = settings }
    var now: Date { settings.now }

    func observe() async {
        do {
            let db: HookStore
            if let store {
                db = store
            } else {
                let config = settings
                db = try await Task.detached {
                    let fresh = try config.openStore()
                    if config.seed == .sample {
                        try await fresh.seedSample(at: config.now, calendar: config.calendar)
                    }
                    return fresh
                }.value
                try Task.checkCancellation()
                store = db
            }
            let stream: AsyncStream<Void>
            if settings.seed == nil, let shared = Self.sharedChanges() {
                stream = shared
            } else {
                stream = await db.changes()
            }
            await reload()
            for await _ in stream {
                guard !Task.isCancelled else { return }
                await reload()
            }
        } catch {
            if !Task.isCancelled { loadError = error.localizedDescription }
        }
    }

    // ファイルを共有する拡張からの書き込みも、同じ通知名で届く。
    nonisolated private static func sharedChanges() -> AsyncStream<Void>? {
        let (stream, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        var token: Int32 = 0
        guard notify_register_dispatch(HookStore.darwinNotificationName, &token, .main, { _ in
            continuation.yield(())
        }) == 0 else { return nil }
        continuation.onTermination = { [token] _ in _ = notify_cancel(token) }
        return stream
    }

    func reload() async {
        guard let store else { return }
        readNumber += 1
        let request = readNumber
        do {
            let result = try await store.screenSnapshot(at: now, calendar: settings.calendar)
            guard request > lastAppliedRead, !Task.isCancelled else { return }
            lastAppliedRead = request
            data = result
            loadError = nil
            generation += 1
        } catch {
            if request > lastAppliedRead, !Task.isCancelled {
                lastAppliedRead = request
                loadError = error.localizedDescription
            }
        }
    }

    func write(_ key: String, perform: @MainActor (HookStore, Date) async throws -> Void) async throws -> Bool {
        guard let store else { throw CocoaError(.fileNoSuchFile) }
        guard writes.insert(key).inserted else { return false }
        defer { writes.remove(key) }
        try await perform(store, now)
        await reload()
        return true
    }

    func requestRetry() {
        loadError = nil
        retry += 1
    }
}
