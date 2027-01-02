import Foundation
import SwiftUI
import HookHackCore

struct RitualStepView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.hookReduceMotion) private var reduced
    @Environment(\.colorSchemeContrast) private var contrast
    @AccessibilityFocusState private var focusedIndex: Int?
    let run: RitualRun
    let handoff: String?
    @Binding var returnNote: String
    let breakReminder: BreakReminder
    let alarmFallback: Bool
    let act: (RitualAction) -> Void
    let scratch: () -> Void
    let busy: Bool

    var body: some View {
        GeometryReader { area in
            ScrollView {
                VStack(spacing: Space.gap) {
                    progress
                    Spacer(minLength: Space.section)
                    VStack(spacing: Space.pad) {
                        stepPrompt
                        if let step = run.currentStep {
                            Text(step.title)
                                .font(.largeTitle.weight(.semibold)).multilineTextAlignment(.center)
                                .accessibilityAddTraits(.isHeader).accessibilityFocused($focusedIndex, equals: run.currentIndex)
                                .skeletonInk().accessibilityIdentifier("ritual.step")
                                .id(run.currentIndex).transition(stepTransition)
                            if let seconds = step.seconds {
                                RitualCountdown(run: run, seconds: seconds, fixedDate: model.settings.fixedDate)
                            }
                        } else if run.state == .finished {
                            Label("手順を終えました", systemImage: "checkmark").font(.title2.weight(.semibold))
                        }
                        if run.state == .paused {
                            Label("休止中", systemImage: "pause").skeletonInk().accessibilityIdentifier("ritual.paused")
                            HookField(title: "戻る一手", text: $returnNote, id: "ritual.returnNote")
                                .submitLabel(.done)
                                .onSubmit { act(.saveNote) }
                                .disabled(busy)
                            BreakChoices(reminder: breakReminder, alarmFallback: alarmFallback, act: act)
                                .defaultAppStorage(HookPreferences.defaults(model.settings))
                                .disabled(busy)
                        }
                    }
                    Spacer(minLength: Space.section)
                    RitualControls(run: run, returnNote: returnNote, act: act, scratch: scratch)
                        .disabled(busy)
                }
                .frame(minHeight: max(0, area.size.height - 2 * Space.page))
                .padding(Space.page)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .accessibilityIdentifier("ritual.scroll")
        }
        .animation(reduced ? Motion.fade : Motion.quiet, value: run.currentIndex)
        .onChange(of: run.currentIndex) { _, index in focusedIndex = index }
    }

    @ViewBuilder private var stepPrompt: some View {
        if let prompt = run.savingReturnNote(returnNote).stepPrompt(previousHandoff: handoff) {
            switch prompt {
            case let .returning(note):
                Text(note).font(.largeTitle.weight(.semibold)).multilineTextAlignment(.center)
                    .foregroundStyle(Ink.accent).skeletonInk().accessibilityIdentifier("ritual.returnAction")
            case let .previous(note):
                VStack(spacing: Space.tiny) {
                    Text("次の最初の一手").font(.subheadline)
                    Text(note).font(.headline).accessibilityIdentifier("ritual.handoff")
                }
                .foregroundStyle(Ink.sub(contrast)).skeletonInk()
            }
        }
    }

    private var stepTransition: AnyTransition {
        if reduced { return .opacity }
        return .asymmetric(insertion: .offset(x: 24).combined(with: .opacity),
                           removal: .offset(x: -24).combined(with: .opacity))
    }

    private var progress: some View {
        let total = run.results.count + run.remainingStepCount
        let label = "\(min(total, run.results.count + 1)) / \(total)"
        return VStack(alignment: .leading, spacing: Space.small) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    Text(label).monospacedDigit().skeletonInk()
                    Spacer()
                    shortenedLabel
                }
                VStack(alignment: .leading, spacing: Space.tiny) {
                    Text(label).monospacedDigit().skeletonInk()
                    shortenedLabel
                }
            }
            .font(.subheadline).foregroundStyle(Ink.sub(contrast))
            ProgressView(value: Double(run.results.count), total: Double(max(1, total)))
                .progressViewStyle(.linear).tint(Ink.accent)
                .accessibilityLabel("手順の進み具合").accessibilityValue(label)
                .accessibilityIdentifier("ritual.progress")
        }
    }

    @ViewBuilder private var shortenedLabel: some View {
        if run.shortened { Text("短縮版").skeletonInk().accessibilityIdentifier("ritual.shortened") }
    }
}

