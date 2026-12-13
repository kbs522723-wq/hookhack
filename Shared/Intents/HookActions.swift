import Foundation
import HookHackCore
import HookHackStore
import WidgetKit

nonisolated enum HookActionError: LocalizedError {
    case unavailable, invalidAmount
    var errorDescription: String? {
        switch self {
        case .unavailable: "この計画は利用できません。計画を選び直してください。"
        case .invalidAmount: "量には0以上の数を入力してください。"
        }
    }
}

nonisolated enum HookActions {
    static func store(for id: String, kind: PlanKind? = nil) async throws -> HookStore {
        let db = try HookEnvironment.openStore()
        guard let plan = try await db.plan(id: id), plan.status == .active,
              kind == nil || plan.kind == kind else { throw HookActionError.unavailable }
        return db
    }

    static func test(_ db: HookStore, planID: String, source: HookSource = .shortcut,
                     bindingID: String? = nil, at date: Date = .now) async throws {
        try await db.receiveSignal(planID: planID, source: source, bindingID: bindingID,
                                   at: date, isTest: true, operationID: UUID().uuidString)
        WidgetCenter.shared.reloadAllTimelines()
    }

    static func signal(_ id: String, source: HookSource, route: PendingRoute.Kind? = nil) async throws {
        let kind: PlanKind? = switch route {
        case .pause: .replace
        case .ritual: .ritual
        default: nil
        }
        let db = try await store(for: id, kind: kind)
        try await db.receiveSignal(planID: id, source: source, at: .now, operationID: UUID().uuidString)
        if let route { try PendingRoute(route, planID: id).save() }
        await didRecord(in: db)
    }

    static func didRecord(in db: HookStore) async {
        WidgetCenter.shared.reloadAllTimelines()
        await ReminderScheduler.shared.refresh(db)
    }
}
