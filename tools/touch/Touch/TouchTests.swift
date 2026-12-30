import XCTest

/// Drives the installed mathdb app with real touches: open card mode, circle the front,
/// tap the Back slot, circle the back. Screenshots land in $OUT.
final class TouchTests: XCTestCase {
    let out = ProcessInfo.processInfo.environment["OUT"] ?? "/tmp"
    var app: XCUIApplication!

    func snap(_ name: String) {
        let data = XCUIScreen.main.screenshot().pngRepresentation
        try? data.write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
    }

    func point(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }

    /// A drag from one corner to the other: the circle's bounds are the rect between them.
    func circle(_ from: (CGFloat, CGFloat), _ to: (CGFloat, CGFloat)) {
        point(from.0, from.1).press(forDuration: 0.05, thenDragTo: point(to.0, to.1), withVelocity: 300, thenHoldForDuration: 0.05)
    }

    func testCircleFrontThenBack() throws {
        app = XCUIApplication(bundleIdentifier: "com.ravonhenson.mathdb")
        app.launchArguments = ["-uiScenario", "pdf-touch"] + (ProcessInfo.processInfo.environment["PENCIL"] == "1" ? ["-fingerIsPencil"] : [])
        app.launch()
        sleep(6)
        snap("0-open")
        let env = ProcessInfo.processInfo.environment
        func coords(_ key: String, _ fallback: [CGFloat]) -> [CGFloat] {
            env[key].flatMap { $0.isEmpty ? nil : $0 }.map { $0.split(separator: ",").map { CGFloat(Double($0)!) } } ?? fallback
        }
        let f = coords("FRONT", [80, 290, 540, 315])
        circle((f[0], f[1]), (f[2], f[3]))
        sleep(2)
        snap("1-front")
        let back = app.descendants(matching: .any)["Back side"].firstMatch
        if back.exists { back.tap() } else { point(410, 950).tap() }
        sleep(1)
        snap("2-back-picked")
        let b = coords("BACK", [80, 205, 300, 240])
        circle((b[0], b[1]), (b[2], b[3]))
        sleep(2)
        snap("3-back")
    }
}

/// The Notes list's folders with real touches: the New Folder alert, the context menu,
/// New Folder from it, Rename, and Move Up.
final class FolderTouchTests: XCTestCase {
    let out = ProcessInfo.processInfo.environment["OUT"] ?? "/tmp"
    var app: XCUIApplication!

    func snap(_ name: String) {
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(out)/folders-\(name).png"))
    }

    func element(_ label: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    func header(_ label: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "\(label), ")).firstMatch
    }

    func testFolders() throws {
        app = XCUIApplication(bundleIdentifier: "com.ravonhenson.mathdb")
        app.launchArguments = ["-uiScenario", "folders-touch"]
        app.launch()
        XCTAssertTrue(element("Vectors").waitForExistence(timeout: 15), "the list shows")
        sleep(1)

        // New Folder: the real alert, typed into.
        app.buttons["New Folder"].firstMatch.tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "New Folder asks for a name")
        XCTAssertFalse(app.alerts.buttons["Create"].isEnabled, "Create waits for a name")
        field.typeText("Linear Algebra")
        snap("1-alert")
        app.alerts.buttons["Create"].tap()
        XCTAssertTrue(header("Linear Algebra").waitForExistence(timeout: 5), "the folder shows")
        XCTAssertTrue(element("Linear Algebra, 0 items").exists, "empty to start")

        // Context menu → Move to Folder → the folder.
        element("Limits").press(forDuration: 1.2)
        let moveMenu = app.buttons["Move to Folder"].firstMatch
        XCTAssertTrue(moveMenu.waitForExistence(timeout: 5), "holding a note shows Move to Folder")
        snap("3-menu")
        moveMenu.tap()
        let choice = app.buttons["Linear Algebra"].firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 5), "which lists the folders")
        choice.tap()
        XCTAssertTrue(element("Linear Algebra, 1 item").waitForExistence(timeout: 5), "Limits is filed from the menu")
        snap("2-filed")

        // Context menu → Move to Folder → New Folder…: the alert, after the menu closes.
        // (Swiping a row left in the overlaid list closes the list, the system's gesture,
        // so the swipe's Move isn't reachable here; scenarios cover its sheet.)
        element("5 pages").press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Move to Folder"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["Move to Folder"].firstMatch.tap()
        let newFolder = app.buttons["New Folder\u{2026}"].firstMatch
        XCTAssertTrue(newFolder.waitForExistence(timeout: 5), "Move to Folder offers New Folder")
        newFolder.tap()
        let newField = app.alerts.textFields.firstMatch
        XCTAssertTrue(newField.waitForExistence(timeout: 5), "the New Folder alert opens from the menu")
        newField.typeText("Calculus I")
        snap("4-new-from-menu")
        app.alerts.buttons["Create"].tap()
        XCTAssertTrue(element("Calculus I, 1 item").waitForExistence(timeout: 5), "the PDF goes into the new folder")

        // Rename from the folder's … menu.
        element("Linear Algebra Options").tap()
        let rename = app.buttons["Rename\u{2026}"].firstMatch
        XCTAssertTrue(rename.waitForExistence(timeout: 5), "the folder's … menu has Rename")
        rename.tap()
        let renameField = app.alerts.textFields.firstMatch
        XCTAssertTrue(renameField.waitForExistence(timeout: 5))
        XCTAssertEqual(renameField.value as? String, "Linear Algebra", "Rename starts from the name")
        renameField.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 20) + "Algebra")
        app.alerts.buttons["Rename"].tap()
        XCTAssertTrue(header("Algebra").waitForExistence(timeout: 5), "renamed")

        // Reorder from the … menu: Calculus I moves above Algebra.
        XCTAssertGreaterThan(header("Calculus I").frame.minY, header("Algebra").frame.minY, "Calculus I starts below Algebra")
        element("Calculus I Options").tap()
        let up = app.buttons["Move Up"].firstMatch
        XCTAssertTrue(up.waitForExistence(timeout: 5), "the folder's … menu has Move Up")
        up.tap()
        sleep(1)
        XCTAssertLessThan(header("Calculus I").frame.minY, header("Algebra").frame.minY, "Move Up reorders it")
        snap("5-final")
    }
}

