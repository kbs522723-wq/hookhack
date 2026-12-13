import SwiftUI
import UIKit
import HookHackCore

extension EnvironmentValues {
    @Entry var skeletonPhase: Double? = nil
    /// 行の入場を始めてよいか。骨格の下で組み立てている間は false。
    @Entry var rowsRevealed: Bool = true
}

private struct SkeletonInk: ViewModifier {
    @Environment(\.skeletonPhase) private var phase
    func body(content: Content) -> some View {
        if phase != nil {
            // 骨格は、要素の枠をそのまま角丸の面で覆う。動かない。光の帯は画面全体に1枚だけ重ねる。
            content.hidden().overlay {
                Ink.mutedSurface
                    .clipShape(.rect(cornerRadius: Radius.choice))
                    .allowsHitTesting(false)
            }
        } else {
            content
        }
    }
}

/// 骨格の上を左上から右下へ流れる光の帯。
/// 白い面の上では見えず、骨格の上を通るときだけ明るく見える。
/// 位置は1つの繰り返しアニメーションで動かし、画面を毎コマ作り直さない。
private struct SkeletonBand: View {
    let fixedPhase: Double?
    let reduced: Bool
    @State private var moving = false

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let start = -width * 0.6
            let end = width * 1.15
            let x = fixedPhase.map { start + (end - start) * CGFloat($0) } ?? (moving ? end : start)
            LinearGradient(colors: [Ink.paper.opacity(0), Ink.paper.opacity(0.8), Ink.paper.opacity(0)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
                .frame(width: width * 0.45)
                .offset(x: x)
                .frame(width: width, height: proxy.size.height, alignment: .leading)
                .clipped()
        }
        .opacity(reduced ? 0 : 1)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            guard fixedPhase == nil, !reduced else { return }
            withAnimation(.linear(duration: Motion.shimmer).repeatForever(autoreverses: false)) {
                moving = true
            }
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
        let revealed = !showSkeleton
        ZStack {
            Backdrop()
            // 中身は、読み込めた時点で骨格の下に組み立てておく（見えない状態）。
            // 骨格を消してから組み立て始めると、その間が空白になる。
            if loaded, !model.settings.hold {
                Group {
                    if let problem {
                        PageColumn {
                            EmptyMessage(title: "読み込めませんでした", symbol: "exclamationmark.triangle")
                            Text(problem).font(.footnote)
                            Button("読み直す") {
                                if model.loadError != nil { model.requestRetry() } else { retry?() }
                            }
                            .buttonStyle(HookButton()).accessibilityIdentifier("error.retry")
                        }
                    } else if empty {
                        emptyView()
                    } else {
                        content()
                    }
                }
                .environment(\.rowsRevealed, revealed)
                .opacity(revealed ? 1 : 0)
                .allowsHitTesting(revealed)
                .accessibilityHidden(!revealed)
                .zIndex(1)
            }
            if showSkeleton {
                placeholder()
                    .redacted(reason: .placeholder)
                    .foregroundStyle(Ink.mutedSurface)
                    .tint(Ink.mutedSurface)
                    .environment(\.skeletonPhase, 0)
                    .overlay { SkeletonBand(fixedPhase: model.settings.phase, reduced: reduced) }
                    .allowsHitTesting(false)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("読み込み中")
                .accessibilityIdentifier("skeleton.\(key)")
                .onAppear {
                    if UIAccessibility.isVoiceOverRunning {
                        UIAccessibility.post(notification: .announcement, argument: "読み込み中")
                    }
                }
                // 骨格は中身の上に重ねてあり、中身が現れるのと同時に薄れる。
                .zIndex(2)
                .transition(.asymmetric(insertion: .identity, removal: .opacity))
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
