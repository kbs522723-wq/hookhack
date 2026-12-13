import ActivityKit
import Foundation
import HookHackCore
import OSLog

@MainActor
final class RitualActivities {
    private var pending: StoreSnapshot?
    private var starts = Set<String>()
    private var task: Task<Void, Never>?

    /// Live Activity へ渡す1件ぶんの更新。actor をまたいで渡せる値だけを持つ。
    private struct Update: Sendable {
        let runID: String
        let planName: String
        let state: RitualAttributes.ContentState
        let mayStart: Bool
    }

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
            let showName = HookEnvironment.defaults.bool(forKey: HookEnvironment.lockTitleKey)
            var updates: [Update] = []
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
                    paused: run.state == .paused, showName: showName)
                updates.append(Update(runID: run.id, planName: plan.content.title, state: state,
                                      mayStart: requested.contains(run.id)))
            }
            let keep = Set(snapshot.ongoingRuns.map(\.id))
            let batch = updates
            // Activity は actor をまたいで渡せない。MainActor の外で取り出し、その場で使い切る。
            await Task.detached {
                for activity in Activity<RitualAttributes>.activities where !keep.contains(activity.attributes.runID) {
                    await activity.end(nil, dismissalPolicy: .immediate)
                }
                for item in batch {
                    let content = ActivityContent(state: item.state, staleDate: nil)
                    if let activity = Activity<RitualAttributes>.activities.first(where: { $0.attributes.runID == item.runID }) {
                        if activity.content.state != item.state { await activity.update(content) }
                    } else if item.mayStart {
                        do {
                            _ = try Activity.request(
                                attributes: RitualAttributes(runID: item.runID, planName: item.planName),
                                content: content, pushType: nil)
                        } catch {
                            Logger(subsystem: "HookHack", category: "Ritual")
                                .error("Live Activity を開始できませんでした: \(error.localizedDescription, privacy: .private)")
                        }
                    }
                }
            }.value
        }
        task = nil
    }
}
