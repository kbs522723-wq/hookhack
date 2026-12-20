import Foundation

public enum RitualStepAction: String, Sendable {
    case complete, skip, pause, resume

    public func applying(to run: RitualRun, at date: Date) -> RitualRun {
        switch self {
        case .complete: run.completingStep(at: date)
        case .skip: run.skippingStep(at: date)
        case .pause: run.pausing(at: date)
        case .resume: run.resuming(at: date)
        }
    }

    public func applyingFromActivity(to run: RitualRun, showing progress: RitualStepProgress, at date: Date) -> RitualRun {
        guard run.currentStep != nil, run.stepProgress == progress else { return run }
        // 表示後に短縮版へ切り替わった場合も、最後の記録はアプリに残す。
        if (self == .complete || self == .skip) && run.remainingStepCount == 1 { return run }
        return applying(to: run, at: date)
    }
}

public struct RitualStepProgress: Codable, Hashable, Sendable {
    public let currentIndex: Int
    public let resultCount: Int
    public let state: RitualRunState
    public let version: String

    public init(currentIndex: Int, resultCount: Int, state: RitualRunState, version: String) {
        self.currentIndex = currentIndex
        self.resultCount = resultCount
        self.state = state
        self.version = version
    }
}

extension RitualRun {
    public var stepProgress: RitualStepProgress {
        // 同じ手順で休止と再開を繰り返せるように、更新時刻を丸めずに区別する。
        RitualStepProgress(currentIndex: currentIndex, resultCount: results.count, state: state,
                           version: String(updatedAt.timeIntervalSinceReferenceDate.bitPattern, radix: 16))
    }

    public var remainingStepCount: Int {
        guard currentStep != nil else { return 0 }
        return steps.dropFirst(currentIndex).filter { !shortened || $0.essential }.count
    }
}

/// ロック画面と Dynamic Island に渡す値。メモや一手の本文は含めない。
public struct RitualActivityState: Codable, Hashable, Sendable {
    public let progress: RitualStepProgress
    public let step: String
    public let total: Int
    public let endsAt: Date?
    public let pausedSeconds: Int?
    public let showName: Bool

    public var index: Int { progress.resultCount + 1 }
    public var paused: Bool { progress.state == .paused }
    public var isLastStep: Bool { index == total }

    public init?(run: RitualRun, showName: Bool) {
        guard let current = run.currentStep else { return nil }
        progress = run.stepProgress
        step = current.title
        total = run.results.count + run.remainingStepCount
        self.showName = showName
        let elapsed = run.stepElapsed(at: run.updatedAt)
        endsAt = run.state == .running ? current.seconds.map {
            run.updatedAt.addingTimeInterval(max(0, Double($0) - elapsed))
        } : nil
        pausedSeconds = run.state == .paused ? current.seconds.map {
            elapsed < Double($0) ? $0 - Int(elapsed) : 0
        } : nil
    }
}
