import XCTest

// 経路確認用の仮テスト。画面のスクリーンショットを添付として残す。

final class ProbeUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testGlassProbe() throws {
        let app = XCUIApplication()
        app.launch()

        XCTAssertTrue(app.staticTexts["しおりのページを開く"].waitForExistence(timeout: 30))
        attachScreenshot(named: "01-probe-home")

        app.buttons["probe.toggle"].tap()
        Thread.sleep(forTimeInterval: 1.0)
        attachScreenshot(named: "02-probe-expanded")

        app.buttons["probe.start"].tap()
        let count = app.staticTexts["probe.count"]
        XCTAssertTrue(count.waitForExistence(timeout: 5))
        let recorded = expectation(
            for: NSPredicate(format: "label == %@", "記録 1"),
            evaluatedWith: count
        )
        wait(for: [recorded], timeout: 5)
        attachScreenshot(named: "03-probe-recorded")

        let secondTab = app.tabBars.buttons["計画"]
        if secondTab.waitForExistence(timeout: 5) {
            secondTab.tap()
            Thread.sleep(forTimeInterval: 1.0)
        }
        attachScreenshot(named: "04-probe-second-tab")
    }

    @MainActor
    func testSkeletonProbe() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-probeSkeleton"]
        app.launch()

        XCTAssertTrue(app.otherElements["probe.skeleton"].waitForExistence(timeout: 30))
        Thread.sleep(forTimeInterval: 0.6)
        attachScreenshot(named: "05-probe-skeleton")
    }

    @MainActor
    private func attachScreenshot(named name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
