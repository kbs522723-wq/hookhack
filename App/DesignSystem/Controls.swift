import SwiftUI
import UIKit

struct PaperCard<Content: View>: View {
    @Environment(\.colorSchemeContrast) private var contrast
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Space.gap) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Space.pad)
            .background(Ink.paper, in: .rect(cornerRadius: Radius.card))
            .overlay { RoundedRectangle(cornerRadius: Radius.card).strokeBorder(Ink.line(contrast)) }
    }
}

struct HookButton: ButtonStyle {
    @Environment(\.hookReduceMotion) private var reduced
    @Environment(\.isEnabled) private var enabled
    @Environment(\.redactionReasons) private var redaction
    @Environment(\.colorSchemeContrast) private var contrast
    let primary: Bool
    init(primary: Bool = false) { self.primary = primary }

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.button)
        let fill = primary ? Ink.accent : Ink.paper
        return configuration.label.font(.headline)
            .skeletonInk()
            .foregroundStyle(primary ? Ink.paper : Ink.accent)
            .padding(.horizontal, Space.pad)
            .frame(minWidth: Space.hit, maxWidth: .infinity, minHeight: Space.hit)
            .background(redaction.isEmpty ? fill : Ink.mutedSurface, in: shape)
            .overlay {
                if !primary && redaction.isEmpty { shape.strokeBorder(Ink.line(contrast)) }
            }
            .opacity(enabled || !redaction.isEmpty ? 1 : 0.55)
            .scaleEffect(configuration.isPressed && !reduced ? Motion.pressScale : 1)
            .animation(reduced ? nil : Motion.quick, value: configuration.isPressed)
    }
}

struct Choice: View {
    let title: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.tiny) {
                if selected { Image(systemName: "checkmark") }
                Text(title)
            }
            .font(.subheadline.weight(.medium))
            .skeletonInk()
            .padding(.horizontal, Space.small)
            .frame(minWidth: Space.hit, minHeight: Space.hit)
            .foregroundStyle(selected ? Ink.accent : Ink.ink)
            .background(Ink.mutedSurface, in: .rect(cornerRadius: Radius.choice))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct HookField: View {
    @Environment(\.colorSchemeContrast) private var contrast
    let title: String
    @Binding var text: String
    var prompt = ""
    var keyboard: UIKeyboardType = .default
    let id: String

    var body: some View {
        VStack(alignment: .leading, spacing: Space.small) {
            Text(title).font(.headline).skeletonInk()
            TextField(title, text: $text, prompt: Text(prompt))
                .keyboardType(keyboard)
                .skeletonInk()
                .accessibilityIdentifier(id)
                .padding(.horizontal, Space.gap)
                .frame(minHeight: Space.hit)
                .background(Ink.paper, in: .rect(cornerRadius: Radius.button))
                .overlay { RoundedRectangle(cornerRadius: Radius.button).strokeBorder(Ink.line(contrast)) }
        }
    }
}

struct AdaptiveActions<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @ViewBuilder var content: Content
    var body: some View {
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: Space.small))
                                                : AnyLayout(HStackLayout(spacing: Space.small))
        layout { content }
    }
}

struct PageColumn<Content: View>: View {
    var scrollID: String? = nil
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.pad) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Space.page)
        }
        .scrollDismissesKeyboard(.interactively)
        .accessibilityIdentifier(scrollID ?? "", isEnabled: scrollID != nil)
    }
}

struct EmptyMessage: View {
    let title: String
    var symbol: String? = nil
    var body: some View {
        PaperCard {
            if let symbol {
                Image(systemName: symbol).font(.title2).foregroundStyle(Ink.accent).skeletonInk()
            }
            Text(title).font(.title3.weight(.semibold)).skeletonInk()
        }
    }
}
