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
        return try startRitual(planID: planID, opportunityID: candidate?.id, at: now, operationID: UUID().uuidString)
    }

    func advanceRitual(_ run: RitualRun, action: RitualAction, at now: Date) throws -> RitualCompletion? {
        let next = action.applying(to: run, at: now)
        guard next != run else { return nil }
        var finish: RitualCompletion?
        if next.state == .finished {
            guard let row = try opportunity(id: next.opportunityID) else { throw CocoaError(.coderReadCorrupt) }
            finish = RitualCompletion(run: next, record: row)
        }
        let clock = StepClock(run)
        let nextClock = StepClock(next)
        let timed = next.currentStep?.seconds != nil
        // 遷移先の時計を先に用意する。保存が失敗しても遷移元のキーを読み続けられる。
        if timed { nextClock.checkpoint(next.currentIndex == run.currentIndex ? clock.elapsed(at: now) : 0) }
        do {
            try saveRitualRun(next, replacing: run)
        } catch {
            if timed { nextClock.checkpoint(nextClock.stored) }
            throw error
        }
        if clock.key != nextClock.key { clock.checkpoint(nil) }
        return finish
    }
}

// DB の手順・状態・更新時刻に対応する、それ以前の実働秒数だけを補う。
nonisolated struct StepClock {
    let run: RitualRun
    let stored: TimeInterval?
    let key: String

    init(_ run: RitualRun) {
        self.run = run
        key = "ritual.clock.\(run.id).\(run.currentIndex).\(run.updatedAt.timeIntervalSinceReferenceDate).\(run.state.rawValue).\(run.shortened)"
        stored = UserDefaults.standard.object(forKey: key) as? Double
    }

    func elapsed(at now: Date) -> TimeInterval {
        let carried = stored ?? max(0, run.updatedAt.timeIntervalSince(run.results.last?.recordedAt ?? run.startedAt))
        return carried + (run.state == .running ? max(0, now.timeIntervalSince(run.updatedAt)) : 0)
    }

    func checkpoint(_ value: TimeInterval?) { UserDefaults.standard.set(value, forKey: key) }
}
