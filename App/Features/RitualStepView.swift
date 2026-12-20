import SwiftUI
import HookHackCore

struct RitualStepView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.hookReduceMotion) private var reduced
    @Environment(\.colorSchemeContrast) private var contrast
    @AccessibilityFocusState private var focusedIndex: Int?
    let run: RitualRun
    let handoff: String?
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
                        if run.results.isEmpty, let handoff {
                            VStack(spacing: Space.tiny) {
                                Text("次の最初の一手").font(.subheadline)
                                Text(handoff).font(.headline).accessibilityIdentifier("ritual.handoff")
                            }
                            .foregroundStyle(Ink.sub(contrast)).skeletonInk()
                        }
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
                        }
                    }
                    Spacer(minLength: Space.section)
                    RitualControls(run: run, act: act, scratch: scratch)
                        .disabled(busy)
                }
                .frame(minHeight: max(0, area.size.height - 2 * Space.page))
                .padding(Space.page)
                .frame(maxWidth: .infinity)
            }
        }
        .animation(reduced ? Motion.fade : Motion.quiet, value: run.currentIndex)
        .onChange(of: run.currentIndex) { _, index in focusedIndex = index }
    }

    private var stepTransition: AnyTransition {
        if reduced { return .opacity }
        return .asymmetric(insertion: .offset(x: 24).combined(with: .opacity),
                           removal: .offset(x: -24).combined(with: .opacity))
    }

    private var progress: some View {
        let remaining = run.steps.dropFirst(run.currentIndex).filter { !run.shortened || $0.essential }.count
        let total = run.results.count + remaining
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
