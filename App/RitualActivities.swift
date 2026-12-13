import ActivityKit
import Foundation
import HookHackCore
import OSLog

@MainActor
final class RitualActivities {
    private var pending: StoreSnapshot?
    private var starts = Set<String>()
    private var task: Task<Void, Never>?

    func refresh(_ snapshot: StoreSnapshot, opening runID: String? = nil) async {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        pending = snapshot
        if let runID { starts.insert(runID) }
        if let task { return await task.value }
        let work = Task { await drain() }
        task = work
        await work.value
    }

    private func drain() async {
        while let snapshot = pending {
            let requested = starts
            pending = nil
            starts.removeAll()
            let live = Activity<RitualAttributes>.activities
            for activity in live where !snapshot.ongoingRuns.contains(where: { $0.id == activity.attributes.runID }) {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
            for run in snapshot.ongoingRuns {
                guard let plan = snapshot.plan(run.planID), let step = run.currentStep else { continue }
                let remaining = run.steps.dropFirst(run.currentIndex).filter { !run.shortened || $0.essential }.count
                let carried = StepClock(run: run, stored: snapshot.elapsedByRun[run.id]).elapsed(at: run.updatedAt)
                let seconds = step.seconds.map { max(0, Double($0) - carried) }
                let pausedSeconds = step.seconds.map { carried < Double($0) ? $0 - Int(carried) : 0 }
                let state = RitualAttributes.ContentState(step: step.title, index: run.results.count + 1,
                    total: run.results.count + remaining,
                    endsAt: run.state == .running ? seconds.map { run.updatedAt.addingTimeInterval($0) } : nil,
                    pausedSeconds: run.state == .paused ? pausedSeconds : nil,
                    paused: run.state == .paused, showName: HookEnvironment.defaults.bool(forKey: HookEnvironment.lockTitleKey))
                let content = ActivityContent(state: state, staleDate: nil)
                if let activity = live.first(where: { $0.attributes.runID == run.id }) {
                    if activity.content.state != state { await activity.update(content) }
                } else if requested.contains(run.id) {
                    do {
                        _ = try Activity.request(attributes: RitualAttributes(runID: run.id, planName: plan.content.title),
                                                 content: content, pushType: nil)
                    } catch {
                        Logger(subsystem: "HookHack", category: "Ritual").error("Live Activity を開始できませんでした: \(error.localizedDescription, privacy: .private)")
                    }
                }
            }
        }
        task = nil
    }
}
