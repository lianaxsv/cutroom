import XCTest

/// Drives the real app the way someone trying it for the first time would.
final class WalkthroughTests: XCTestCase {
    private var app: XCUIApplication!
    private var shotIndex = 0

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    private func launch(_ extra: [String] = []) {
        app.launchArguments = ["-uitest", "-reset"] + extra
        app.launch()
    }

    /// Saves a screenshot when CUTROOM_SHOTS names a folder (run with TEST_RUNNER_CUTROOM_SHOTS=/some/folder).
    private func shot(_ name: String) {
        shotIndex += 1
        let image = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let folder = ProcessInfo.processInfo.environment["CUTROOM_SHOTS"] {
            let url = URL(fileURLWithPath: folder).appendingPathComponent(String(format: "%02d-%@.png", shotIndex, name))
            try? image.pngRepresentation.write(to: url)
        }
    }

    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }

    private func tab(_ name: String) {
        let button = element("tab-\(name)")
        XCTAssertTrue(button.waitForExistence(timeout: 5), "tab \(name)")
        button.tap()
    }

    private func exportAndWait(_ label: String) {
        element("exportNav").tap()
        let export = element("exportButton")
        XCTAssertTrue(export.waitForExistence(timeout: 10))
        let enabled = NSPredicate(format: "isEnabled == true")
        wait(for: [expectation(for: enabled, evaluatedWith: export)], timeout: 20)
        shot("\(label)-export")
        export.tap()
        XCTAssertTrue(element("saveToPhotos").waitForExistence(timeout: 240), "export finished for \(label)")
        XCTAssertTrue(element("share").exists)
        shot("\(label)-exported")
    }

    func testHelloWorldAndStyles() {
        launch(["-milestones"])
        XCTAssertTrue(element("helloWorld").waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Cutroom · Hello Styles"].exists)
        XCTAssertTrue(element("tab-edit").exists)
        shot("hello-world-and-styles")
    }

    func testLinkAndSwitchRecordedTakes() {
        launch()
        let project = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'project-'")).firstMatch
        XCTAssertTrue(project.waitForExistence(timeout: 20))
        project.tap()
        tab("story")
        app.swipeUp()
        XCTAssertTrue(element("linkTakes").waitForExistence(timeout: 5))
        element("linkTakes").tap()
        element("confirmLinkTakes").tap()
        let second = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'recorded-take-2-'")).firstMatch
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        if !second.isHittable { app.swipeUp() }
        second.tap()
        XCTAssertTrue(second.isSelected)
        tab("edit")
        tab("story")
        if !second.isHittable { app.swipeUp() }
        XCTAssertTrue(second.isSelected)
        shot("recorded-take-selected")
        tab("compare")
        app.swipeUp()
        let change = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'change-take-'")).firstMatch
        for _ in 0..<5 where !change.isHittable { app.swipeUp() }
        XCTAssertTrue(change.exists)
        change.tap()
        XCTAssertFalse(change.isSelected)
    }

    func testSampleWalkthrough() {
        launch()
        let project = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'project-'")).firstMatch
        XCTAssertTrue(project.waitForExistence(timeout: 20), "the sample project appears on first launch")
        shot("room")
        project.tap()

        // Edit: play, pause, open a suggestion and keep it, undo.
        let play = element("playPause")
        XCTAssertTrue(play.waitForExistence(timeout: 10))
        play.tap()
        sleep(2)
        play.tap()
        shot("edit")
        let suggestion = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'seg-' AND label BEGINSWITH '❙❙'")).firstMatch
        XCTAssertTrue(suggestion.waitForExistence(timeout: 5), "a pause chip is in the transcript")
        suggestion.tap()
        let keep = element("popover-Keep it")
        XCTAssertTrue(keep.waitForExistence(timeout: 5))
        shot("edit-popover")
        element("popover-Cut").tap()
        XCTAssertTrue(app.buttons["Undo"].waitForExistence(timeout: 5))
        app.buttons["Undo"].tap()

        // Review: decide every card, alternating, with one swipe.
        tab("review")
        let card = element("reviewCard")
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        shot("review")
        card.swipeRight()
        var guardCount = 0
        while element("reviewCut").waitForExistence(timeout: 1.5), guardCount < 30 {
            (guardCount % 2 == 0 ? element("reviewCut") : element("reviewKeep")).tap()
            guardCount += 1
        }
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'suggestions reviewed'")).firstMatch.waitForExistence(timeout: 5))
        // Cutting a pause the style would have kept taught this project: its chip says so.
        XCTAssertTrue(app.buttons["Pauses, Tightest"].exists, "the Pauses chip follows the correction")
        shot("review-done")

        // Story: drag the last visible beat onto the second, then pick the cold open.
        tab("story")
        let beats = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'beat-'"))
        XCTAssertGreaterThanOrEqual(beats.count, 3)
        let before = (0..<beats.count).map { beats.element(boundBy: $0).identifier }
        beats.element(boundBy: 2).press(forDuration: 1.0, thenDragTo: beats.element(boundBy: 1), withVelocity: .slow, thenHoldForDuration: 0.6)
        // The drop animates, so give the new order a moment to land.
        var after = before
        for _ in 0..<10 where after == before {
            usleep(400_000)
            after = (0..<beats.count).map { beats.element(boundBy: $0).identifier }
        }
        XCTAssertNotEqual(before, after, "dragging a beat reorders the storyboard")
        shot("story-reordered")
        app.swipeUp()
        let take2 = element("take2")
        if take2.waitForExistence(timeout: 3) {
            take2.tap()
            XCTAssertTrue(take2.isSelected)
            shot("story-take2")
        }

        // Pacing: drag two handles up.
        tab("pacing")
        let handles = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'pace-' AND enabled == true"))
        XCTAssertGreaterThanOrEqual(handles.count, 1)
        for index in 0..<handles.count {
            let handle = handles.element(boundBy: index)
            let start = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -45)))
        }
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Reset to pause preferences'")).firstMatch.waitForExistence(timeout: 5), "a pause adjustment changed")
        shot("pacing")

        // Compare: both players and the list are there; switch one change off and on.
        tab("compare")
        XCTAssertTrue(element("compare-Original").waitForExistence(timeout: 5))
        XCTAssertTrue(element("compare-Edited").exists)
        shot("compare")
        let change = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'change-'")).firstMatch
        XCTAssertTrue(change.waitForExistence(timeout: 5))
        change.tap()
        change.tap()

        // Export, save to Photos (allowing the system prompt the first time), then back to the Room.
        exportAndWait("sample")
        element("saveToPhotos").tap()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Allow'")).firstMatch
        if allow.waitForExistence(timeout: 6) { allow.tap() }
        XCTAssertTrue(app.buttons["Saved"].waitForExistence(timeout: 20), "the export was added to Photos")
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Next project'")).firstMatch.tap()
        XCTAssertTrue(element("newCut").waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'exported'")).firstMatch.waitForExistence(timeout: 5))
        shot("room-after")

        // Relaunch without reset: the project and its edit are still there.
        app.terminate()
        app.launchArguments = ["-uitest"]
        app.launch()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'exported'")).firstMatch.waitForExistence(timeout: 10), "the edit survives a relaunch")
    }

    /// The smaller paths: style sheet, cutting a line by hand, cutting everything, rename, delete.
    func testEdgesOfTheApp() {
        launch()
        let project = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'project-'")).firstMatch
        XCTAssertTrue(project.waitForExistence(timeout: 20))

        // Style can be edited directly.
        app.buttons["Asides, Trim"].tap()
        XCTAssertTrue(app.navigationBars["Style for new cuts"].waitForExistence(timeout: 5))
        app.buttons["Keep"].firstMatch.tap()
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["Asides, Keep"].waitForExistence(timeout: 5))

        // Rename from the long-press menu.
        project.press(forDuration: 1.0)
        app.buttons["Rename"].tap()
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(" 2")
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label ENDSWITH ' 2'")).firstMatch.waitForExistence(timeout: 5))

        // Cut a line by hand, then cut every line: the app says so instead of breaking.
        project.tap()
        XCTAssertTrue(element("playPause").waitForExistence(timeout: 10))
        let lines = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'seg-' AND NOT (label BEGINSWITH '❙❙')"))
        XCTAssertGreaterThan(lines.count, 2)
        lines.element(boundBy: 0).press(forDuration: 0.7)
        shot("edges-after-hold")
        XCTAssertTrue(element("popover-Cut").waitForExistence(timeout: 5))
        element("popover-Cut").tap()
        XCTAssertTrue(app.buttons["Undo"].waitForExistence(timeout: 5))
        shot("edges-manual-cut")

        // Correct the wording of a line. The text changes; nothing else does.
        lines.element(boundBy: 1).press(forDuration: 0.7)
        XCTAssertTrue(element("correctTranscript").waitForExistence(timeout: 5))
        element("correctTranscript").tap()
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        shot("edges-edit-text")
        editor.tap()
        editor.typeText(" Corrected")
        app.buttons["Save"].tap()
        // The cursor starts at the front of the line, so the typed word joins its first word.
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Corrected'")).firstMatch.waitForExistence(timeout: 5),
                      "the corrected text shows in the transcript")
        XCTAssertTrue(element("playPause").isHittable, "the editor is usable again after the sheet closes")
        shot("edges-text-corrected")

        // The style sheet opened from a chip changes this cut only.
        app.buttons["Pauses, Tight"].tap()
        XCTAssertTrue(app.navigationBars["This cut’s style"].waitForExistence(timeout: 5))
        app.buttons["Tightest"].firstMatch.tap()
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["Pauses, Tightest"].waitForExistence(timeout: 5))
        tab("compare")
        var guardCount = 0
        while guardCount < 60 {
            let off = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'change-' AND isSelected == false AND isEnabled == true")).firstMatch
            guard off.exists else { break }
            if !off.isHittable { app.swipeUp() }
            if off.isHittable { off.tap() }
            guardCount += 1
        }
        tab("edit")
        shot("edges-after-cutting-suggestions")
        // Switching tabs quickly while it plays must not break anything.
        element("playPause").tap()
        for name in ["review", "story", "pacing", "compare", "edit", "story", "edit"] { tab(name) }
        element("playPause").tap()

        // Leave and delete, with a confirmation. The Room's own style was not changed by the chip sheet.
        app.buttons["Back to Room"].tap()
        XCTAssertTrue(project.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Pauses, Tight"].exists, "editing one cut's style leaves the default for new cuts alone")
        project.press(forDuration: 1.0)
        app.buttons["Delete"].tap()
        let confirm = app.buttons.matching(NSPredicate(format: "label == 'Delete'")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        shot("edges-delete-confirm")
        confirm.tap()
        XCTAssertTrue(app.staticTexts["No projects yet"].waitForExistence(timeout: 5))
        shot("edges-empty-room")

        // The sample can be brought back from New cut.
        element("newCut").tap()
        app.buttons["Add the sample project"].tap()
        XCTAssertTrue(element("playPause").waitForExistence(timeout: 20))
    }

    /// Imports each video named in CUTROOM_TEST_VIDEOS (paths separated by ":") and takes it through every tab and an export.
    /// Run with TEST_RUNNER_CUTROOM_TEST_VIDEOS=/a.mp4:/b.mov. Skipped when the variable is not set.
    func testImportedVideos() throws {
        guard let list = ProcessInfo.processInfo.environment["CUTROOM_TEST_VIDEOS"], !list.isEmpty else {
            throw XCTSkip("Set TEST_RUNNER_CUTROOM_TEST_VIDEOS to run this.")
        }
        for path in list.split(separator: ":").map(String.init) {
            let label = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            launch(["-importPath", path])
            let open = element("openFirstCut")
            XCTAssertTrue(open.waitForExistence(timeout: 20))
            wait(for: [expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: open)], timeout: 180)
            shot("\(label)-imported")
            open.tap()
            let play = element("playPause")
            XCTAssertTrue(play.waitForExistence(timeout: 15), "\(label) opens in the editor")
            play.tap()
            sleep(3)
            play.tap()
            shot("\(label)-edit")
            for name in ["review", "story", "pacing", "compare"] {
                tab(name)
                sleep(1)
                shot("\(label)-\(name)")
            }
            exportAndWait(label)
            app.terminate()
        }
    }
}


