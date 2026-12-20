import Foundation
import XCTest

final class RitualPauseUITests: HookHackUITestCase {
    @MainActor
    func testBreakAlarmShowsTenMinutesAndRemembersTheChoiceOnNextPause() {
        let app = launch(seed: "sample", extra: ["-pendingRoute", "ritual", "-fakeAlarms", "authorized"])
        waitForLabel("明かりを落とす", on: element("ritual.step", in: app))
        tap("ritual.pause", in: app)
        let toggle = scrollTo("ritual.break.alarm", inside: "ritual.scroll", in: app)
        XCTAssertEqual(toggle.value as? String, "0")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        let ten = scrollTo("ritual.break.10", inside: "ritual.scroll", in: app)
        let enabled = expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: ten)
        wait(for: [enabled], timeout: 20)
        ten.tap()
        waitForLabel("あと10分でアラームが鳴る", on: element("ritual.break.scheduled", in: app))
        scrollTo("ritual.break.5", inside: "ritual.scroll", in: app).tap()
        waitForLabel("あと5分でアラームが鳴る", on: element("ritual.break.scheduled", in: app))
        scrollTo("ritual.resume", inside: "ritual.scroll", in: app).tap()
        scrollTo("ritual.pause", inside: "ritual.scroll", in: app).tap()
        XCTAssertEqual(scrollTo("ritual.break.alarm", inside: "ritual.scroll", in: app).value as? String, "1")
        XCTAssertFalse(app.staticTexts["ritual.break.scheduled"].exists)
    }

    @MainActor
    func testBreakAlarmTurnsOffAndExplainsWhenPermissionIsDenied() {
        let app = launch(seed: "sample", extra: ["-pendingRoute", "ritual", "-fakeAlarms", "denied"])
        waitForLabel("明かりを落とす", on: element("ritual.step", in: app))
        tap("ritual.pause", in: app)
        let toggle = scrollTo("ritual.break.alarm", inside: "ritual.scroll", in: app)
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        waitForLabel("アラームは許可されていない。iPhoneの設定で変更できる",
                     on: element("ritual.break.alarmDenied", in: app))
        XCTAssertEqual(toggle.value as? String, "0")
    }

    @MainActor
    func testReturnNoteAppearsOnResumeAndClearsOnCompletion() {
        let app = launch(seed: "sample", extra: ["-pendingRoute", "ritual"])
        waitForLabel("明かりを落とす", on: element("ritual.step", in: app))
        tap("ritual.pause", in: app)
        let field = scrollTo("ritual.returnNote", inside: "ritual.scroll", in: app)
        field.tap()
        field.typeText("Open the book\n")
        let resume = scrollTo("ritual.resume", inside: "ritual.scroll", in: app)
        let enabled = expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: resume)
        wait(for: [enabled], timeout: 20)
        resume.tap()
        let note = element("ritual.returnAction", in: app)
        waitForLabel("Open the book", on: note)
        let step = element("ritual.step", in: app)
        XCTAssertLessThan(note.frame.midY, step.frame.midY)
        XCTAssertGreaterThanOrEqual(note.frame.height, step.frame.height * 0.8)
        scrollTo("ritual.complete", inside: "ritual.scroll", in: app).tap()
        waitForLabel("明日の服を置く", on: element("ritual.step", in: app))
        XCTAssertTrue(note.waitForNonExistence(timeout: 5))
    }

    @MainActor
    func testPendingPauseOpensReplacementPlan() {
        let app = launch(seed: "sample", extra: ["-pendingRoute", "pause"])
        waitForLabel("枕元の本を1ページ開く", on: element("pause.action", in: app))
    }

    @MainActor
    func testPendingRitualOpensFirstStep() {
        let app = launch(seed: "sample", extra: ["-pendingRoute", "ritual"])
        waitForLabel("明かりを落とす", on: element("ritual.step", in: app))
    }

    @MainActor
    func testPendingRitualWinsOverRecordLink() {
        // 通知やショートカットの行き先と、ウィジェットからのリンクが同じときに届いたら、前者だけを開く。
        let app = launch(seed: "sample", extra: ["-pendingRoute", "ritual", "-openURL", "hookhack://record"])
        waitForLabel("明かりを落とす", on: element("ritual.step", in: app))
        // 儀式の画面を閉じたあとにも、記録のシートは出てこない。
        tap("ritual.close", in: app)
        let accessory = element("today.ritualAccessory", in: app)
        let hittable = expectation(for: NSPredicate(format: "isHittable == true"), evaluatedWith: accessory)
        wait(for: [hittable], timeout: 20)
        let record = app.descendants(matching: .any).matching(identifier: "record.plan").firstMatch
        XCTAssertFalse(record.waitForExistence(timeout: 3))
    }

    @MainActor
    func testPendingTodayWinsOverRecordLink() {
        // 全画面を開かない行き先（通知を押したときと同じ）でも、同じときに届いたリンクは開かない。
        let app = launch(seed: "sample", extra: ["-pendingRoute", "today", "-openURL", "hookhack://record"])
        // 「今日」の計画の行が見えるのは、読み込みが済んだあと。リンクが開くなら、それより前に開いている。
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "today.start.")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30))
        let record = app.descendants(matching: .any).matching(identifier: "record.plan").firstMatch
        XCTAssertFalse(record.waitForExistence(timeout: 3))
    }

    @MainActor
    func testRitualRestoresStepAndHandsOffToNextRun() {
        let app = launch(seed: "sample", extra: ["-seedSession", UUID().uuidString])
        tap("dock.toggle", in: app)
        tap("dock.ritual", in: app)
        waitForLabel("明かりを落とす", on: element("ritual.step", in: app))
        attachScreenshot(named: "ritual-step-1")
        tap("ritual.complete", in: app)
        waitForLabel("明日の服を置く", on: element("ritual.step", in: app))
        attachScreenshot(named: "ritual-step-2")
        app.terminate()
        app.launch()
        waitForLabel("明日の服を置く", on: element("ritual.step", in: app))
        tap("ritual.close", in: app)
        let accessory = element("today.ritualAccessory", in: app)
        waitForLabel("明日の服を置く", on: accessory)
        attachScreenshot(named: "today-ritual-accessory")
        accessory.tap()
        waitForLabel("明日の服を置く", on: element("ritual.step", in: app))
        tap("ritual.shorten", in: app)
        _ = element("ritual.shortened", in: app)
        waitForLabel("歯を磨く", on: element("ritual.step", in: app))
        waitForLabel("残り120秒", on: element("ritual.timer", in: app))
        attachScreenshot(named: "ritual-shortened")
        tap("ritual.pause", in: app)
        _ = element("ritual.paused", in: app)
        XCTAssertFalse(element("ritual.complete", in: app).isEnabled)
        attachScreenshot(named: "ritual-paused")
        tap("ritual.resume", in: app)
        tap("ritual.complete", in: app)
        let handoff = element("record.handoff", in: app)
        handoff.tap()
        handoff.typeText("Open the curtains\n")
        scrollTo("record.save", inside: "record.scroll", in: app).tap()
        tap("dock.toggle", in: app)
        tap("dock.ritual", in: app)
        waitForLabel("Open the curtains", on: element("ritual.handoff", in: app))
        waitForLabel("明かりを落とす", on: element("ritual.step", in: app))
    }

    @MainActor
    func testRitualTimerExcludesPausesAndShowsOverrun() {
        let app = launch(seed: "sample", extra: ["-seedSession", UUID().uuidString])
        tap("dock.toggle", in: app)
        tap("dock.ritual", in: app)
        tap("ritual.skip", in: app)
        tap("ritual.shorten", in: app)
        _ = element("ritual.timer", in: app)
        func reopen(at time: String) {
            app.terminate()
            let index = app.launchArguments.firstIndex(of: "-now")!
            app.launchArguments[index + 1] = "2026-12-17T\(time)+09:00"
            app.launch()
        }
        reopen(at: "09:41:30")
        waitForLabel("残り90秒", on: element("ritual.timer", in: app))
        tap("ritual.pause", in: app)
        _ = element("ritual.paused", in: app)
        reopen(at: "09:43:30")
        waitForLabel("残り90秒", on: element("ritual.timer", in: app))
        tap("ritual.resume", in: app)
        _ = element("ritual.pause", in: app)
        reopen(at: "09:45:01")
        _ = element("ritual.timeUp", in: app)
        waitForLabel("予定を1秒過ぎた", on: element("ritual.timer", in: app))
        waitForLabel("歯を磨く", on: element("ritual.step", in: app))
        tap("ritual.more", in: app)
        tap("ritual.end", in: app)
        tap("ritual.confirmEnd", in: app)
        _ = element("today.date", in: app)
        XCTAssertFalse(app.buttons["today.ritualAccessory"].exists)
    }

    @MainActor
    func testRitualDetailShowsMedianAndAdoptsItAsThePlan() {
        let app = launch(seed: "sample")
        tap("tab.plans", in: app)
        let query = NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "plans.detail.", "寝る準備")
        let card = app.buttons.matching(query).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 30))
        card.tap()
        let time = scrollTo("detail.stepTime.teeth", inside: "detail.scroll", in: app)
        waitForLabel("予定 2:00・実際 2:40（直近5回の中央値）", on: time)
        let adopt = scrollTo("detail.adoptActual.teeth", inside: "detail.scroll", in: app)
        waitForLabel("予定を2:40にする", on: adopt)
        adopt.tap()
        waitForLabel("予定 2:40・実際 2:40（直近5回の中央値）", on: time)
        XCTAssertFalse(adopt.exists)
    }

    @MainActor
    func testPauseBeforeReadingRecordsSkipOnToday() {
        // 見本の読書は19時に記録が付く。午前中はまだ未記録。
        let app = launch(seed: "sample", now: "2026-12-17T09:41:00+09:00", extra: ["-reduceMotion"])
        let query = NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "today.detail.", "読書")
        let card = app.buttons.matching(query).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 30))
        let id = String(card.identifier.dropFirst("today.detail.".count))
        waitForLabel("未記録", on: element("today.result.\(id)", in: app))
        scrollTo("today.pause.\(id)", inside: "today.scroll", in: app).tap()

        _ = element("pause.countdown", in: app)
        XCTAssertFalse(app.buttons["pause.start"].exists)
        waitForLabel("しおりのページを開く", on: element("pause.action", in: app))
        waitForLabel("始める", on: element("pause.start", in: app))
        XCTAssertFalse(app.buttons["pause.mini"].exists)
        XCTAssertFalse(app.buttons["pause.relief.不安"].exists)
        let skip = scrollTo("pause.skip", inside: "pause.scroll", in: app)
        waitForLabel("見送る", on: skip)
        skip.tap()

        XCTAssertTrue(skip.waitForNonExistence(timeout: 10))
        waitForLabel("見送った", on: element("today.result.\(id)", in: app))
        XCTAssertFalse(app.buttons["today.pause.\(id)"].exists)
    }

    @MainActor
    func testPauseRecordsSubstituteOnToday() {
        let app = launch(seed: "sample")
        let card = replacementCard(in: app)
        let id = String(card.identifier.dropFirst("today.detail.".count))
        waitForLabel("未記録", on: element("today.result.\(id)", in: app))
        tap("dock.toggle", in: app)
        tap("dock.pause", in: app)
        waitForLabel("枕元の本を1ページ開く", on: element("pause.action", in: app))
        attachScreenshot(named: "pause")
        let anxiety = scrollTo("pause.relief.不安", inside: "pause.scroll", in: app)
        anxiety.tap()
        XCTAssertTrue(anxiety.isSelected)
        anxiety.tap()
        XCTAssertFalse(anxiety.isSelected)
        let fatigue = scrollTo("pause.relief.疲れ", inside: "pause.scroll", in: app)
        fatigue.tap()
        XCTAssertTrue(fatigue.isSelected)
        scrollTo("pause.relief.不安", inside: "pause.scroll", in: app).tap()
        XCTAssertTrue(anxiety.isSelected)
        XCTAssertFalse(fatigue.isSelected)
        attachScreenshot(named: "pause-relief-selected")
        scrollTo("pause.substitute", inside: "pause.scroll", in: app).tap()
        waitForLabel("始めた", on: element("today.result.\(id)", in: app))
        scrollTo("today.edit.\(id)", inside: "today.scroll", in: app).tap()
        let substitute = scrollTo("record.substitute", inside: "record.scroll", in: app)
        XCTAssertEqual(substitute.value as? String, "した")
    }

    @MainActor
    func testPauseFromDetailRecordsOldBehaviorChoices() {
        for (action, outcome, oldBehavior) in [("refrain", "始めた", "しなかった"), ("original", "見送った", "した")] {
            let app = launch(seed: "sample", extra: ["-reduceMotion"])
            let card = replacementCard(in: app)
            let id = String(card.identifier.dropFirst("today.detail.".count))
            card.tap()
            tap("detail.pause", in: app)
            scrollTo("pause.\(action)", inside: "pause.scroll", in: app).tap()
            _ = element("detail.pause", in: app)
            app.navigationBars.buttons.element(boundBy: 0).tap()
            waitForLabel(outcome, on: element("today.result.\(id)", in: app))
            scrollTo("today.edit.\(id)", inside: "today.scroll", in: app).tap()
            let field = scrollTo("record.oldBehavior", inside: "record.scroll", in: app)
            XCTAssertEqual(field.value as? String, oldBehavior)
            app.terminate()
        }
    }

    @MainActor
    private func replacementCard(in app: XCUIApplication) -> XCUIElement {
        let query = NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "today.detail.", "動画")
        let card = app.buttons.matching(query).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 30))
        for _ in 0..<4 where !card.isHittable { app.scrollViews.firstMatch.swipeUp() }
        return card
    }
}
