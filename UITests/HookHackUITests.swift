import XCTest

final class HookHackUITests: HookHackUITestCase {
    @MainActor
    func testSampleScreens() {
        let app = launch(seed: "sample")
        let card = first(app, prefix: "today.detail.")
        XCTAssertEqual(element("today.date", in: app).label, "12月17日 木曜日")
        attachScreenshot(named: "today")
        tap("dock.toggle", in: app)
        _ = element("dock.record", in: app)
        attachScreenshot(named: "today-dock-open")
        tap("dock.record", in: app)
        _ = element("record.result.started", in: app)
        attachScreenshot(named: "record-sheet")
        tap("record.close", in: app)
        tap("dock.toggle", in: app)
        card.tap()
        _ = element("detail.sentence", in: app)
        waitForLabel("読書、機会3回、始めた3回", on: element("detail.week", in: app))
        attachScreenshot(named: "plan-detail")
        scrollTo("detail.edit", inside: "detail.scroll", in: app).tap()
        _ = element("editor.cue", in: app)
        attachScreenshot(named: "editor-cue")
        tap("editor.next", in: app)
        _ = element("editor.action", in: app)
        tap("editor.next", in: app)
        _ = element("editor.summary", in: app)
        XCTAssertFalse(app.buttons["editor.saveAndRehearse"].exists)
        attachScreenshot(named: "editor-summary")
        tap("editor.close", in: app)
        tap("tab.plans", in: app)
        _ = first(app, prefix: "plans.detail.")
        attachScreenshot(named: "plans")
    }

    @MainActor
    func testSmallerActionsReplaceOnlyTheChosenFields() {
        let app = launch(seed: "sample", extra: ["-fakeSuggestions"])
        let reading = first(app, prefix: "today.detail.")
        XCTAssertTrue(reading.label.contains("読書"))
        reading.tap()
        scrollTo("detail.edit", inside: "detail.scroll", in: app).tap()
        tap("editor.next", in: app)
        let action = element("editor.action", in: app)
        tap("editor.smaller", in: app)

        let choice = element("editor.smaller.first.0", in: app)
        let mini = element("editor.mini", in: app)
        let originalMini = mini.value as? String
        XCTAssertEqual(choice.label, "本を手に取る")
        XCTAssertEqual(action.value as? String, "しおりのページを開く")
        choice.tap()
        XCTAssertEqual(action.value as? String, "本を手に取る")
        XCTAssertEqual(mini.value as? String, originalMini)
        tap("editor.smaller.mini.0", in: app)
        XCTAssertEqual(mini.value as? String, "表紙に触れる")
        XCTAssertEqual(action.value as? String, "本を手に取る")

        tap("editor.smaller.close", in: app)
        XCTAssertFalse(choice.exists)
        XCTAssertEqual(action.value as? String, "本を手に取る")
    }

