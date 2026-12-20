import ActivityKit
import Foundation
import HookHackCore

nonisolated struct RitualAttributes: ActivityAttributes {
    typealias ContentState = RitualActivityState

    let runID: String
    let planName: String

    static func contentState(for run: RitualRun?) -> ContentState? {
        guard let run else { return nil }
        return ContentState(run: run, showName: HookEnvironment.defaults.bool(forKey: HookEnvironment.lockTitleKey))
    }
}
