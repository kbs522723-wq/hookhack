import ActivityKit
import AppIntents
import Foundation
import HookHackCore
import SwiftUI
import WidgetKit

struct RitualActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RitualAttributes.self) { context in
            let state = context.state
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(state.showName ? context.attributes.planName : "儀式")
                        .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    if state.paused { Label("休止中", systemImage: "pause") }
                    Countdown(state: state).frame(maxWidth: 64, alignment: .trailing)
                    Text("\(state.index) / \(state.total)")
                }
                .font(.subheadline)
                Text(state.step).font(.headline).lineLimit(2)
                StepButtons(runID: context.attributes.runID, state: state)
            }
            .foregroundStyle(Ink.ink)
            .padding(.horizontal)
            .padding(.vertical, 12)
            .activityBackgroundTint(Ink.canvas)
            .activitySystemActionForegroundColor(Ink.accent)
        } dynamicIsland: { context in
            let state = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Text(state.showName ? context.attributes.planName : "儀式").lineLimit(1).privacySensitive()
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text("\(state.index) / \(state.total)")
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 6) {
                        HStack {
                            Text(state.step).lineLimit(2)
                            Spacer()
                            if state.paused { Image(systemName: "pause") }
                            Countdown(state: state).frame(maxWidth: 64, alignment: .trailing)
                        }
                        StepButtons(runID: context.attributes.runID, state: state)
                    }
                }
            } compactLeading: {
                Image(systemName: state.paused ? "pause" : "list.number")
            } compactTrailing: {
                if state.endsAt != nil || state.pausedSeconds != nil {
                    Countdown(state: state).frame(maxWidth: 52)
                } else {
                    Text("\(state.index)/\(state.total)")
                }
            } minimal: {
                Text("\(state.index)")
                    .accessibilityLabel("手順\(state.index)、全\(state.total)手順")
            }
        }
    }
}

private struct StepButtons: View {
    let runID: String
    let state: RitualAttributes.ContentState

    var body: some View {
        HStack(spacing: 8) {
            if state.isLastStep {
                Text("最後の手順はアプリで終える").font(.subheadline).lineLimit(2)
                Spacer(minLength: 0)
            }
            if state.paused {
                button("再開", .resume)
            } else {
                if !state.isLastStep {
                    button("完了", .complete)
                    button("省略", .skip)
                }
                button("休止", .pause)
            }
        }
    }

    private func button(_ title: LocalizedStringKey, _ action: RitualStepAction) -> some View {
        let primary = action == .complete || action == .resume
        return Button(intent: RitualStepIntent(runID: runID, action: action, progress: state.progress)) {
            Text(title)
                .font(.subheadline.bold()).lineLimit(1)
                .padding(.horizontal, 8)
                .frame(minWidth: 44, maxWidth: state.isLastStep ? nil : .infinity, minHeight: 44)
                .foregroundStyle(primary ? Ink.paper : Ink.ink)
                .background(primary ? Ink.accent : Ink.mutedSurface, in: RoundedRectangle(cornerRadius: 12))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
    }
}

private struct Countdown: View {
    let state: RitualAttributes.ContentState

    var body: some View {
        if let end = state.endsAt {
            Text(timerInterval: min(Date.now, end)...end, countsDown: true, showsHours: false)
        } else if let seconds = state.pausedSeconds {
            Text(verbatim: String(format: "%d:%02d", seconds / 60, seconds % 60))
        }
    }
}