    @MainActor
    func testReadingOffersBedtimeUntilHiddenToday() {
        // 読書は19時に開始済み。22時の寝る準備にはまだ記録がない。
        let app = launch(seed: "sample", now: "2026-12-17T20:00:00+09:00")
        let reading = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "today.detail.", "読書"
        )).firstMatch
        XCTAssertTrue(reading.waitForExistence(timeout: 30))
        reading.tap()
        scrollTo("detail.edit", inside: "detail.scroll", in: app).tap()
        // 見出しではなく、メニューのボタンそのものを押す。
        let menu = app.buttons["editor.nextPlan"]
        XCTAssertTrue(menu.waitForExistence(timeout: 30))
        menu.tap()
        XCTAssertTrue(app.buttons["editor.nextPlan.none"].waitForExistence(timeout: 10),
                      "続ける計画のメニューが開かない: " + app.debugDescription.prefix(6000)
                        .replacingOccurrences(of: "\n", with: " ⏎ "))
        let choice = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label == %@", "editor.nextPlan.", "寝る準備"
        )).firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 10))
        let id = String(choice.identifier.dropFirst("editor.nextPlan.".count))
        choice.tap()
        tap("editor.next", in: app)
        _ = element("editor.action", in: app)
        tap("editor.next", in: app)
        let save = element("editor.save", in: app)
        save.tap()
        let gone = NSPredicate(format: "exists == false")
        wait(for: [expectation(for: gone, evaluatedWith: save)], timeout: 20)
        app.navigationBars.buttons.element(boundBy: 0).tap()

        let row = element("today.next.\(id)", in: app)
        XCTAssertEqual(row.label, "読書のあとに、寝る準備")
        let open = element("today.next.open.\(id)", in: app)
        XCTAssertEqual(open.label, "儀式を始める")
        let hide = scrollTo("today.next.hide.\(id)", inside: "today.scroll", in: app)
        XCTAssertEqual(hide.label, "今日は出さない")
        hide.tap()
        wait(for: [expectation(for: gone, evaluatedWith: row),
                   expectation(for: gone, evaluatedWith: open),
                   expectation(for: gone, evaluatedWith: hide)], timeout: 20)
    }

    @MainActor
    func testRehearsalFromDetailLeavesTodayResultUnchanged() {
        let app = launch(seed: "sample")
        let card = first(app, prefix: "today.detail.")
        XCTAssertTrue(card.label.contains("読書"))
        let id = String(card.identifier.dropFirst("today.detail.".count))
        let result = element("today.result.\(id)", in: app)
        waitForLabel("未記録", on: result)
        let before = result.label

        card.tap()
        let sentence = element("detail.sentence", in: app).label
        tap("detail.rehearse", in: app)
        XCTAssertEqual(element("rehearsal.cue", in: app).label, "夕食の食器を下げたら")
        tap("rehearsal.imagined", in: app)
        XCTAssertEqual(element("rehearsal.action", in: app).label, "しおりのページを開く")
        tap("rehearsal.tried", in: app)
        XCTAssertEqual(element("rehearsal.done", in: app).label, "予行を終えた。この予行は記録に入りません。")
        tap("rehearsal.close", in: app)

        XCTAssertEqual(element("detail.sentence", in: app).label, sentence)
        XCTAssertTrue(element("detail.rehearse", in: app).isHittable)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertEqual(element("today.result.\(id)", in: app).label, before)
    }

    @MainActor
    func testStartAndEditAmount() {
        let app = launch(seed: "sample")
        let start = first(app, prefix: "today.start.")
        let id = String(start.identifier.dropFirst("today.start.".count))
        start.tap()
        let result = element("today.result.\(id)", in: app)
        waitForLabel("始めた", on: result)
        tap("today.edit.\(id)", in: app)
        let amount = element("record.amount", in: app)
        amount.tap()
        amount.typeText("3")
        let partly = scrollTo("record.automatic.partly", inside: "record.scroll", in: app)
        partly.tap()
        XCTAssertTrue(partly.isSelected)
        partly.tap()
        XCTAssertFalse(partly.isSelected)
        scrollTo("record.save", inside: "record.scroll", in: app).tap()
        let changed = element("today.result.\(id)", in: app)
        waitForLabel("3", on: changed)
    }

    @MainActor
    func testStartReadingWithFallbackCue() {
        // 見本の「読書」に19時の記録が入る前に開く。
        let app = launch(seed: "sample", now: "2026-12-17T09:41:00+09:00")
        let reading = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "today.detail.", "読書"
        )).firstMatch
        XCTAssertTrue(reading.waitForExistence(timeout: 30))
        let id = String(reading.identifier.dropFirst("today.detail.".count))
        let result = element("today.result.\(id)", in: app)
        waitForLabel("未記録", on: result)
        let cue = element("today.fallbackText.\(id)", in: app)
        waitForLabel("崩れた日の機会：帰宅して着替えたあと", on: cue)
        let fallback = scrollTo("today.fallback.\(id)", inside: "today.scroll", in: app)
        fallback.tap()
        waitForLabel("始めた", on: result)
        let hidden = NSPredicate(format: "exists == false")
        wait(for: [expectation(for: hidden, evaluatedWith: fallback),
                   expectation(for: hidden, evaluatedWith: cue)], timeout: 20)
    }

    @MainActor
    func testRecordLinkOpensRecordSheetForFirstUnstartedPlan() {
        // ロック画面のウィジェットを押したときに届く URL を、起動の引数で渡す。
        // 20時の見本では、先頭の「読書」は始めてあり、次の「動画」がまだ。
        let app = launch(seed: "sample", now: "2026-12-17T20:00:00+09:00", extra: ["-openURL", "hookhack://record"])
        // 計画を選び直せるのは、「操作」→「記録」と同じシートだけ。
        _ = element("record.plan", in: app)
        // 選ばれているのは、今日まだ始めていない最初の計画（動画）。その最初の一動作が出ている。
        let action = app.scrollViews["record.scroll"].descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "枕元の本を1ページ開く")).firstMatch
        XCTAssertTrue(action.waitForExistence(timeout: 30))
        tap("record.result.started", in: app)
        scrollTo("record.save", inside: "record.scroll", in: app).tap()
        // 保存すると、始めた計画が「読書」と「動画」の2つになる。
        let edits = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "today.edit."))
        let two = expectation(for: NSPredicate(format: "count == 2"), evaluatedWith: edits)
        wait(for: [two], timeout: 30)
    }

    @MainActor
    func testCreatePlanFromEmptyToday() {
        let app = launch(seed: "empty")
        tap("tab.review", in: app)
        _ = element("review.empty", in: app)
        attachScreenshot(named: "review-empty")
        tap("tab.today", in: app)
        _ = element("today.create.build", in: app)
        attachScreenshot(named: "today-empty")
        enterBuildPlan(in: app)
        let summary = element("editor.summary", in: app)
        XCTAssertTrue(summary.label.contains("After dinner"))
        XCTAssertTrue(summary.label.contains("Open book"))
        tap("editor.save", in: app)
        let created = first(app, prefix: "today.detail.")
        XCTAssertTrue(created.label.contains("Open book"))
        XCTAssertTrue(created.label.contains("After dinner"))
        let planID = String(created.identifier.dropFirst("today.detail.".count))
        created.tap()
        let status = scrollTo("detail.status", inside: "detail.scroll", in: app)
        status.tap()
        waitForLabel("再開", on: status)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        waitForLabel("今日の予定はない", on: element("today.empty", in: app))
        tap("today.showPlans", in: app)
        _ = element("plans.detail.\(planID)", in: app)
    }

    @MainActor
    private func openBedtimeReminder(in app: XCUIApplication) {
        scrollTo("detail.edit", inside: "detail.scroll", in: app).tap()
        _ = element("editor.cue", in: app)
        tap("editor.next", in: app)
        _ = element("editor.action", in: app)
        tap("editor.next", in: app)
        _ = element("editor.summary", in: app)
        let options = element("editor.options", in: app)
        options.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        _ = scrollTo("editor.reminder.every", inside: "editor.scroll", in: app)
    }

    @MainActor
    private func editBedtimeWithAlarmPermission(_ permission: String) -> XCUIApplication {
        let app = launch(seed: "sample", extra: ["-fakeAlarms", permission])
        tap("tab.plans", in: app)
        let bedtime = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "plans.detail.", "寝る準備"
        )).firstMatch
        XCTAssertTrue(bedtime.waitForExistence(timeout: 30))
        bedtime.tap()
        openBedtimeReminder(in: app)
        tap("editor.reminder.every", in: app)
        let toggle = scrollTo("editor.alarm", inside: "editor.scroll", in: app)
        XCTAssertEqual(toggle.value as? String, "0")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        return app
    }

    @MainActor
    func testPlanAlarmStaysOnAfterSavingAndHidesForThinnedReminders() {
        let app = editBedtimeWithAlarmPermission("authorized")
        waitForLabel("今日の記録があっても鳴る", on: element("editor.alarm.recorded", in: app))
        let save = scrollTo("editor.save", inside: "editor.scroll", in: app)
        save.tap()
        wait(for: [expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: save)], timeout: 20)
        openBedtimeReminder(in: app)
        let toggle = scrollTo("editor.alarm", inside: "editor.scroll", in: app)
        XCTAssertEqual(toggle.value as? String, "1")
        scrollTo("editor.reminder.thinned", inside: "editor.scroll", in: app).tap()
        waitForLabel("間引くときは通知で知らせる", on: element("editor.alarm.thinned", in: app))
        XCTAssertFalse(toggle.exists)
    }

    @MainActor
    func testPlanAlarmTurnsOffAndExplainsWhenPermissionIsDenied() {
        let app = editBedtimeWithAlarmPermission("denied")
        waitForLabel("アラームは許可されていない。iPhoneの設定で変更できる",
                     on: element("editor.alarm.denied", in: app))
        XCTAssertEqual(element("editor.alarm", in: app).value as? String, "0")
    }

    @MainActor
    func testMorningWorkTemplateFillsCueFromPlans() {
        let app = launch(seed: "empty")
        tap("tab.plans", in: app)
        tap("plans.add", in: app)
        tap("plans.new.build", in: app)
        tap("editor.template", in: app)
        tap("editor.template.morningWork", in: app)
        let cue = element("editor.cue", in: app)
        let filled = expectation(for: NSPredicate(format: "value == %@", "席に着いてパソコンを開いたら"),
                                 evaluatedWith: cue)
        wait(for: [filled], timeout: 10)
    }

    @MainActor
    func testSaveAndRehearseThenCloseFromToolbar() {
        let app = launch(seed: "empty")
        enterBuildPlan(in: app)
        tap("editor.saveAndRehearse", in: app)
        XCTAssertEqual(element("rehearsal.cue", in: app).label, "After dinner")
        tap("rehearsal.sheetClose", in: app)
        let created = first(app, prefix: "today.detail.")
        XCTAssertTrue(created.isHittable)
        XCTAssertTrue(created.label.contains("After dinner"))
        XCTAssertTrue(created.label.contains("Open book"))
    }

    @MainActor
    private func enterBuildPlan(in app: XCUIApplication) {
        tap("today.create.build", in: app)
        let cue = element("editor.cue", in: app)
        cue.tap()
        cue.typeText("After dinner")
        tap("editor.next", in: app)
        let action = element("editor.action", in: app)
        action.tap()
        action.typeText("Open book")
        tap("editor.next", in: app)
    }

    @MainActor
    func testPauseFromPlanCardAndResumeFromDetail() {
        let app = launch(seed: "sample")
        tap("tab.plans", in: app)
        let card = first(app, prefix: "plans.detail.")
        let id = String(card.identifier.dropFirst("plans.detail.".count))
        card.press(forDuration: 0.8)
        tap("plans.status.\(id)", in: app)
        let paused = expectation(for: NSPredicate(format: "value CONTAINS %@", "休止中"), evaluatedWith: card)
        wait(for: [paused], timeout: 10)
        card.tap()
        let status = scrollTo("detail.status", inside: "detail.scroll", in: app)
        XCTAssertEqual(status.label, "再開")
        status.tap()
        waitForLabel("休止", on: status)
        tap("tab.today", in: app)
        _ = element("today.start.\(id)", in: app)
    }

    @MainActor
    func testReviewPeriodsAndReflection() {
        let app = launch(seed: "sample")
        tap("tab.review", in: app)
        let row = first(app, prefix: "review.row.")
        let plan = String(row.identifier.dropFirst("review.row.".count))
        let starts = element("review.started.\(plan)", in: app)
        waitForLabel("始めた、3回", on: starts)
        attachScreenshot(named: "review")
        tap("review.period.previous", in: app)
        waitForLabel("始めた、5回", on: starts)
        tap("review.period.four", in: app)
        waitForLabel("始めた、16回", on: starts)
        tap("review.period.current", in: app)
        row.tap()
        waitForLabel("3回中3回", on: element("review.rates.\(plan)", in: app))
        attachScreenshot(named: "review-row-open")
        let finding = scrollTo("review.finding.\(plan)", inside: "review.scroll", in: app)
        finding.tap()
        _ = element("editor.cue", in: app)
        _ = element("editor.save", in: app)
        XCTAssertFalse(app.buttons["editor.saveAndRehearse"].exists)
        tap("editor.close", in: app)
        let reflection = scrollTo("review.reflect.\(plan)", inside: "review.scroll", in: app)
        reflection.tap()
        _ = element("reflection.question.1", in: app)
        attachScreenshot(named: "reflection-sheet")
        let note = scrollTo("reflection.note", inside: "reflection.scroll", in: app)
        note.tap()
        note.typeText("Move the book")
        scrollTo("reflection.save", inside: "reflection.scroll", in: app).tap()
        scrollTo("review.reflect.\(plan)", inside: "review.scroll", in: app).tap()
        XCTAssertEqual(element("reflection.note", in: app).value as? String, "Move the book")
    }

    @MainActor
    func testExpandedReviewShowsWeeklyChartsAndMissingAnswers() {
        let app = launch(seed: "sample")
        tap("tab.review", in: app)
        let row = first(app, prefix: "review.row.")
        let plan = String(row.identifier.dropFirst("review.row.".count))
        XCTAssertFalse(app.staticTexts["review.average.heading.\(plan)"].exists)
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "review.carryover.\(plan)").firstMatch.exists)
        row.tap()
        let chart = scrollTo("review.chart.\(plan)", inside: "review.scroll", in: app)
        waitForLabel("通知あり0回、通知なし3回", on: chart)
        let heading = scrollTo("review.average.heading.\(plan)", inside: "review.scroll", in: app)
        XCTAssertEqual(heading.label, "4問の平均")
        let empty = scrollTo("review.average.empty.\(plan)", inside: "review.scroll", in: app)
        XCTAssertEqual(empty.label, "4問の回答なし")
        let amount = scrollTo("review.amount.chart.\(plan)", inside: "review.scroll", in: app)
        waitForLabel("ページ", on: amount)
    }

    @MainActor
    func testReminderTrialShowsItsOwnDatesAndCountsAfterRelaunch() {
        let session = ["-seedSession", UUID().uuidString]
        let app = launch(seed: "sample", now: "2026-12-20T09:41:00+09:00", extra: session)
        tap("tab.review", in: app)
        let prefix = "review.reminderTrial.start."
        let start = first(app, prefix: prefix)
        let id = String(start.identifier.dropFirst(prefix.count))
        scrollTo(start.identifier, inside: "review.scroll", in: app).tap()
        let running = element("review.reminderTrial.running.\(id)", in: app)
        waitForLabel("通知なしの7日間（12月21日〜27日）", on: running)
        XCTAssertFalse(app.buttons["review.finding.\(id)"].exists)
        app.terminate()

        // 見本の「寝る準備」は開始前の7日中、結果不明が1回。表示する週から外れても数える。
        let later = launch(seed: "sample", now: "2027-02-01T09:41:00+09:00", extra: session)
        tap("tab.review", in: later)
        let keep = scrollTo("review.reminderTrial.keep.\(id)", inside: "review.scroll", in: later)
        let result = element("review.reminderTrial.result.\(id)", in: later)
        waitForLabel("開始前の7日（間引く）　機会 6回・始めた 6回", on: result)
        waitForLabel("通知なしの7日　機会 0回・始めた 0回", on: result)
        XCTAssertEqual(element("review.reminderTrial.restore.\(id)", in: later).label, "間引くに戻す")
        keep.tap()
        _ = element("review.finding.\(id)", in: later)
        XCTAssertFalse(result.exists)
    }

    @MainActor
    func testHistoryEditsAnEarlierDay() {
        let app = launch(seed: "sample")
        first(app, prefix: "today.detail.").tap()
        scrollTo("detail.history", inside: "detail.scroll", in: app).tap()
        let entry = first(app, prefix: "history.row.")
        let id = String(entry.identifier.dropFirst("history.row.".count))
        XCTAssertTrue(entry.label.contains("12月16日 水曜日"))
        attachScreenshot(named: "history")
        entry.tap()
        tap("record.result.skipped", in: app)
        scrollTo("record.save", inside: "record.scroll", in: app).tap()
        waitForLabel("確定・見送った", on: entry)
        tap("history.delete.\(id)", in: app)
        tap("history.confirmDelete", in: app)
        let removed = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: app.buttons["history.row.\(id)"])
        wait(for: [removed], timeout: 20)
    }

    @MainActor
    func testHookReceivesTestSignal() {
        let app = launch(seed: "sample")
        let card = first(app, prefix: "today.detail.")
        let plan = String(card.identifier.dropFirst("today.detail.".count))
        card.tap()
        scrollTo("detail.hooks", inside: "detail.scroll", in: app).tap()
        _ = element("hooks.recipe.manual", in: app)
        attachScreenshot(named: "hook-connections")
        scrollTo("hooks.recipe.nfc", inside: "hooks.scroll", in: app).tap()
        _ = element("hook.add", in: app)
        attachScreenshot(named: "hook-recipe")
        tap("hook.add", in: app)
        waitForLabel("未受信", on: element("hook.received", in: app))
        scrollTo("hook.test", inside: "hook.scroll", in: app).tap()
        scrollTo("hook.sendTest", inside: "hook.scroll", in: app).tap()
        waitForLabel("2026/12/17 09:41", on: element("hook.received", in: app))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        first(app, prefix: "hooks.binding.").tap()
        waitForLabel("2026/12/17 09:41", on: element("hook.received", in: app))
        tap("tab.review", in: app)
        waitForLabel("結果不明、0回", on: element("review.unknown.\(plan)", in: app))
    }

    @MainActor
    func testPendingScratchAcceptsTextWithoutATapAndClosesAfterAdding() {
        let app = launch(seed: "empty", extra: ["-pendingRoute", "scratch"])
        let field = element("scratch.text", in: app)
        // 欄を押さずに入力し、計画が一つもなくても預けられることを確かめる。
        field.typeText("Return book")
        scrollTo("scratch.add", inside: "scratch.scroll", in: app).tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 10))
        tap("today.scratch", in: app)
        XCTAssertTrue(app.staticTexts["Return book"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testCompletedRitualLetsYouResolveItsScratchNote() {
        let app = launch(seed: "sample", extra: ["-pendingRoute", "ritual"])
        waitForLabel("明かりを落とす", on: element("ritual.step", in: app))
        tap("ritual.more", in: app)
        // メニューの項目は、開き終えてから押す。
        let item = app.buttons["ritual.scratch"]
        wait(for: [expectation(for: NSPredicate(format: "hittable == true"), evaluatedWith: item)], timeout: 20)
        Thread.sleep(forTimeInterval: 1)
        item.tap()
        let field = element("scratch.text", in: app)
        field.tap()
        field.typeText("Buy milk\n")
        let resolve = first(app, prefix: "scratch.resolve.")
        let id = String(resolve.identifier.dropFirst("scratch.resolve.".count))
        tap("scratch.close", in: app)
        for step in ["明かりを落とす", "明日の服を置く", "歯を磨く"] {
            waitForLabel(step, on: element("ritual.step", in: app))
            scrollTo("ritual.complete", inside: "ritual.scroll", in: app).tap()
        }
        _ = element("record.handoff", in: app)
        let heading = app.staticTexts["この儀式の脱線メモ"]
        let note = app.staticTexts["Buy milk"]
        XCTAssertTrue(heading.waitForExistence(timeout: 10))
        XCTAssertTrue(note.waitForExistence(timeout: 10))
        let button = scrollTo("record.scratch.resolve.\(id)", inside: "record.scroll", in: app)
        waitForLabel("片づけた", on: button)
        button.tap()
        XCTAssertTrue(note.waitForNonExistence(timeout: 10))
        XCTAssertTrue(button.waitForNonExistence(timeout: 10))
        XCTAssertTrue(heading.waitForNonExistence(timeout: 10))
        _ = element("record.handoff", in: app)
    }

    @MainActor
    func testSettingsAndScratchNotes() {
        let app = launch(seed: "sample")
        tap("today.settings", in: app)
        _ = element("settings.authorization", in: app)
        XCTAssertTrue(app.staticTexts["新しい計画の通知"].firstMatch.isHittable)
        attachScreenshot(named: "settings")
        tap("settings.close", in: app)
        tap("today.scratch", in: app)
        _ = element("scratch.empty", in: app)
        let text = element("scratch.text", in: app)
        text.tap()
        text.typeText("Return book\n")
        let resolve = first(app, prefix: "scratch.resolve.")
        let id = String(resolve.identifier.dropFirst("scratch.resolve.".count))
        tap("scratch.close", in: app)
        tap("today.scratch", in: app)
        _ = first(app, prefix: "scratch.resolve.")
        attachScreenshot(named: "scratch-notes")
        resolve.tap()
        tap("scratch.resolved", in: app)
        waitForLabel("Return book", on: element("scratch.done.\(id)", in: app))
        tap("scratch.close", in: app)
        tap("today.settings", in: app)
        scrollTo("settings.delete", inside: "settings.scroll", in: app).tap()
        tap("settings.confirmDelete", in: app)
        tap("settings.close", in: app)
        _ = element("today.create.build", in: app)
        tap("today.scratch", in: app)
        _ = element("scratch.empty", in: app)
    }

    @MainActor
    func testAutoExportRunsOnLaunchAndCanBeStopped() {
        // 見本は、8日前に書いたことにして始まる。起動したときに今日の分を書く。
        let app = launch(seed: "sample", extra: ["-seedAutoExport", "working"])
        tap("today.settings", in: app)
        let last = scrollTo("settings.autoExport.last", inside: "settings.scroll", in: app)
        waitForLabel("12月17日 9:41", on: last)
        XCTAssertFalse(app.staticTexts["settings.autoExport.failure"].exists)
        attachScreenshot(named: "settings-auto-export")
        scrollTo("settings.autoExport.now", inside: "settings.scroll", in: app).tap()
        // 見本の時計は、書くたびに1分進む。
        waitForLabel("12月17日 9:42", on: last)
        XCTAssertFalse(app.staticTexts["settings.autoExport.failure"].exists)
        scrollTo("settings.autoExport.stop", inside: "settings.scroll", in: app).tap()
        waitForLabel("書き出し先を選ぶ", on: element("settings.autoExport.choose", in: app))
        XCTAssertFalse(app.staticTexts["settings.autoExport.last"].exists)
        tap("settings.close", in: app)
        _ = first(app, prefix: "today.detail.")
        XCTAssertFalse(app.staticTexts["today.autoExport"].exists)
    }

    @MainActor
    func testFailedAutoExportIsShownOnToday() {
        let app = launch(seed: "sample", extra: ["-seedAutoExport", "broken"])
        waitForLabel("自動の書き出しが7日以上できていない", on: element("today.autoExport", in: app))
        attachScreenshot(named: "today-auto-export")
        tap("today.autoExport.settings", in: app)
        let failure = scrollTo("settings.autoExport.failure", inside: "settings.scroll", in: app)
        waitForLabel("書き出せなかった：", on: failure)
        XCTAssertGreaterThan(failure.label.count, "書き出せなかった：".count)
        waitForLabel("12月9日", on: element("settings.autoExport.last", in: app))
    }

    @MainActor
    func testHeldSkeletons() {
        let targets = [
            ("today", "today"), ("today-dock-open", "today"), ("record-sheet", "record-sheet"),
            ("plans", "plans"), ("editor-cue", "editor-cue"), ("editor-summary", "editor-summary"),
            ("plan-detail", "plan-detail"), ("review-empty", "review-empty"), ("today-empty", "today"),
            ("review", "review"), ("review-row-open", "review-row-open"), ("reflection-sheet", "reflection-sheet"),
            ("history", "history"), ("hook-connections", "hook-connections"), ("hook-recipe", "hook-recipe"),
            ("settings", "settings"), ("scratch-notes", "scratch-notes"),
            ("ritual", "ritual"), ("pause", "pause")
        ]
        for (screen, key) in targets {
            let app = launch(seed: "sample", extra: ["-skeletonHold", "-skeletonPhase", "0.5", "-captureScreen", screen])
            _ = element("skeleton.\(key)", in: app)
            attachScreenshot(named: "skeleton-\(screen)")
            app.terminate()
        }
    }

}

class HookHackUITestCase: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func launch(seed: String, now: String = "2026-12-17T09:41:00+09:00", extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-seed", seed, "-now", now, "-stillBackdrop"] + extra
        app.launch()
        return app
    }

    @MainActor
    func element(_ id: String, in app: XCUIApplication,
                         file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let item = app.descendants(matching: .any).matching(identifier: id).firstMatch
        // iOS 26 では、シートを閉じたあとなどにタブバーのボタンから識別子が外れることがある。
        // 画面の表示と名前は正しいので、そのときは名前で探す。
        if let label = Self.tabLabels[id] {
            if item.waitForExistence(timeout: 5) { return item }
            let named = app.tabBars.buttons[label]
            XCTAssertTrue(named.waitForExistence(timeout: 25), id, file: file, line: line)
            return named
        }
        XCTAssertTrue(item.waitForExistence(timeout: 30), id, file: file, line: line)
        return item
    }

    private static let tabLabels = ["tab.today": "今日", "tab.plans": "計画", "tab.review": "ふりかえり"]

    @MainActor
    fileprivate func first(_ app: XCUIApplication, prefix: String,
                       file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let query = NSPredicate(format: "identifier BEGINSWITH %@", prefix)
        let item = app.buttons.matching(query).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 30), prefix, file: file, line: line)
        return item
    }

    @MainActor
    func tap(_ id: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        element(id, in: app, file: file, line: line).tap()
    }

    @MainActor
    func scrollTo(_ id: String, inside scrollID: String, in app: XCUIApplication) -> XCUIElement {
        let item = app.descendants(matching: .any).matching(identifier: id).firstMatch
        let scroll = app.scrollViews[scrollID]
        XCTAssertTrue(scroll.waitForExistence(timeout: 20))
        // 大きく弾くと目的の要素を通り過ぎる。画面の4分の1ずつ、要素のある向きへ送る。
        // キーボードが下半分を覆うことがあるので、上半分の中でつかんで動かす。
        for _ in 0..<20 {
            if item.waitForExistence(timeout: 0.4), item.isHittable { return item }
            let above = item.exists && item.frame.midY < scroll.frame.minY + scroll.frame.height * 0.25
            let from = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: above ? 0.15 : 0.4))
            let to = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: above ? 0.4 : 0.15))
            from.press(forDuration: 0.05, thenDragTo: to)
        }
        XCTAssertTrue(item.isHittable, id)
        return item
    }

    @MainActor
    func waitForLabel(_ text: String, on item: XCUIElement) {
        let changed = expectation(for: NSPredicate(format: "label CONTAINS %@", text), evaluatedWith: item)
        wait(for: [changed], timeout: 20)
    }

    @MainActor
    func attachScreenshot(named name: String) {
        // 入場とシートの遷移が落ち着いてから撮る。
        Thread.sleep(forTimeInterval: 0.6)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
