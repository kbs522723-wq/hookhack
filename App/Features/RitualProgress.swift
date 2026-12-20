import Foundation
import HookHackCore
import HookHackStore

nonisolated enum RitualAction: Sendable {
    case complete, skip, pause, resume, shorten, saveNote
    case abandon(String)
    case selectBreak(RitualBreak?, Date)

    func applying(to run: RitualRun, at now: Date) -> RitualRun {
        switch self {
        case .complete: run.completingStep(at: now)
        case .skip: run.skippingStep(at: now)
        case .pause: run.pausing(at: now)
        case .resume: run.resuming(at: now)
        case .shorten: run.shortening(at: now)
        case .saveNote, .selectBreak: run
        case let .abandon(handoff): run.abandoning(at: now, handoffNote: handoff)
        }
    }
}

nonisolated struct RitualCompletion: Identifiable, Sendable {
    let run: RitualRun
    let record: Opportunity
    var id: String { run.id }
}

extension HookStore {
    func openRitual(planID: String, runID: String?, at now: Date) throws -> RitualRun? {
        let active = try ongoingRuns(planID: planID)
        if let runID { return active.first { $0.id == runID } }
        if let current = active.first { return current }
        guard let plan = try plan(id: planID), plan.status == .active,
              plan.kind == .ritual, !plan.content.steps.isEmpty else { return nil }
        return try startRitual(planID: planID, at: now, operationID: UUID().uuidString)
    }

    func advanceRitual(_ run: RitualRun, to next: RitualRun) throws -> RitualCompletion? {
        guard next != run else { return nil }
        var finish: RitualCompletion?
        if next.state == .finished {
            guard let row = try opportunity(id: next.opportunityID) else { throw CocoaError(.coderReadCorrupt) }
            finish = RitualCompletion(run: next, record: row)
        }
        try saveRitualRun(next, replacing: run)
        return finish
    }
}

nonisolated enum StepTimeLabel {
    static func string(_ seconds: Int) -> String {
        String(format: "%ld:%02ld", seconds / 60, seconds % 60)
    }
}
