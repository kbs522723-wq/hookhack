import XCTest

/// 見本のデータを使わない、利用者と同じ起動の経路を通す。
/// 保存先は App Group の共有フォルダ、時刻は実際の時計。通知の予約とウィジェットの更新も動く。
final class RealStoreUITests: HookHackUITestCase {
    @MainActor
    func testPlanAndRecordSurviveRelaunch() {
        let app = XCUIApplication()
        app.launchArguments = ["-stillBackdrop"]
        app.launch()

        // 同じシミュレータに前の試行の計画が残っていても通るよう、この回だけの名前で作る。
        let mark = String(UUID().uuidString.prefix(6))
        let create = app.buttons["today.create.build"]
        if create.waitForExistence(timeout: 20) {
            create.tap()
        } else {
            tap("tab.plans", in: app)
            tap("plans.add", in: app)
            tap("plans.new.build", in: app)
        }
        let cue = element("editor.cue", in: app)
        cue.tap()
        cue.typeText("Cue \(mark)")
        tap("editor.next", in: app)
        let action = element("editor.action", in: app)
        action.tap()
        action.typeText("Act \(mark)")
        tap("editor.next", in: app)
        _ = element("editor.summary", in: app)
        tap("editor.save", in: app)
        tap("tab.today", in: app)

        let card = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "today.detail.", "Act \(mark)"
        )).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 30), "作った計画が「今日」に出ない")
        let planID = String(card.identifier.dropFirst("today.detail.".count))
        tap("today.start.\(planID)", in: app)
        waitForLabel("始めた", on: element("today.result.\(planID)", in: app))
        attachScreenshot(named: "real-today")

        // 起動し直しても、計画と記録が保存先から読み戻される。
        app.terminate()
        app.launch()
        waitForLabel("始めた", on: element("today.result.\(planID)", in: app))
    }
}
