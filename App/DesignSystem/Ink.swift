import SwiftUI
import UIKit

/// 画面の色。外観は端末の設定に従い、明るい表示と暗い表示で値を変える。値の一覧は docs/design-system.md の「色」。
nonisolated enum Ink {
    private static func rgb(_ value: Int) -> UIColor {
        UIColor(red: CGFloat(value >> 16) / 255, green: CGFloat(value >> 8 & 255) / 255,
                blue: CGFloat(value & 255) / 255, alpha: 1)
    }
    /// ウィジェットとライブアクティビティでも、表示する側の外観で色が決まる。
    private static func color(_ light: Int, _ dark: Int) -> Color {
        Color(uiColor: UIColor { traits in rgb(traits.userInterfaceStyle == .dark ? dark : light) })
    }
    static let canvas = color(0xFAFAF7, 0x141715)
    static let paper = color(0xFFFFFF, 0x1C201E)
    static let mutedSurface = color(0xF2F1EC, 0x282D2A)
    static let ink = color(0x1F2421, 0xE8E7E1)
    static let accent = color(0x2E5E4E, 0x86BBA3)
    static let dockTint = accent.opacity(0.12)
    static let caution = color(0x7D5A36, 0xD4AB80)
    static let sand = color(0xDDD9CE, 0x5A5447)
    private static let subNormal = color(0x6B6F6B, 0xA3A8A2)
    private static let subIncreased = color(0x454A46, 0xC7CAC4)
    private static let lineNormal = color(0xE3E2DC, 0x323734)
    private static let lineIncreased = color(0xBEBDB6, 0x5C625E)
    static func sub(_ contrast: ColorSchemeContrast) -> Color {
        contrast == .increased ? subIncreased : subNormal
    }
    static func line(_ contrast: ColorSchemeContrast) -> Color {
        contrast == .increased ? lineIncreased : lineNormal
    }
}
