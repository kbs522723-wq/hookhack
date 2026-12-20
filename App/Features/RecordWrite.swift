import Foundation
import HookHackCore
import HookHackStore

struct RecordWrite {
    let result: Outcome
    let quantity: Double?
    let mini: Bool
    let fallback: Bool
    let prompted: Bool
    let automatic: Automaticity?
    let oldBehavior: TriState
    let substitute: TriState
    let note: String

    private nonisolated struct InvalidAmount: LocalizedError {
        var errorDescription: String? { "量には0以上の数を入力してください。" }
    }

    static func parseAmount(_ amount: String) throws -> Double? {
        let normalized = amount.trimmed.replacingOccurrences(of: Locale.current.decimalSeparator ?? ".", with: ".")
        let quantity = Double(normalized)
        if !normalized.isEmpty && !(quantity.map { $0.isFinite && $0 >= 0 } ?? false) {
            throw InvalidAmount()
        }
        return quantity
    }

    func save(in model: AppModel, plan: Plan, version: PlanContent, revision: Int, original: Opportunity?,
              fromHistory: Bool = false, completedRunID: String? = nil, handoff: String = "") async throws -> Bool {
        try await model.write("record.\(plan.id)") { db, now in
            guard let day = LocalDay(now, calendar: model.settings.calendar) else {
                throw CocoaError(.coderInvalidValue)
            }
            var row = original ?? Opportunity(
                id: UUID().uuidString, planID: plan.id, revision: revision, localDay: day,
                origin: version.cue.kind.hasSchedule ? .scheduled : (fallback ? .fallback : .manual),
                occurredAt: now, unit: version.unit
            )
            row.outcome = result
            row.startedAt = result == .started ? (row.startedAt ?? (fromHistory ? row.occurredAt : now)) : nil
            row.amount = quantity
            if quantity != nil, row.unit == nil { row.unit = version.unit }
            row.usedMini = mini
            row.usedFallback = fallback
            row.prompted = prompted
            row.automatic = automatic
            row.oldBehavior = oldBehavior
            row.substitute = substitute
            row.note = note.nonempty
            if let completedRunID, let original, let next = handoff.nonempty {
                row.updatedAt = now
                try await db.saveCompletionRecord(row, replacing: original, handoff: next,
                                                  runID: completedRunID)
            } else if result == .started, !fromHistory, completedRunID == nil, row.localDay == day {
                try await db.confirmStart(planID: plan.id, at: now, prompted: prompted,
                                          usedMini: mini, usedFallback: fallback, replacing: original,
                                          operationID: UUID().uuidString,
                                          details: .entry(amount: quantity, unit: row.unit, automatic: automatic,
                                                          oldBehavior: oldBehavior, substitute: substitute, note: row.note))
            } else {
                try await db.saveOpportunity(row, replacing: original, at: now, operationID: UUID().uuidString)
            }
        }
    }
}

extension RecordWrite {
    static func start(in model: AppModel, plan: Plan, usedMini: Bool, usedFallback: Bool = false,
                      replacing original: Opportunity? = nil) async throws -> Bool {
        try await model.write("start.\(plan.id)") { db, now in
            try await db.confirmStart(planID: plan.id, at: now, usedMini: usedMini,
                                      usedFallback: usedFallback, replacing: original, operationID: UUID().uuidString)
        }
    }

    init(candidate: Opportunity?, result: Outcome) throws {
        let amount = candidate?.amount.map { String($0) } ?? ""
        self.init(result: result, quantity: try Self.parseAmount(amount),
                  mini: candidate?.usedMini ?? false, fallback: candidate?.usedFallback ?? false,
                  prompted: candidate?.prompted ?? false, automatic: candidate?.automatic,
                  oldBehavior: candidate?.oldBehavior ?? .unknown, substitute: candidate?.substitute ?? .unknown,
                  note: candidate?.note ?? "")
    }
}
