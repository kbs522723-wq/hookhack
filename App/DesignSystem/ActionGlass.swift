import SwiftUI

struct ActionGlass: ButtonStyle {
    @Environment(\.hookReduceMotion) private var reduced
    var primary = false
    /// 押せないことを見た目で示す。ガラスをまとめる入れ物の中では、外から掛けた opacity が実機で効かなかったので、文字の色を薄くする。
    var dimmed = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle((primary ? Ink.accent : Ink.ink).opacity(dimmed ? 0.55 : 1))
            .skeletonInk()
            .padding(.horizontal, Space.gap)
            .frame(minWidth: Space.hit, maxWidth: .infinity, minHeight: Space.hit)
            .hookGlass(radius: Radius.dock, tint: primary && !dimmed ? Ink.dockTint : nil,
                       interactive: !reduced && !dimmed)
            .scaleEffect(configuration.isPressed && !reduced ? Motion.pressScale : 1)
            .animation(reduced ? nil : Motion.quick, value: configuration.isPressed)
    }
}
