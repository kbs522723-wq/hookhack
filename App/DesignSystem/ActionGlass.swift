import SwiftUI

struct ActionGlass: ButtonStyle {
    @Environment(\.hookReduceMotion) private var reduced
    var primary = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(primary ? Ink.accent : Ink.ink)
            .skeletonInk()
            .padding(.horizontal, Space.gap)
            .frame(minWidth: Space.hit, maxWidth: .infinity, minHeight: Space.hit)
            .hookGlass(radius: Radius.dock, tint: primary ? Ink.dockTint : nil, interactive: !reduced)
            .scaleEffect(configuration.isPressed && !reduced ? Motion.pressScale : 1)
            .animation(reduced ? nil : Motion.quick, value: configuration.isPressed)
    }
}
