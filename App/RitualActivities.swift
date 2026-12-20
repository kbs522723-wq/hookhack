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

    // Activity を actor 間で渡さず、対象の実行だけを更新する。Intent からは新規に開始しない。
    @concurrent nonisolated static func updateExisting(runID: String, state: RitualAttributes.ContentState?) async -> Bool {
        let activities = Activity<RitualAttributes>.activities.filter { $0.attributes.runID == runID }
        for activity in activities {
            if let state {
                if activity.content.state != state {
                    await activity.update(ActivityContent(state: state, staleDate: nil))
                }
            } else {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
        return !activities.isEmpty
    }

    private func drain() async {
        while let snapshot = pending {
            let requested = starts
            pending = nil
            starts.removeAll()
            var updates: [Update] = []
            for run in snapshot.ongoingRuns {
                guard let plan = snapshot.plan(run.planID), let state = RitualAttributes.contentState(for: run) else { continue }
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
                    let found = await Self.updateExisting(runID: item.runID, state: item.state)
                    if !found && item.mayStart {
                        do {
                            _ = try Activity.request(
                                attributes: RitualAttributes(runID: item.runID, planName: item.planName),
                                content: ActivityContent(state: item.state, staleDate: nil), pushType: nil)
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
