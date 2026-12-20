import Foundation
import SwiftUI
import UIKit
import HookHackCore
import HookHackStore

struct RitualScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scene
    let planID: String
    let requestedRunID: String?
    @State private var loaded = false
    @State private var runID: String?
    @State private var handoff: String?
    @State private var noteDraft: String?
    @State private var breakReminder: BreakReminder = .off
    @State private var alarmFallback = false
    @State private var failure: String?
    @State private var retry = 0
    @State private var busy = false
    @State private var error: String?
    // 脱線メモと終えたあとの記録は、1つのシートで出し分ける。シートの修飾子を重ねると、内側のものが出ないことがある。
    @State private var sheet: RitualSheet?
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
                RitualStepView(run: run, handoff: handoff,
                               returnNote: Binding(get: { noteDraft ?? run.returnNote ?? "" }, set: { noteDraft = $0 }),
                               breakReminder: breakReminder, alarmFallback: alarmFallback, act: { act($0, on: run) },
                               scratch: { sheet = .scratch }, busy: busy || finished || !loaded)
            }
        } placeholder: {
            let plan = model.data?.plan(planID) ?? Fixture.plans.first { $0.kind == .ritual }
            if let run = active ?? plan.flatMap({ RitualRun.start(id: "skeleton", plan: $0, opportunityID: "", at: model.now) }) {
                RitualStepView(run: run, handoff: nil, returnNote: .constant(""), breakReminder: .off,
                               alarmFallback: false, act: { _ in }, scratch: {}, busy: false)
            }
        } emptyView: {
            PageColumn { EmptyMessage(title: "実行できる手順がありません").accessibilityIdentifier("ritual.empty") }
        }
        .navigationTitle(model.data?.plan(planID)?.content.title ?? "儀式")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("閉じる") {
                    if let active, active.state == .paused, noteDraft != nil {
                        act(.saveNote, on: active, closeAfterSave: true)
                    } else {
                        dismiss()
                    }
                }
                .disabled(busy).accessibilityIdentifier("ritual.close")
            }
        }
        .onChange(of: scene) { _, phase in
            // 通知センターを引き下げた間（inactive）にも、そこのライブアクティビティから再開できる。手前を離れたらすぐ保存する。
            if phase != .active, let active, active.state == .paused, noteDraft != nil {
                act(.saveNote, on: active)
            }
        }
        .onChange(of: active?.stepProgress) { old, new in
            // 画面外で再開・移動した手順の下書きを、次の休止に持ち越さない。
            if new?.state != .paused || old?.currentIndex != new?.currentIndex { noteDraft = nil }
        }
        .task(id: active?.state == .paused && scene == .active) {
            guard active?.state == .paused else { breakReminder = .off; alarmFallback = false; return }
            guard scene == .active, let active, !busy else { return }
            let current: BreakReminder
            if let alarm = await model.breakAlarms.current(for: active.id) {
                current = .scheduled(alarm)
            } else if model.settings.seed == nil {
                current = await BreakReminder.current(for: active.id, previous: breakReminder)
            } else {
                current = .off
            }
            guard !Task.isCancelled, !busy else { return }
            breakReminder = current
        }
        .task(id: [model.data == nil ? 0 : 1, retry]) { await load() }
        .sheet(item: $sheet, onDismiss: { if finished { dismiss() } }) { item in
            NavigationStack {
                switch item {
                case .scratch:
                    ScratchNotesScreen(runID: runID)
                case let .completion(end):
                    RecordScreen(planID: planID, record: end.record, canChoose: false, fromHistory: true,
                                 completedRunID: end.id)
                }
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

    private func act(_ action: RitualAction, on run: RitualRun, closeAfterSave: Bool = false) {
        guard !busy, !finished else { return }
        let note = noteDraft ?? run.returnNote
        busy = true
        lastStep = run
        Task {
            defer { busy = false }
            do {
                var end: RitualCompletion?
                let done = try await model.write("ritual.\(run.id)") { db, now in
                    // 下書きと再開・途中終了を一度の更新で保存する。比較には編集前の実行を使う。
                    let next = action.applying(to: run.savingReturnNote(note), at: now)
                    end = try await db.advanceRitual(run, to: next)
                    if case let .selectBreak(duration, selection, useAlarm) = action {
                        try await selectBreak(duration, at: selection, useAlarm: useAlarm, run: next, store: db)
                    } else if next.state != .paused && (run.state == .paused || next.endedAt != nil) {
                        await cancelBreak(for: run.id)
                    }
                }
                guard done else { return }
                noteDraft = nil
                if let end {
                    finished = true
                    lastStep = end.run
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    sheet = .completion(end)
                } else if case .abandon = action {
                    dismiss()
                } else if closeAfterSave {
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

    private func cancelBreak(for runID: String) async {
        breakReminder = .off
        alarmFallback = false
        if model.settings.seed == nil { BreakReminder.cancel([RitualBreak.identifier(for: runID)]) }
        await model.breakAlarms.cancel(for: runID)
    }

    private func selectBreak(_ duration: RitualBreak?, at selection: Date, useAlarm: Bool,
                             run: RitualRun, store: HookStore) async throws {
        guard run.state == .paused, try await store.ritualRun(id: run.id)?.stepProgress == run.stepProgress else { return }
        guard let duration else { await cancelBreak(for: run.id); return }
        try await model.breakAlarms.cancelBeforeReplacing(for: run.id)
        if model.settings.seed == nil { BreakReminder.cancel([RitualBreak.identifier(for: run.id)]) }
        breakReminder = .off
        alarmFallback = false
        if useAlarm {
            let fire = duration.fireDate(from: selection)
            let item = RitualBreak.Reservation(minutes: duration, fire: fire, useAlarm: true)
            guard fire > .now else { return }
            let result = await model.breakAlarms.schedule(item, for: run.id)
            guard result != .cancelled else { return }
            // 許可や予約を待つ間にロック画面から再開し、同じ手順を再び休止することもある。
            guard try await store.ritualRun(id: run.id)?.stepProgress == run.stepProgress, fire > .now else {
                if result == .scheduled { await model.breakAlarms.cancel(for: run.id) }
                return
            }
            if result == .scheduled {
                breakReminder = .scheduled(item)
                return
            }
            alarmFallback = true
        }
        guard model.settings.seed == nil else { return }
        breakReminder = try await BreakReminder.notify(duration, for: run, at: selection, store: store)
    }
}

private enum RitualSheet: Identifiable {
    case scratch
    case completion(RitualCompletion)

    var id: String {
        switch self {
        case .scratch: "scratch"
        case let .completion(end): "completion.\(end.id)"
        }
    }
}
