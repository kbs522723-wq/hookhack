import XCTest

final class MotionTourUITests: HookHackUITestCase {
    @MainActor
    func testMotionTour() async throws { try await tour(extra: []) }

    // 「視差効果を減らす」と同じ動きでも同じ操作が通ることを、続けて録画に残す。
    @MainActor
    func testMotionTourReduced() async throws { try await tour(extra: ["-reduceMotion"]) }

    @MainActor
    private func tour(extra: [String]) async throws {
        let clock = ContinuousClock()
        let start = clock.now
        let app = XCUIApplication()
        app.launchArguments = ["-seed", "sample", "-now", "2026-12-17T09:41:00+09:00"] + extra
        app.launch()

        // 各操作に0.8秒の間を置く。録画の見せ場には開始からの時刻を使い、遅い端末で待ち時間を重ねない。
        func watch(until seconds: Int = 0) async throws {
            let settled = clock.now.advanced(by: .milliseconds(800))
            try await clock.sleep(until: max(settled, start.advanced(by: .seconds(seconds))))
        }

        @MainActor func press(_ id: String, until seconds: Int = 0) async throws {
            tap(id, in: app)
            try await watch(until: seconds)
        }

        let reading = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "today.detail.", "読書"
        )).firstMatch
        XCTAssertTrue(reading.waitForExistence(timeout: 15))
        let planID = String(reading.identifier.dropFirst("today.detail.".count))
        try await watch(until: 4)
        reading.tap()
        _ = element("detail.sentence", in: app)
        try await watch(until: 10)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        try await watch()

        try await press("dock.toggle", until: 17)
        _ = element("dock.record", in: app)
        try await press("dock.toggle")
        try await press("today.start.\(planID)", until: 24)
        waitForLabel("始めた", on: element("today.result.\(planID)", in: app))
        try await press("tab.plans", until: 30)
        _ = element("plans.detail.\(planID)", in: app)
        try await press("tab.review")
        try await press("review.period.previous", until: 38)
        XCTAssertTrue(element("review.period.previous", in: app).isSelected)
        try await press("tab.today")

        try await press("dock.toggle")
        try await press("dock.ritual", until: 46)
        waitForLabel("明かりを落とす", on: element("ritual.step", in: app))
        try await press("ritual.complete", until: 53)
        waitForLabel("明日の服を置く", on: element("ritual.step", in: app))
        try await press("ritual.close", until: 57)
        _ = element("today.ritualAccessory", in: app)
        if !app.buttons["dock.pause"].isHittable { try await press("dock.toggle") }
        try await press("dock.pause")
        _ = element("pause.action", in: app)
        try await Task.sleep(for: .seconds(3))
        try await press("pause.close")
        _ = element("today.date", in: app)
    }
}
