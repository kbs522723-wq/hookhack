import Foundation
import XCTest

/// 一時的な切り分け: 儀式の「…」メニューの上の項目（脱線メモ）を押しても何も起きない原因を探す。
/// 結果を読んだら、このファイルは消す。
final class ScratchMenuProbeUITests: HookHackUITestCase {
    @MainActor
    private func openMenu(_ extra: [String]) -> XCUIApplication {
        let app = launch(seed: "sample", extra: ["-pendingRoute", "ritual"] + extra)
        waitForLabel("明かりを落とす", on: element("ritual.step", in: app))
        tap("ritual.more", in: app)
        let end = app.buttons["ritual.end"]
        wait(for: [expectation(for: NSPredicate(format: "hittable == true"), evaluatedWith: end)], timeout: 20)
        Thread.sleep(forTimeInterval: 1)
        return app
    }

    @MainActor
    private func expectScratch(_ app: XCUIApplication, _ name: String) {
        let opened = app.buttons["scratch.close"].waitForExistence(timeout: 10)
        XCTAssertTrue(opened, "\(name): scratch=\(frames(app.buttons.matching(identifier: "ritual.scratch")))"
                      + " end=\(frames(app.buttons.matching(identifier: "ritual.end")))"
                      + " more=\(frames(app.buttons.matching(identifier: "ritual.more")))")
    }

    /// 対照: いまと同じ条件で、上の項目の中央を押す。
    @MainActor
    func testProbeDefault() {
        let app = openMenu([])
        app.buttons["ritual.scratch"].tap()
        expectScratch(app, "default")
    }

    /// ガラスを使わない表示（透明を減らす）。
    @MainActor
    func testProbeNoGlass() {
        let app = openMenu(["-reduceTransparency"])
        app.buttons["ritual.scratch"].tap()
        expectScratch(app, "noGlass")
    }

    /// ガラスをまとめる入れ物を使わない表示（動きを減らす）。
    @MainActor
    func testProbeNoContainer() {
        let app = openMenu(["-reduceMotion"])
        app.buttons["ritual.scratch"].tap()
        expectScratch(app, "noContainer")
    }

    /// 両方を使わない表示。
    @MainActor
    func testProbeNeither() {
        let app = openMenu(["-reduceMotion", "-reduceTransparency"])
        app.buttons["ritual.scratch"].tap()
        expectScratch(app, "neither")
    }

    /// 上の項目の下の端（「…」の行に近い側）を押す。
    @MainActor
    func testProbeLowerEdge() {
        let app = openMenu([])
        app.buttons["ritual.scratch"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.93)).tap()
        expectScratch(app, "lowerEdge")
    }

    /// 対照: 下の項目（途中で終える）は、すぐ下で押せる。
    @MainActor
    func testProbeLowerItemWorks() {
        let app = openMenu([])
        app.buttons["ritual.end"].tap()
        let confirm = app.descendants(matching: .any)["ritual.confirmEnd"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 10),
                      "lowerItem: end=\(frames(app.buttons.matching(identifier: "ritual.end")))")
    }
}
