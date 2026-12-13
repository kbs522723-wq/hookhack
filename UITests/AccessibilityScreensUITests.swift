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
}
