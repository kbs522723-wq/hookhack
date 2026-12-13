import ActivityKit
import SwiftUI
import WidgetKit

struct RitualActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RitualAttributes.self) { context in
            let state = context.state
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(state.showName ? context.attributes.planName : "儀式").font(.subheadline)
                    Spacer()
                    Text("\(state.index) / \(state.total)").font(.subheadline)
                }
                Text(state.step).font(.headline).lineLimit(2)
                HStack {
                    if state.paused { Label("休止中", systemImage: "pause") }
                    Countdown(state: state)
                }
                .font(.caption)
            }
            .foregroundStyle(Ink.ink)
            .padding()
            .activityBackgroundTint(Ink.canvas)
            .activitySystemActionForegroundColor(Ink.accent)
        } dynamicIsland: { context in
            let state = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Text(context.attributes.planName).lineLimit(1).privacySensitive()
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text("\(state.index) / \(state.total)")
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        Text(state.step).lineLimit(2)
                        Spacer()
                        if state.paused { Image(systemName: "pause") }
                        Countdown(state: state)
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
