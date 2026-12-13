import Foundation
import HookHackCore
import HookHackStore

nonisolated enum RitualAction: Sendable {
    case complete, skip, pause, resume, shorten, abandon

    func applying(to run: RitualRun, at now: Date) -> RitualRun {
        switch self {
        case .complete: run.completingStep(at: now)
        case .skip: run.skippingStep(at: now)
        case .pause: run.pausing(at: now)
        case .resume: run.resuming(at: now)
        case .shorten: run.shortening(at: now)
        case .abandon: run.abandoning(at: now)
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
        let candidate = try today(at: now).opportunities.last {
            $0.planID == planID && $0.origin == .signal && $0.outcome == .unknown
        }
        return try startRitual(planID: planID, opportunityID: candidate?.id, prompted: candidate != nil,
                               at: now, operationID: UUID().uuidString)
    }

    func advanceRitual(_ run: RitualRun, action: RitualAction, at now: Date) throws -> RitualCompletion? {
        let next = action.applying(to: run, at: now)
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

nonisolated struct StepClock {
    let run: RitualRun
    let stored: TimeInterval?

    func elapsed(at now: Date) -> TimeInterval {
        let carried = stored ?? max(0, run.updatedAt.timeIntervalSince(run.results.last?.recordedAt ?? run.startedAt))
        return carried + (run.state == .running ? max(0, now.timeIntervalSince(run.updatedAt)) : 0)
    }
}
