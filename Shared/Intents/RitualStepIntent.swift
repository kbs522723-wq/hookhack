import AppIntents
#if !HOOK_WIDGET_EXTENSION
import AlarmKit
#endif
import Foundation
import HookHackCore
import HookHackStore

struct RitualStepIntent: LiveActivityIntent {
    nonisolated static let title: LocalizedStringResource = "儀式の手順を進める"
    nonisolated static let isDiscoverable = false

    @Parameter(title: "実行ID") var runID: String
    @Parameter(title: "操作") var action: String
    @Parameter(title: "手順の位置") var currentIndex: Int
    @Parameter(title: "記録済みの手順数") var resultCount: Int
    @Parameter(title: "実行状態") var state: String
    @Parameter(title: "進行の更新時刻") var version: String

    nonisolated init() {}

    init(runID: String, action: RitualStepAction, progress: RitualStepProgress) {
        self.runID = runID
        self.action = action.rawValue
        currentIndex = progress.currentIndex
        resultCount = progress.resultCount
        state = progress.state.rawValue
        version = progress.version
    }

    func perform() async throws -> some IntentResult {
        guard let stepAction = RitualStepAction(rawValue: action),
              let runState = RitualRunState(rawValue: state) else { throw HookActionError.unavailable }
        let progress = RitualStepProgress(currentIndex: currentIndex, resultCount: resultCount,
                                          state: runState, version: version)
        let db = try HookEnvironment.openStore()
        let run = try await db.advanceRitual(runID: runID, showing: progress, action: stepAction, at: .now)
        // 古い再開ボタンで、その後の別の休憩の知らせを取り消さない。
        if run?.state != .paused && (stepAction == .resume || stepAction == .complete || run?.currentStep == nil) {
            BreakReminder.cancel([RitualBreak.identifier(for: runID)])
            #if HOOK_WIDGET_EXTENSION
            await BreakReminder.alarms?.cancel(for: runID)
            #else
            // アプリが閉じた状態から呼ばれ、まだ本体の処理が登録されていないときも、このアラームは消す。
            if let alarms = BreakReminder.alarms {
                await alarms.cancel(for: runID)
            } else {
                try? AlarmManager.shared.cancel(id: RitualBreak.alarmID(for: runID))
            }
            #endif
        }
        #if !HOOK_WIDGET_EXTENSION
        // LiveActivityIntent は本体のプロセスで実行される。更新を待つ間に画面で進んだ分も反映する。
        var content = RitualAttributes.contentState(for: run)
        while await RitualActivities.updateExisting(runID: runID, state: content) {
            guard content != nil else { break }
            let latest = try await db.ritualRun(id: runID)
            let current = RitualAttributes.contentState(for: latest)
            guard current != content else { break }
            content = current
        }
        #endif
        return .result()
    }
}
