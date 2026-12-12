import HookHackCore
import SwiftUI

// 経路確認用の仮画面。
// ビルド、ガラスの描画、スクリーンショットの取り出しが CI で通ることを確かめたら消す。

struct ProbeRootView: View {
    var body: some View {
        TabView {
            Tab("今日", systemImage: "sun.max") {
                ProbeView()
            }
            Tab("計画", systemImage: "list.bullet.rectangle") {
                NavigationStack {
                    Text("保存形式の版 \(CoreInfo.schemaVersion)")
                        .navigationTitle("計画")
                }
            }
        }
    }
}

struct ProbeView: View {
    @Namespace private var glassNamespace
    @State private var isExpanded = false
    @State private var count = 0

    private let holdsSkeleton = ProcessInfo.processInfo.arguments.contains("-probeSkeleton")

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    if holdsSkeleton {
                        ProbeSkeleton()
                    } else {
                        loaded
                    }
                }
                .padding(20)
            }
            .background { ProbeBackdrop() }
            .navigationTitle("今日")
        }
    }

    @ViewBuilder
    private var loaded: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("夕食の食器を下げたら")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text("しおりのページを開く")
                .font(.title2.weight(.semibold))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(24)
        .glassEffect(.regular, in: .rect(cornerRadius: 28))

        GlassEffectContainer(spacing: 24) {
            HStack(spacing: 24) {
                Button {
                    withAnimation(.bouncy) {
                        isExpanded.toggle()
                    }
                } label: {
                    Image(systemName: isExpanded ? "xmark" : "plus")
                        .font(.title2)
                        .frame(width: 56, height: 56)
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .circle)
                .glassEffectID("toggle", in: glassNamespace)
                .accessibilityIdentifier("probe.toggle")

                if isExpanded {
                    Image(systemName: "checkmark")
                        .font(.title2)
                        .frame(width: 56, height: 56)
                        .glassEffect(.regular.tint(Color.accentColor.opacity(0.35)), in: .circle)
                        .glassEffectID("check", in: glassNamespace)

                    Image(systemName: "timer")
                        .font(.title2)
                        .frame(width: 56, height: 56)
                        .glassEffect(.regular, in: .circle)
                        .glassEffectID("timer", in: glassNamespace)
                }

                Spacer(minLength: 0)
            }
        }

        Button {
            withAnimation(.snappy) {
                count += 1
            }
        } label: {
            Text("始めた")
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
        }
        .buttonStyle(.glassProminent)
        .accessibilityIdentifier("probe.start")

        Text("記録 \(count)")
            .font(.title3.monospacedDigit())
            .contentTransition(.numericText())
            .accessibilityIdentifier("probe.count")
    }
}

struct ProbeSkeleton: View {
    var body: some View {
        VStack(spacing: 20) {
            RoundedRectangle(cornerRadius: 28)
                .fill(.quaternary)
                .frame(height: 112)
            HStack(spacing: 24) {
                Circle()
                    .fill(.quaternary)
                    .frame(width: 56, height: 56)
                Spacer(minLength: 0)
            }
            RoundedRectangle(cornerRadius: 18)
                .fill(.quaternary)
                .frame(height: 52)
        }
        .modifier(ProbeShimmer())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("読み込み中")
        .accessibilityIdentifier("probe.skeleton")
    }
}

struct ProbeShimmer: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: CGFloat = -1

    func body(content: Content) -> some View {
        content
            .overlay {
                if !reduceMotion {
                    GeometryReader { proxy in
                        LinearGradient(
                            colors: [.white.opacity(0), .white.opacity(0.7), .white.opacity(0)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: proxy.size.width * 0.5)
                        .offset(x: phase * proxy.size.width)
                    }
                    .mask { content }
                    .allowsHitTesting(false)
                }
            }
            .onAppear {
                withAnimation(.linear(duration: 1.3).repeatForever(autoreverses: false)) {
                    phase = 1.5
                }
            }
    }
}

struct ProbeBackdrop: View {
    var body: some View {
        MeshGradient(
            width: 3,
            height: 3,
            points: [
                [0.0, 0.0], [0.5, 0.0], [1.0, 0.0],
                [0.0, 0.5], [0.55, 0.45], [1.0, 0.5],
                [0.0, 1.0], [0.5, 1.0], [1.0, 1.0],
            ],
            colors: [
                paper, mist, paper,
                sand, moss, paper,
                paper, sand, mist,
            ]
        )
        .ignoresSafeArea()
    }

    private var paper: Color { Color(red: 0.980, green: 0.980, blue: 0.969) }
    private var mist: Color { Color(red: 0.878, green: 0.925, blue: 0.898) }
    private var sand: Color { Color(red: 0.949, green: 0.933, blue: 0.890) }
    private var moss: Color { Color(red: 0.741, green: 0.851, blue: 0.796) }
}
