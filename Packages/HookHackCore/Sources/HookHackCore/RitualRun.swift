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
    public let activeSeconds: Double?

    public init(stepID: String, disposition: Disposition, recordedAt: Date, activeSeconds: Double? = nil) {
        self.stepID = stepID
        self.disposition = disposition
        self.recordedAt = recordedAt
        self.activeSeconds = activeSeconds.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
    }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        // 秒数だけが数値として読めない場合も、完了・省略の記録は残す。
        let seconds = try? fields.decodeIfPresent(Double.self, forKey: .activeSeconds)
        self.init(stepID: try fields.decode(String.self, forKey: .stepID),
                  disposition: try fields.decode(Disposition.self, forKey: .disposition),
                  recordedAt: try fields.decode(Date.self, forKey: .recordedAt),
                  activeSeconds: seconds)
    }
}

public struct StepActualTime: Equatable, Sendable {
    public let seconds: Int
    public let sampleCount: Int

    /// 同じ計画の結果を渡す。手順の ID が同じなら版をまたいで集計する。
    public static func medians(for steps: [RitualStep], results: [StepResult]) -> [String: Self] {
        let ids = Set(steps.map(\.id))
        let completed = results.filter {
            ids.contains($0.stepID) && $0.disposition == .completed && $0.activeSeconds != nil
        }
        return Dictionary(grouping: completed, by: \.stepID).compactMapValues { history in
            let values = history.sorted { $0.recordedAt > $1.recordedAt }
                .prefix(5).compactMap(\.activeSeconds).sorted()
            guard values.count >= 3 else { return nil }
            let middle = values.count / 2
            let median = values.count.isMultiple(of: 2)
                ? values[middle - 1] / 2 + values[middle] / 2
                : values[middle]
            guard let seconds = Int(exactly: median.rounded()) else { return nil }
            return Self(seconds: seconds, sampleCount: values.count)
        }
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
    public private(set) var returnNote: String?
    public let startedAt: Date
    public private(set) var updatedAt: Date
    public private(set) var endedAt: Date?
    public private(set) var stepElapsedAtUpdate: TimeInterval?

    public var currentStep: RitualStep? {
        guard state == .running || state == .paused, steps.indices.contains(currentIndex) else { return nil }
        return steps[currentIndex]
    }

    public init(id: String, planID: String, revision: Int, opportunityID: String, state: RitualRunState,
                steps: [RitualStep], results: [StepResult], currentIndex: Int, shortened: Bool,
                handoffNote: String?, startedAt: Date, updatedAt: Date, endedAt: Date?,
                stepElapsedAtUpdate: TimeInterval? = nil, returnNote: String? = nil) {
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
        self.stepElapsedAtUpdate = stepElapsedAtUpdate
        self.returnNote = state == .running || state == .paused ? Self.oneLine(returnNote) : nil
    }

    public static func oneLine(_ text: String?) -> String? {
        guard let text else { return nil }
        let line = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: " ")
        return line.isEmpty ? nil : line
    }

    public func savingReturnNote(_ text: String?) -> Self {
        guard state == .paused else { return self }
        var run = self
        // 旧版では updatedAt から経過時間を求める。メモだけでは時計の基準を動かさない。
        run.returnNote = Self.oneLine(text)
        return run
    }

    public enum StepPrompt: Equatable, Sendable {
        case returning(String), previous(String)
    }

    public func stepPrompt(previousHandoff: String?) -> StepPrompt? {
        guard currentStep != nil else { return nil }
        if let returnNote {
            // 休止中は入力欄にだけ出す。
            return state == .running ? .returning(returnNote) : nil
        }
        guard results.isEmpty, let previous = Self.oneLine(previousHandoff) else { return nil }
        return .previous(previous)
    }

    public static func start(id: String, plan: Plan, opportunityID: String, at date: Date) -> Self? {
        let steps = plan.content.steps
        guard plan.kind == .ritual, !steps.isEmpty else { return nil }
        return Self(id: id, planID: plan.id, revision: plan.revision, opportunityID: opportunityID,
                    state: .running, steps: steps, results: [],
                    currentIndex: 0, shortened: false, handoffNote: nil, startedAt: date,
                    updatedAt: date, endedAt: nil)
    }

    /// 休止を除いた経過時間。画面の時計と手順の記録の両方で使う。
    public func stepElapsed(at date: Date) -> TimeInterval {
        let carried = stepElapsedAtUpdate ?? max(0, updatedAt.timeIntervalSince(results.last?.recordedAt ?? startedAt))
        return carried + (state == .running ? max(0, date.timeIntervalSince(updatedAt)) : 0)
    }

    public func completingStep(at date: Date) -> Self { recording(.completed, at: date) }

    public func skippingStep(at date: Date) -> Self { recording(.skipped, at: date) }

    private func recording(_ disposition: StepResult.Disposition, at date: Date) -> Self {
        guard state == .running, let step = currentStep else { return self }
        var run = self
        run.results.append(StepResult(stepID: step.id, disposition: disposition, recordedAt: date,
                                      activeSeconds: stepElapsed(at: date)))
        run.currentIndex += 1
        run.returnNote = nil
        run.stepElapsedAtUpdate = 0
        run.selectRemainingStep(at: date)
        return run
    }

    public func pausing(at date: Date) -> Self {
        guard state == .running else { return self }
        var run = self
        run.stepElapsedAtUpdate = stepElapsed(at: date)
        run.state = .paused
        run.updatedAt = date
        return run
    }

    public func resuming(at date: Date) -> Self {
        guard state == .paused else { return self }
        var run = self
        run.stepElapsedAtUpdate = stepElapsed(at: date)
        run.state = .running
        run.updatedAt = date
        return run
    }

    public func shortening(at date: Date) -> Self {
        guard state == .running || state == .paused, !shortened else { return self }
        var run = self
        run.shortened = true
        run.selectRemainingStep(at: date)
        if run.currentIndex != currentIndex { run.returnNote = nil }
        if run.currentStep != nil {
            run.stepElapsedAtUpdate = run.currentIndex == currentIndex ? stepElapsed(at: date) : 0
        }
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
            stepElapsedAtUpdate = nil
        }
    }

    public func abandoning(at date: Date, handoffNote: String? = nil) -> Self {
        guard state == .running || state == .paused else { return self }
        var run = self
        run.state = .abandoned
        run.stepElapsedAtUpdate = nil
        run.returnNote = nil
        run.handoffNote = Self.oneLine(handoffNote)
        run.updatedAt = date
        run.endedAt = date
        return run
    }
}
