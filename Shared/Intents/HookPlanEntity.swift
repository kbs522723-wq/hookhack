import AppIntents
import HookHackCore
import HookHackStore

nonisolated struct HookPlanEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "計画")
    static let defaultQuery = HookPlanQuery()
    let id: String
    let name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }

    init(_ plan: Plan) {
        id = plan.id
        name = plan.content.title
    }
}

nonisolated struct HookPlanQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [HookPlanEntity] {
        let plans = try await Self.plans()
        let byID = Dictionary(uniqueKeysWithValues: plans.map { ($0.id, $0) })
        return identifiers.compactMap { byID[$0] }
    }

    func suggestedEntities() async throws -> [HookPlanEntity] { try await Self.plans() }

    static func plans(_ kind: PlanKind? = nil) async throws -> [HookPlanEntity] {
        let db = try HookEnvironment.openStore()
        return try await db.plans(status: .active).filter { kind == nil || $0.kind == kind }.map(HookPlanEntity.init)
    }
}

nonisolated struct ReplacementOptions: DynamicOptionsProvider {
    func results() async throws -> [HookPlanEntity] { try await HookPlanQuery.plans(.replace) }
}

nonisolated struct RitualOptions: DynamicOptionsProvider {
    func results() async throws -> [HookPlanEntity] { try await HookPlanQuery.plans(.ritual) }
}
