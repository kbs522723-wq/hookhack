import Foundation
import HookHackCore
import HookHackStore

nonisolated enum RitualAction: Sendable {
    case complete, skip, pause, resume, shorten, saveNote
    case abandon(String)
    case selectBreak(RitualBreak?, Date, useAlarm: Bool)

    func applying(to run: RitualRun, at now: Date) -> RitualRun {
        switch self {
        case .complete: RitualStepAction.complete.applying(to: run, at: now)
        case .skip: RitualStepAction.skip.applying(to: run, at: now)
        case .pause: RitualStepAction.pause.applying(to: run, at: now)
        case .resume: RitualStepAction.resume.applying(to: run, at: now)
        case .shorten: run.shortening(at: now)
        case .saveNote, .selectBreak: run
        case let .abandon(handoff): run.abandoning(at: now, handoffNote: handoff)
        }
    }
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
}

nonisolated enum StepTimeLabel {
    static func string(_ seconds: Int) -> String {
        String(format: "%ld:%02ld", seconds / 60, seconds % 60)
    }
}