private struct BreakChoices: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scene
    @Environment(\.colorSchemeContrast) private var contrast
    @AppStorage(HookPreferences.breakAlarmKey) private var useAlarm = false
    @State private var requesting = false
    @State private var alarmDenied = false
    let reminder: BreakReminder
    let alarmFallback: Bool
    let act: (RitualAction) -> Void

    var body: some View {
        VStack(spacing: Space.small) {
            Text("休憩の知らせ").font(.headline).skeletonInk()
            VStack(alignment: .leading, spacing: Space.tiny) {
                Toggle("アラームで鳴らす", isOn: Binding(get: { requesting || useAlarm }, set: { chooseAlarm($0) }))
                    .frame(minHeight: Space.hit).skeletonInk()
                    .accessibilityIdentifier("ritual.break.alarm")
                Text("集中モード中や消音時も鳴る")
                    .font(.subheadline).foregroundStyle(Ink.sub(contrast)).skeletonInk()
                if alarmDenied {
                    Text("アラームは許可されていない。iPhoneの設定で変更できる")
                        .font(.subheadline).accessibilityIdentifier("ritual.break.alarmDenied")
                }
            }
            if case let .scheduled(item) = reminder {
                let duration = item.minutes
                let fire = item.fire
                // 開き直した場合も予約時刻を基準にし、分が変わるときだけ更新する。
                let ticks = (0...duration.rawValue).reversed().map { fire.addingTimeInterval(-Double($0 * 60)) }
                TimelineView(.explicit(ticks)) { tick in
                    let remaining = Int(ceil(fire.timeIntervalSince(tick.date) / 60))
                    VStack(spacing: Space.small) {
                        choices(selected: remaining > 0 ? duration : nil)
                        if remaining > 0 {
                            Text(item.useAlarm == true ? "あと\(remaining)分でアラームが鳴る" : "\(remaining)分後に知らせる")
                                .font(.subheadline)
                                .accessibilityIdentifier("ritual.break.scheduled")
                            if alarmFallback {
                                Text("アラームを予約できなかった。通知で知らせる").font(.subheadline)
                                    .accessibilityIdentifier("ritual.break.alarmFallback")
                            }
                        }
                    }
                }
            } else {
                choices(selected: nil)
                if reminder == .denied {
                    Text("通知が許可されていないので知らせない").font(.subheadline)
                }
            }
        }
        .disabled(requesting)
        .task(id: scene) {
            // iPhoneの設定で許可を変えて戻った場合。画面を開くだけでは許可を求めない。
            guard scene == .active, useAlarm || alarmDenied, !requesting else { return }
            let allowed = await model.breakAlarms.isAuthorized()
            guard !Task.isCancelled, !requesting else { return }
            if allowed {
                // 許可を戻したら断りの文だけを消す。アラームで鳴らすかは選び直してもらう。
                alarmDenied = false
            } else if useAlarm {
                useAlarm = false
                alarmDenied = true
            }
        }
    }

    private func chooseAlarm(_ enabled: Bool) {
        alarmDenied = false
        guard enabled else { useAlarm = false; return }
        requesting = true
        Task {
            let allowed = await model.breakAlarms.authorize()
            useAlarm = allowed
            alarmDenied = !allowed
            requesting = false
        }
    }

    private func choices(selected: RitualBreak?) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Space.small) { buttons(selected: selected) }
                .fixedSize(horizontal: true, vertical: false)
            VStack(spacing: Space.small) { buttons(selected: selected) }
        }
    }

    @ViewBuilder private func buttons(selected: RitualBreak?) -> some View {
        Choice(title: "知らせない", selected: selected == nil) { act(.selectBreak(nil, .now, useAlarm: false)) }
            .accessibilityIdentifier("ritual.break.off")
        ForEach(RitualBreak.allCases, id: \.rawValue) { duration in
            Choice(title: "\(duration.rawValue)分", selected: selected == duration) {
                act(.selectBreak(duration, .now, useAlarm: useAlarm))
            }
            .accessibilityIdentifier("ritual.break.\(duration.rawValue)")
        }
    }
}

private struct RitualCountdown: View {
    @Environment(\.hookReduceMotion) private var reduced
    @Environment(\.redactionReasons) private var redaction
    let run: RitualRun
    let seconds: Int
    let fixedDate: Date?
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { tick in
            let duration = max(0, seconds)
            let elapsed = run.stepElapsed(at: fixedDate ?? tick.date)
            let wholeSeconds = Int(exactly: elapsed.rounded(.down)) ?? Int.max
            let remaining = max(0, duration - wholeSeconds)
            let overrun = max(0, wholeSeconds - duration)
            let time = overrun > 0 ? "+" + StepTimeLabel.string(overrun) : StepTimeLabel.string(remaining)
            let spoken = overrun > 0 ? "予定を\(overrun)秒過ぎた" : "残り\(remaining)秒"
            VStack(spacing: Space.small) {
                Text(verbatim: time)
                    .font(.title2).monospacedDigit()
                    .contentTransition(reduced ? .identity : .numericText(countsDown: overrun == 0))
                    .animation(reduced ? nil : Motion.quick, value: time)
                    .accessibilityLabel(Text(verbatim: spoken)).accessibilityIdentifier("ritual.timer")
                if remaining == 0 {
                    Label("時間になりました", systemImage: "bell").font(.subheadline)
                        .accessibilityIdentifier("ritual.timeUp")
                }
            }
            .skeletonInk()
            .sensoryFeedback(.impact(weight: .light), trigger: remaining == 0) { _, expired in
                expired && redaction.isEmpty && run.state == .running
            }
        }
    }
}
