import Foundation

public enum RitualRunState: String, Codable, Sendable {
    case running, paused, finished, abandoned
}

public struct StepResult: Codable, Equatable, Sendable {
    public enum Disposition: String, Codable, Sendable {
        case completed, skipped
    }

    public let stepID: String
    public let disposition: Disposition
    public let recordedAt: Date

    public init(stepID: String, disposition: Disposition, recordedAt: Date) {
        self.stepID = stepID
        self.disposition = disposition
        self.recordedAt = recordedAt
    }
}

public struct RitualRun: Codable, Equatable, Sendable {
    public let id: String
    public let planID: String
    public let revision: Int
    public let opportunityID: String
    public private(set) var state: RitualRunState
    public let steps: [RitualStep]
    public private(set) var results: [StepResult]
    public private(set) var currentIndex: Int
    public private(set) var shortened: Bool
    public private(set) var handoffNote: String?
    public let startedAt: Date
    public private(set) var updatedAt: Date
    public private(set) var endedAt: Date?

    public var currentStep: RitualStep? {
        guard state == .running || state == .paused, steps.indices.contains(currentIndex) else { return nil }
        return steps[currentIndex]
    }

    public init(id: String, planID: String, revision: Int, opportunityID: String, state: RitualRunState,
                steps: [RitualStep], results: [StepResult], currentIndex: Int, shortened: Bool,
                handoffNote: String?, startedAt: Date, updatedAt: Date, endedAt: Date?) {
        self.id = id
        self.planID = planID
        self.revision = revision
        self.opportunityID = opportunityID
        self.state = state
        self.steps = steps
        self.results = results
        self.currentIndex = currentIndex
        self.shortened = shortened
        self.handoffNote = handoffNote
        self.startedAt = startedAt
        self.updatedAt = updatedAt
        self.endedAt = endedAt
    }

    public static func start(id: String, plan: Plan, opportunityID: String, at date: Date) -> Self? {
        let steps = plan.content.steps
        guard plan.kind == .ritual, !steps.isEmpty else { return nil }
        return Self(id: id, planID: plan.id, revision: plan.revision, opportunityID: opportunityID,
                    state: .running, steps: steps, results: [],
                    currentIndex: 0, shortened: false, handoffNote: nil, startedAt: date,
                    updatedAt: date, endedAt: nil)
    }

    public func completingStep(at date: Date) -> Self { recording(.completed, at: date) }

    public func skippingStep(at date: Date) -> Self { recording(.skipped, at: date) }

    private func recording(_ disposition: StepResult.Disposition, at date: Date) -> Self {
        guard state == .running, let step = currentStep else { return self }
        var run = self
        run.results.append(StepResult(stepID: step.id, disposition: disposition, recordedAt: date))
        run.currentIndex += 1
        run.selectRemainingStep(at: date)
        return run
    }

    public func pausing(at date: Date) -> Self {
        guard state == .running else { return self }
        var run = self
        run.state = .paused
        run.updatedAt = date
        return run
    }

    public func resuming(at date: Date) -> Self {
        guard state == .paused else { return self }
        var run = self
        run.state = .running
        run.updatedAt = date
        return run
    }

    public func shortening(at date: Date) -> Self {
        guard state == .running || state == .paused, !shortened else { return self }
        var run = self
        run.shortened = true
        run.selectRemainingStep(at: date)
        return run
    }

    // 写しと実際の操作履歴は残し、短縮で対象外になった手順は位置だけ進める。
    private mutating func selectRemainingStep(at date: Date) {
        while shortened, steps.indices.contains(currentIndex), !steps[currentIndex].essential {
            currentIndex += 1
        }
        updatedAt = date
        if currentIndex == steps.count {
            state = .finished
            endedAt = date
        }
    }

    public func abandoning(at date: Date, handoffNote: String? = nil) -> Self {
        guard state == .running || state == .paused else { return self }
        var run = self
        run.state = .abandoned
        run.handoffNote = handoffNote
        run.updatedAt = date
        run.endedAt = date
        return run
    }
}
