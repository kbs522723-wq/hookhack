import Darwin
import Foundation
import notify
import Observation
import HookHackCore
import HookHackStore
import WidgetKit

@MainActor @Observable
final class AppModel {
    let settings: LaunchSettings
    let breakAlarms: BreakAlarms
    private(set) var planAlarmNotices: [String: PlanAlarm.Notice] = [:]
    let activities = RitualActivities()
    let autoExport: AutoExporter
    private(set) var store: HookStore?
    private(set) var data: StoreSnapshot?
    private(set) var hiddenNextPlanIDs = Set<String>()
    private static let hiddenNextPlansKey = "hiddenNextPlans"
    private(set) var loadError: String?
    private(set) var generation = 0
    var retry = 0
    var presented = Set<String>()
    @ObservationIgnored var appearedRows = Set<String>()
    @ObservationIgnored var previousMetrics: [String: WeeklyMetrics] = [:]
    @ObservationIgnored private var readNumber = 0
    @ObservationIgnored private var lastAppliedRead = 0
    /// 中身を画面に反映できた、いちばん新しい読み取りの番号。
    @ObservationIgnored private(set) var lastSuccessfulRead = 0
    /// 失敗として画面に反映した、いちばん新しい読み取りの番号。
    @ObservationIgnored private(set) var lastFailedRead = 0
    @ObservationIgnored private var writes = Set<String>()

    init(settings: LaunchSettings = LaunchSettings()) {
        self.settings = settings
        breakAlarms = BreakAlarms(settings: settings)
        autoExport = AutoExporter(settings: settings)
        BreakReminder.install(breakAlarms)
    }
    var now: Date { settings.now }
    /// 次に始める読み取りの番号。「このあとに始めた読み取りが済んだか」を見分けるのに使う。
    var nextReadNumber: Int { readNumber + 1 }

    func observe() async {
        do {
            let db: HookStore
            if let store {
                db = store
            } else {
                // 開くときに前の版の記録を移すことがある。終わるまで iOS に待ってもらう。
                let grace = BackgroundGrace("hook.openStore")
                defer { grace.end() }
                let config = settings
                db = try await Task.detached {
                    let fresh = try config.openStore()
                    for run in try await fresh.ongoingRuns() where run.currentStep?.seconds != nil {
                        let key = "ritual.clock.\(run.id).\(run.currentIndex).\(run.updatedAt.timeIntervalSinceReferenceDate).\(run.state.rawValue).\(run.shortened)"
                        if let elapsed = UserDefaults.standard.object(forKey: key) as? Double {
                            try await fresh.migrateElapsed(elapsed, for: run)
                            UserDefaults.standard.removeObject(forKey: key)
                        }
                    }
                    if config.seed == .sample, try await fresh.plans().isEmpty {
                        try await fresh.seedSample(at: config.now, calendar: config.calendar)
                    }
                    return fresh
                }.value
                try Task.checkCancellation()
                store = db
                if settings.pendingRoute == .scratch {
                    try PendingRoute(.scratch, planID: "").save(in: HookPreferences.defaults(settings))
                } else if let route = settings.pendingRoute {
                    let kind: PlanKind = route == .pause ? .replace : .ritual
                    if let plan = try await db.plans(status: .active).first(where: { $0.kind == kind }) {
                        try PendingRoute(route, planID: plan.id).save(in: HookPreferences.defaults(settings))
                    }
                }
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

    func reload(openingRitual runID: String? = nil) async {
        guard let store else { return }
        readNumber += 1
        let request = readNumber
        do {
            let result = try await store.screenSnapshot(at: now, calendar: settings.calendar)
            guard !Task.isCancelled else { return }
            guard request > lastAppliedRead else {
                if settings.seed == nil, let runID, let data { await activities.refresh(data, opening: runID) }
                return
            }
            lastAppliedRead = request
            lastSuccessfulRead = request
            if data?.day != result.day {
                let defaults = HookPreferences.defaults(settings)
                let saved = defaults.dictionary(forKey: Self.hiddenNextPlansKey)
                let ids = saved?[result.day.description] as? [String]
                hiddenNextPlanIDs = Set(ids ?? [])
                if saved != nil, ids == nil { defaults.removeObject(forKey: Self.hiddenNextPlansKey) }
            }
            data = result
            loadError = nil
            generation += 1
            await refreshHooks(openingRitual: runID)
        } catch {
            if request > lastAppliedRead, !Task.isCancelled {
                lastAppliedRead = request
                lastFailedRead = request
                loadError = error.localizedDescription
            }
        }
    }

    func hideNextPlan(_ id: String, on day: LocalDay) {
        guard day == data?.day, hiddenNextPlanIDs.insert(id).inserted else { return }
        HookPreferences.defaults(settings).set([day.description: Array(hiddenNextPlanIDs)],
                                              forKey: Self.hiddenNextPlansKey)
    }

    func write(_ key: String, perform: @MainActor (HookStore, Date) async throws -> Void) async throws -> Bool {
        guard let store else { throw CocoaError(.fileNoSuchFile) }
        guard writes.insert(key).inserted else { return false }
        defer { writes.remove(key) }
        // 記録の直後にアプリを離れても、保存と通知の予約の更新が終わるまで iOS に待ってもらう。
        let grace = BackgroundGrace("hook.write")
        defer { grace.end() }
        try await perform(store, now)
        await reload()
        return true
    }

    func refreshHooks(openingRitual runID: String? = nil) async {
        guard let store else { return }
        if settings.seed != nil {
            if settings.fakeAlarms != nil {
                await breakAlarms.reconcile(store, notificationsAllowed: false)
            }
            return
        }
        // 設定の変更や、画面に戻ったときの読み直しは write を通らない。ここでも待ってもらう。
        let grace = BackgroundGrace("hook.refresh")
        defer { grace.end() }
        WidgetCenter.shared.reloadAllTimelines()
        if let data { await activities.refresh(data, opening: runID) }
        await ReminderScheduler.shared.refresh(store)
        planAlarmNotices = await breakAlarms.notices
    }

    func exportIfDue() {
        if let store { autoExport.runIfDue(store) }
    }

    func requestRetry() {
        loadError = nil
        retry += 1
    }
}