/// Not a test: walks the card flow on whatever store the simulator has (the user's
/// copied store), screenshotting each step, without rating or changing anything.
final class TourTests: XCTestCase {
    let out = ProcessInfo.processInfo.environment["OUT"] ?? "/tmp"
    var app: XCUIApplication!
    var step = 0

    func snap(_ name: String, wait: UInt32 = 2) {
        sleep(wait)
        step += 1
        let file = String(format: "%@/tour-%02d-%@.png", out, step, name)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: file))
    }

    func tapIfThere(_ query: XCUIElementQuery, _ label: String) -> Bool {
        let element = query[label].firstMatch
        guard element.waitForExistence(timeout: 4) else { return false }
        element.tap()
        return true
    }

    func testTour() throws {
        app = XCUIApplication(bundleIdentifier: "com.ravonhenson.mathdb")
        app.launch()
        snap("launch")

        _ = tapIfThere(app.buttons, "Study")
        snap("study-home")

        // The set from the PDF: its row mentions "Mathematics".
        let setRow = app.buttons.containing(NSPredicate(format: "label CONTAINS 'Mathematics'")).firstMatch
        if setRow.waitForExistence(timeout: 4) { setRow.tap() } else { app.cells.element(boundBy: 1).tap() }
        snap("set-detail")

        let theorem = app.buttons.containing(NSPredicate(format: "label CONTAINS 'Theorem'")).firstMatch
        if theorem.waitForExistence(timeout: 4) { theorem.tap() }
        snap("set-detail-selected")
        snap("set-detail-selected-3s", wait: 3)

        if tapIfThere(app.buttons, "Edit") {
            snap("card-editor", wait: 3)
            app.swipeUp()
            snap("card-editor-scrolled")
            _ = tapIfThere(app.buttons, "Cancel")
        }

        _ = tapIfThere(app.buttons, "Set Options")
        snap("set-options")
        if tapIfThere(app.buttons, "Advanced") {
            snap("set-options-advanced")
            app.navigationBars["Advanced"].buttons.element(boundBy: 0).tap()
        }
        _ = tapIfThere(app.buttons, "Cancel")

        if tapIfThere(app.buttons, "Study Now") {
            snap("study-front-at-once", wait: 0)
            snap("study-front")
            _ = tapIfThere(app.buttons, "Show Answer")
            snap("study-back-at-once", wait: 0)
            snap("study-back", wait: 1)
            snap("study-back-3s")
            _ = tapIfThere(app.buttons, "Done")
        }

        // Back to the Study home for Study All Due.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        if tapIfThere(app.buttons, "Study All Due") {
            snap("study-all-front", wait: 1)
            _ = tapIfThere(app.buttons, "Show Answer")
            snap("study-all-back", wait: 1)
            _ = tapIfThere(app.buttons, "Done")
        }

        _ = tapIfThere(app.buttons, "Notes")
        snap("notes")
        _ = tapIfThere(app.buttons, "Make Cards")
        snap("make-cards")
    }
}

/// Writes on the real store copy, a finger standing in for the Pencil: in a note, then on
/// a study card's work area. Read-only apart from the ink (the note's ink is undone).
final class WritingTests: XCTestCase {
    let out = ProcessInfo.processInfo.environment["OUT"] ?? "/tmp"
    var app: XCUIApplication!

    func snap(_ name: String, wait: UInt32 = 2) {
        sleep(wait)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(out)/write-\(name).png"))
    }

    func stroke(_ points: [(CGFloat, CGFloat)]) {
        let w = app.windows.firstMatch
        func p(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
            w.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
        }
        for i in 0..<(points.count - 1) where i == 0 {
            p(points[i].0, points[i].1).press(forDuration: 0.05, thenDragTo: p(points[i + 1].0, points[i + 1].1),
                                              withVelocity: 250, thenHoldForDuration: 0.05)
        }
    }

    /// "x = 2" in big letters at y.
    func writeX(at y: CGFloat) {
        stroke([(100, y), (150, y + 60)])
        stroke([(150, y), (100, y + 60)])
        stroke([(190, y + 20), (240, y + 20)])
        stroke([(190, y + 40), (240, y + 40)])
        stroke([(280, y), (330, y + 60)])
    }

    func testWriting() throws {
        app = XCUIApplication(bundleIdentifier: "com.ravonhenson.mathdb")
        app.launchArguments = ["-fingerIsPencil"]
        app.launch()
        let notes = app.buttons["Notes"].firstMatch; if notes.waitForExistence(timeout: 5) { notes.tap() }
        snap("note-before")
        writeX(at: 500)
        snap("note-after-2s")
        snap("note-after-8s", wait: 6)
        if app.buttons["Undo"].exists { for _ in 0..<5 { app.buttons["Undo"].tap() } }

        app.buttons["Study"].firstMatch.tap()
        if app.buttons["Study All Due"].waitForExistence(timeout: 4) {
            app.buttons["Study All Due"].tap()
            sleep(2)
            writeX(at: 900)
            snap("study-after-2s")
            snap("study-after-8s", wait: 6)
            if app.buttons["Done"].exists { app.buttons["Done"].tap() }
        }
    }
}
