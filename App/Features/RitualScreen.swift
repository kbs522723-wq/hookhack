import SwiftUI
import UIKit
import HookHackCore

struct RitualScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let planID: String
    let requestedRunID: String?
    @State private var loaded = false
    @State private var runID: String?
    @State private var handoff: String?
    @State private var failure: String?
    @State private var retry = 0
    @State private var busy = false
    @State private var error: String?
    @State private var scratch = false
    @State private var completion: RitualCompletion?
    @State private var finished = false
    @State private var lastStep: RitualRun?

    var body: some View {
        let active = model.data?.ongoingRuns.first { run in
            if let id = runID ?? requestedRunID { return run.id == id }
            return run.planID == planID
        }
        let run = active ?? (finished || busy ? lastStep : nil)
        ScreenState(key: "ritual", ready: loaded || active != nil, failure: failure, retry: { retry += 1 }, empty: run == nil) {
            if let run {
                RitualStepView(run: run, handoff: handoff, act: { act($0, on: run) },
                               scratch: { scratch = true }, busy: busy || finished || !loaded)
            }
        } placeholder: {
            let plan = model.data?.plan(planID) ?? Fixture.plans.first { $0.kind == .ritual }
            if let run = active ?? plan.flatMap({ RitualRun.start(id: "skeleton", plan: $0, opportunityID: "", at: model.now) }) {
                RitualStepView(run: run, handoff: nil, act: { _ in }, scratch: {}, busy: false)
            }
        } emptyView: {
            PageColumn { EmptyMessage(title: "実行できる手順がありません").accessibilityIdentifier("ritual.empty") }
        }
        .navigationTitle(model.data?.plan(planID)?.content.title ?? "儀式")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { SheetClose(id: "ritual.close") }
        .task(id: [model.data == nil ? 0 : 1, retry]) { await load() }
        .sheet(isPresented: $scratch) {
            NavigationStack { ScratchNotesScreen(runID: runID) }
        }
        .sheet(item: $completion, onDismiss: { dismiss() }) { item in
            NavigationStack {
                RecordScreen(planID: planID, record: item.record, canChoose: false, fromHistory: true,
                             completedRunID: item.id)
            }
        }
        .operationAlert($error)
    }

    private func load() async {
        guard model.data != nil, let db = model.store, !model.settings.hold else { return }
        // まだ始めていない儀式は、ここで開始を書き込む。終わるまで iOS に待ってもらう。
        let grace = BackgroundGrace("hook.openRitual")
        defer { grace.end() }
        failure = nil
        do {
            if let run = try await db.openRitual(planID: planID, runID: runID ?? requestedRunID, at: model.now) {
                try Task.checkCancellation()
                runID = run.id
                model.settings.presentedRitualID = run.id
                if run.results.isEmpty {
                    handoff = try await db.previousHandoff(for: planID, before: run.startedAt)
                }
                await model.reload(openingRitual: run.id)
            }
            try Task.checkCancellation()
            loaded = true
        } catch {
            if !Task.isCancelled { failure = error.localizedDescription }
        }
    }

    private func act(_ action: RitualAction, on run: RitualRun) {
        guard !busy, !finished else { return }
        busy = true
        lastStep = run
        Task {
            defer { busy = false }
            do {
                var end: RitualCompletion?
                let done = try await model.write("ritual.\(run.id)") { db, now in
                    end = try await db.advanceRitual(run, action: action, at: now)
                }
                guard done else { return }
                if let end {
                    finished = true
                    lastStep = end.run
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    completion = end
                } else if action == .abandon {
                    dismiss()
                } else if let next = model.data?.ongoingRuns.first(where: { $0.id == run.id }),
                          next.currentIndex != run.currentIndex {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                }
            } catch {
                await model.reload()
                self.error = error.localizedDescription
            }
        }
    }
}
