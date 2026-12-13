import SwiftUI

enum Ink {
    private static func color(_ value: Int) -> Color {
        Color(red: Double(value >> 16) / 255, green: Double(value >> 8 & 255) / 255,
              blue: Double(value & 255) / 255)
    }
    static let canvas = color(0xFAFAF7)
    static let paper = color(0xFFFFFF)
    static let mutedSurface = color(0xF2F1EC)
    static let ink = color(0x1F2421)
    static let accent = color(0x2E5E4E)
    static let dockTint = accent.opacity(0.12)
    static let caution = color(0x7D5A36)
    static let sand = color(0xDDD9CE)
    static func sub(_ contrast: ColorSchemeContrast) -> Color {
        color(contrast == .increased ? 0x454A46 : 0x6B6F6B)
    }
    static func line(_ contrast: ColorSchemeContrast) -> Color {
        color(contrast == .increased ? 0xBEBDB6 : 0xE3E2DC)
    }
}
