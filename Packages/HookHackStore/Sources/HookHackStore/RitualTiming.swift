import Foundation
import HookHackCore

struct StoredStepResults: Codable {
    let steps: [StepResult]
    let elapsed: TimeInterval?
    let returnNote: String?

    init(steps: [StepResult], elapsed: TimeInterval?, returnNote: String? = nil) {
        self.steps = steps
        self.elapsed = elapsed
        self.returnNote = RitualRun.oneLine(returnNote)
    }

    init(from decoder: Decoder) throws {
        // 初版の results は手順の配列だけを持つ。
        if var array = try? decoder.unkeyedContainer() {
            var steps: [StepResult] = []
            while !array.isAtEnd { steps.append(try array.decode(StepResult.self)) }
            self.init(steps: steps, elapsed: nil)
        } else {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            let elapsed = try fields.decodeIfPresent(Double.self, forKey: .elapsed)
            guard elapsed.map({ $0.isFinite && $0 >= 0 }) ?? true else {
                throw HookStoreError("経過時間が不正です")
            }
            self.init(steps: try fields.decode([StepResult].self, forKey: .steps), elapsed: elapsed,
                      returnNote: try fields.decodeIfPresent(String.self, forKey: .returnNote))
        }
    }
}

extension HookStore {
    public func elapsedAtUpdate(for runID: String) throws -> TimeInterval? {
        let row = try db.rows("SELECT results FROM ritual_run WHERE id = ?", [.text(runID)]).first
        return try row?.json("results", as: StoredStepResults.self).elapsed
    }

    public func migrateElapsed(_ elapsed: TimeInterval, for run: RitualRun) throws {
        guard run.currentStep?.seconds != nil, elapsed.isFinite, elapsed >= 0 else { return }
        try db.transaction(write: true) {
            guard try required(RitualRun.self, id: run.id) == run,
                  try elapsedAtUpdate(for: run.id) == nil else { return }
            try writeElapsed(elapsed, for: run)
        }
    }

    func writeElapsed(_ elapsed: TimeInterval, for run: RitualRun) throws {
        try db.execute("UPDATE ritual_run SET results = ? WHERE id = ?",
                       [try .json(StoredStepResults(steps: run.results, elapsed: elapsed, returnNote: run.returnNote)),
                        .text(run.id)])
    }
}
