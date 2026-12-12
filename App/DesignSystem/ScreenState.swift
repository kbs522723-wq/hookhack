import SwiftUI
import UIKit
import HookHackCore

extension EnvironmentValues {
    @Entry var skeletonPhase: Double? = nil
}

private struct SkeletonInk: ViewModifier {
    @Environment(\.skeletonPhase) private var phase
    func body(content: Content) -> some View {
        if let phase {
            content.hidden().overlay {
                GeometryReader { proxy in
                    // 全部品で同じ対角線を使う。各部品の左端から始め直さない。
                    let bounds = proxy.frame(in: .global)
                    let range = proxy.frame(in: .named("skeletonPage"))
                    let span = max(1, proxy.bounds(of: .named("skeletonPage"))?.size.width ?? bounds.width)
                    let position = CGFloat(phase) * (span * 2.6) - span * 0.5 - range.minX - range.minY * 0.3
                    ZStack(alignment: .leading) {
                        Ink.mutedSurface
                        LinearGradient(colors: [.clear, Ink.paper, .clear], startPoint: .topLeading,
                                       endPoint: .bottomTrailing)
                            .frame(width: span * 0.45)
                            .offset(x: position)
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height, alignment: .leading)
                    .mask {
                        // OS の薄い仮表示から輪郭を取り、骨格の色をそのまま通す。
                        Canvas { context, _ in
                            context.addFilter(.alphaThreshold(min: 0.02))
                            if let ink = context.resolveSymbol(id: 0) {
                                context.draw(ink, at: .zero, anchor: .topLeading)
                            }
                        } symbols: {
                            content.redacted(reason: .placeholder)
                                .frame(width: proxy.size.width, height: proxy.size.height)
                                .tag(0)
                        }
                    }
                    .clipShape(.rect(cornerRadius: Radius.choice))
                }
                .allowsHitTesting(false)
            }
        } else {
            content
        }
    }
}

extension View {
    func skeletonInk() -> some View { modifier(SkeletonInk()) }
}

struct ScreenState<Content: View, Placeholder: View, Empty: View>: View {
    @Environment(AppModel.self) private var model
    @Environment(\.hookReduceMotion) private var reduced
    let key: String
    var ready = true
    var failure: String? = nil
    var retry: (() -> Void)? = nil
    var empty = false
    @ViewBuilder var content: () -> Content
    @ViewBuilder var placeholder: () -> Placeholder
    @ViewBuilder var emptyView: () -> Empty
    @State private var openedAt = Date()

    var body: some View {
        let problem = model.loadError ?? failure
        let loaded = model.data != nil && ready || problem != nil
        let showSkeleton = model.settings.hold || !model.presented.contains(key) || !loaded
        ZStack {
            Backdrop()
            if showSkeleton {
                let fixed = model.settings.phase
                TimelineView(.animation(minimumInterval: 1 / 30, paused: reduced || fixed != nil)) { tick in
                    let t = tick.date.timeIntervalSinceReferenceDate / Motion.shimmer
                    placeholder()
                        .redacted(reason: .placeholder)
                        .foregroundStyle(Ink.mutedSurface)
                        .tint(Ink.mutedSurface)
                        .environment(\.skeletonPhase, fixed ?? (reduced ? 0 : t - floor(t)))
                        .coordinateSpace(name: "skeletonPage")
                }
                .allowsHitTesting(false)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("読み込み中")
                .accessibilityIdentifier("skeleton.\(key)")
                .onAppear {
                    if UIAccessibility.isVoiceOverRunning {
                        UIAccessibility.post(notification: .announcement, argument: "読み込み中")
                    }
                }
                .transition(.opacity)
            } else if let problem {
                PageColumn {
                    EmptyMessage(title: "読み込めませんでした", symbol: "exclamationmark.triangle")
                    Text(problem).font(.footnote)
                    Button("読み直す") {
                        if model.loadError != nil { model.requestRetry() } else { retry?() }
                    }
                    .buttonStyle(HookButton()).accessibilityIdentifier("error.retry")
                }
            } else if empty {
                emptyView().transition(.opacity)
            } else {
                content().transition(.opacity)
            }
        }
        .task(id: loaded) {
            guard loaded, !model.settings.hold, !model.presented.contains(key) else { return }
            let now = Date()
            if case let .skeleton(remaining?) = SkeletonPolicy.presentation(
                isFirstOpen: true, openedAt: openedAt, loadedAt: now, now: now
            ) {
                do { try await Task.sleep(for: .seconds(remaining)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            withAnimation(reduced ? Motion.shortReveal : Motion.reveal) { _ = model.presented.insert(key) }
        }
    }
}
