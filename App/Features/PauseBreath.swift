import SwiftUI

struct PauseBreath: View {
    @Environment(\.hookReduceMotion) private var reduced
    @Environment(\.redactionReasons) private var redaction
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var start = Date()
    @State private var ended = false
    @State private var skipped = false
    var skipID = "pause.skip"
    var onFinish: () -> Void = {}

    var body: some View {
        VStack(spacing: Space.tiny) {
            if !skipped {
                Group {
                    if reduced {
                        if ended || !redaction.isEmpty {
                            countdown(ended ? 8 : 0)
                        } else {
                            TimelineView(.periodic(from: start, by: 0.25)) { tick in
                                countdown(min(8, max(0, tick.date.timeIntervalSince(start))))
                            }
                        }
                    } else if ended || !redaction.isEmpty {
                        frameShape.scaleEffect(0.64)
                    } else {
                        frameShape.phaseAnimator([false, true]) { shape, expanded in
                            shape.scaleEffect(expanded ? 1 : 0.64)
                        } animation: { _ in .easeInOut(duration: 4) }
                    }
                }
                .frame(maxWidth: 200, minHeight: 108)
                .skeletonInk()
                Button {
                    skipped = true
                    onFinish()
                } label: {
                    Text("飛ばす").frame(minWidth: Space.hit, minHeight: Space.hit).contentShape(Rectangle())
                }
                    .font(.subheadline).opacity(ended ? 0 : 1)
                    .accessibilityHidden(ended).allowsHitTesting(!ended)
                    .skeletonInk().accessibilityIdentifier(skipID)
            }
        }
        .task {
            guard redaction.isEmpty else { return }
            start = .now
            do { try await Task.sleep(for: .seconds(8)) } catch { return }
            ended = true
            if !skipped { onFinish() }
        }
    }

    private func countdown(_ elapsed: TimeInterval) -> some View {
        VStack(spacing: Space.small) {
            ProgressView(value: elapsed, total: 8).progressViewStyle(.linear).tint(Ink.accent)
            Text("残り\(8 - Int(elapsed))秒").monospacedDigit()
        }
        .accessibilityIdentifier("pause.countdown")
    }

    private var frameShape: some View {
        RoundedRectangle(cornerRadius: Radius.card)
            .strokeBorder(Ink.sub(contrast), lineWidth: 1.5)
            .frame(width: 156, height: 104)
            .accessibilityHidden(true)
    }
}
