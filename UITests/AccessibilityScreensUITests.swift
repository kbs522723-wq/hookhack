import UIKit
import XCTest

final class AccessibilityScreensUITests: HookHackUITestCase {
    @MainActor
    func testReducedTransparencyScreens() {
        let app = launch(seed: "sample", extra: ["-reduceTransparency"])
        tap("dock.toggle", in: app)
        _ = element("dock.pause", in: app)
        attachScreenshot(named: "solid-today")

        tap("dock.pause", in: app)
        _ = element("pause.action", in: app)
        attachScreenshot(named: "solid-pause")
        tap("pause.close", in: app)

        tap("dock.ritual", in: app)
        _ = element("ritual.step", in: app)
        attachScreenshot(named: "solid-ritual")
    }

    @MainActor
    func testAccessibilityLargeScreens() {
        let app = launch(seed: "sample", extra: [
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"
        ])
        _ = element("today.date", in: app)
        attachScreenshot(named: "large-today")

        tap("tab.review", in: app)
        _ = element("review.period.current", in: app)
        attachScreenshot(named: "large-review")
        tap("tab.today", in: app)

        tap("dock.toggle", in: app)
        tap("dock.record", in: app)
        _ = element("record.plan", in: app)
        attachScreenshot(named: "large-record-sheet")
        tap("record.close", in: app)

        tap("dock.ritual", in: app)
        _ = element("ritual.step", in: app)
        attachScreenshot(named: "large-ritual")
    }

    @MainActor
    func testDarkAppearanceScreens() {
        // 引数を渡さずに、端末の外観に従うかを確かめる。Info.plist で明るい表示に固定していると明るいまま。
        XCUIDevice.shared.appearance = .dark
        defer { XCUIDevice.shared.appearance = .light }
        let system = launch(seed: "sample")
        _ = element("today.date", in: system)
        assertDark("system-dark-today")
        system.terminate()

        // 同じ画面を明るい表示でも撮り、明るさの判定が見分けられることを確かめる。
        let light = launch(seed: "sample", extra: ["-appearance", "light"])
        _ = element("today.date", in: light)
        XCTAssertGreaterThan(screenLuminance(named: "light-today"), 0.6)
        light.terminate()

        let app = launch(seed: "sample", extra: ["-appearance", "dark"])
        _ = element("today.date", in: app)
        assertDark("dark-today")

        tap("dock.toggle", in: app)
        _ = element("dock.pause", in: app)
        assertDark("dark-today-dock-open")
        tap("dock.record", in: app)
        _ = element("record.plan", in: app)
        assertDark("dark-record-sheet")
        tap("record.close", in: app)

        // 記録や1拍おくを閉じても、下の操作面は開いたまま。
        tap("dock.pause", in: app)
        _ = element("pause.action", in: app)
        assertDark("dark-pause")
        tap("pause.close", in: app)

        tap("dock.ritual", in: app)
        _ = element("ritual.step", in: app)
        assertDark("dark-ritual")
        tap("ritual.more", in: app)
        _ = element("ritual.scratch", in: app)
        assertDark("dark-ritual-menu")
    }

    @MainActor
    private func assertDark(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertLessThan(screenLuminance(named: name), 0.3, name, file: file, line: line)
    }

    /// 画面を撮って添付し、縮めた画素の明るさの平均（0〜1）を返す。
    @MainActor
    private func screenLuminance(named name: String) -> Double {
        attachScreenshot(named: name)
        guard let image = XCUIScreen.main.screenshot().image.cgImage else { return -1 }
        let width = 24, height = 52
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                    bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            context?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        var total = 0.0
        for index in stride(from: 0, to: pixels.count, by: 4) {
            total += 0.2126 * Double(pixels[index]) + 0.7152 * Double(pixels[index + 1]) + 0.0722 * Double(pixels[index + 2])
        }
        let mean = total / Double(width * height) / 255
        print("screen luminance \(name): \(mean)")
        return mean
    }
}
