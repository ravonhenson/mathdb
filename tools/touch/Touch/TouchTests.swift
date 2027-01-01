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

/// Writes three strokes on a PDF page and erases them in one drag, a finger standing in
/// for the Pencil. Undo then has exactly four steps: the erase and the three strokes.
final class EraseTouchTests: XCTestCase {
    let out = ProcessInfo.processInfo.environment["OUT"] ?? "/tmp"
    var app: XCUIApplication!

    func snap(_ name: String) {
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(out)/erase-\(name).png"))
    }

    func drag(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat) {
        func p(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
        }
        p(x1, y1).press(forDuration: 0.05, thenDragTo: p(x2, y2), withVelocity: 250, thenHoldForDuration: 0.05)
        sleep(1)
    }

    func testEraseThreeStrokesInOneDrag() throws {
        app = XCUIApplication(bundleIdentifier: "com.ravonhenson.mathdb")
        app.launchArguments = ["-uiScenario", "pdf-erase-touch", "-fingerIsPencil"]
        app.launch()
        let pen = app.segmentedControls.buttons["Pen"].firstMatch
        XCTAssertTrue(pen.waitForExistence(timeout: 20), "the reader shows its tools")
        sleep(4) // The scenario is still opening the PDF; a tap before that is lost.
        pen.tap(); sleep(1)
        XCTAssertTrue(pen.isSelected, "tapping Pen picks it")
        for x in [200, 300, 400] as [CGFloat] { drag(x, 450, x, 560) }
        snap("1-written")
        let undo = app.buttons["Undo"].firstMatch, redo = app.buttons["Redo"].firstMatch
        XCTAssertTrue(undo.isEnabled, "writing can be undone")

        app.segmentedControls.buttons["Eraser"].firstMatch.tap()
        drag(150, 505, 450, 505)
        snap("2-erased")
        undo.tap(); sleep(1)
        snap("3-undone")
        XCTAssertTrue(redo.isEnabled, "the erase can be redone")
        redo.tap(); sleep(1)
        snap("4-redone")
        for _ in 0..<3 { undo.tap() }
        sleep(1)
        XCTAssertTrue(undo.isEnabled, "the erase was one step: a stroke is left to undo after three")
        undo.tap(); sleep(1)
        XCTAssertFalse(undo.isEnabled, "and nothing after four")
        snap("5-all-undone")
    }
}

/// Circles a sentence with the Circle tool and asks Claude (a stand-in) about it; highlights
/// a word and deletes it from the list with a swipe.
final class AskTouchTests: XCTestCase {
    let out = ProcessInfo.processInfo.environment["OUT"] ?? "/tmp"
    var app: XCUIApplication!

    func snap(_ name: String) {
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(out)/ask-\(name).png"))
    }

    func open(_ scenario: String) {
        app = XCUIApplication(bundleIdentifier: "com.ravonhenson.mathdb")
        app.launchArguments = ["-uiScenario", scenario, "-fingerIsPencil"]
        app.launch()
        XCTAssertTrue(app.segmentedControls.buttons["Circle"].firstMatch.waitForExistence(timeout: 20), "the reader shows its tools")
        sleep(4) // The scenario is still opening the PDF; a tap before that is lost.
        let close = app.buttons["Close"].firstMatch
        if close.exists { close.tap(); sleep(1) }
    }

    func p(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }

    func testAskClaude() throws {
        open("pdf-chat-touch")
        let ask = app.segmentedControls.buttons["Circle"].firstMatch
        ask.tap(); sleep(1)
        XCTAssertTrue(ask.isSelected, "tapping Circle picks it")
        p(70, 180).press(forDuration: 0.05, thenDragTo: p(480, 330), withVelocity: 300, thenHoldForDuration: 0.05)
        let remove = app.buttons["Remove"].firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 5), "circling opens Claude with that part")
        sleep(1)
        app.typeText("What is this")
        snap("1-circled")
        app.buttons["Send"].firstMatch.tap()
        let reply = app.webViews.staticTexts.matching(NSPredicate(format: "label CONTAINS 'cross product of two'")).firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 15), "the reply shows")
        XCTAssertFalse(remove.exists, "the part went with the message")
        sleep(1)
        snap("2-replied")

        // Selected text goes along without a button, and outlasts typing.
        app.segmentedControls.buttons["Select"].firstMatch.tap(); sleep(1)
        p(80, 216).press(forDuration: 1)
        let quote = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Asking about the selected text'")).firstMatch
        XCTAssertTrue(quote.waitForExistence(timeout: 5), "the box shows the selected text")
        app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Message to Claude'")).firstMatch.tap()
        sleep(1)
        app.typeText("And this")
        sleep(1)
        snap("5-selection")
        XCTAssertTrue(quote.exists, "it's still selected while typing")
    }

    func testHighlightAndDelete() throws {
        open("pdf-erase-touch")
        p(150, 318).press(forDuration: 1)
        let highlight = app.buttons["Highlight"].firstMatch
        XCTAssertTrue(highlight.waitForExistence(timeout: 5), "holding a word selects it")
        snap("3-selected")
        highlight.tap(); sleep(1)
        app.buttons["PDF"].firstMatch.tap()
        let item = app.buttons["Highlights"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), "the PDF menu has the list")
        item.tap()
        XCTAssertTrue(app.navigationBars["Highlights"].waitForExistence(timeout: 5), "it opens")
        sleep(1)
        snap("4-list")
        app.collectionViews.cells.firstMatch.swipeLeft()
        let delete = app.buttons["Delete"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 5), "swiping shows Delete")
        delete.tap()
        XCTAssertTrue(app.staticTexts["No Highlights"].waitForExistence(timeout: 5), "and deletes it")
    }
}

/// Looks things up in a book with real touches: a section from Contents, then a search
/// typed into the toolbar and a result picked from the list.
final class BookTouchTests: XCTestCase {
    let out = ProcessInfo.processInfo.environment["OUT"] ?? "/tmp"
    var app: XCUIApplication!

    func snap(_ name: String) {
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(out)/book-\(name).png"))
    }

    func lookUp(section: String, page: String, query: String) {
        app.buttons["PDF"].firstMatch.tap()
        let contents = app.buttons["Contents"].firstMatch
        XCTAssertTrue(contents.waitForExistence(timeout: 5), "the PDF menu has Contents")
        contents.tap()
        let row = app.buttons["\(section), page \(page)"].firstMatch
        XCTAssertTrue(app.navigationBars["Contents"].waitForExistence(timeout: 5), "it opens")
        sleep(2)
        snap("1-contents")
        for _ in 0..<12 where !row.isHittable { app.collectionViews.firstMatch.swipeUp() }
        row.tap()
        sleep(2)
        snap("2-section")
        XCTAssertFalse(app.navigationBars["Contents"].exists, "tapping a section closes the list")
        let pill = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Page \(page) (")).firstMatch
        XCTAssertTrue(pill.exists, "and goes to its printed page")

        app.buttons["Search"].firstMatch.tap()
        sleep(1)
        app.typeText(query + "\n")
        let all = app.buttons["Show All"].firstMatch
        XCTAssertTrue(all.waitForExistence(timeout: 30), "the search finds something")
        sleep(1)
        snap("3-searched")
        all.tap()
        sleep(2)
        snap("4-results")
        app.collectionViews.firstMatch.cells.element(boundBy: 0).tap()
        sleep(2)
        snap("5-found")
        XCTAssertFalse(app.navigationBars.matching(NSPredicate(format: "identifier ENDSWITH 'Results'")).firstMatch.exists, "tapping a result closes the list")
    }

    func testLookUp() throws {
        app = XCUIApplication(bundleIdentifier: "com.ravonhenson.mathdb")
        app.launchArguments = ["-uiScenario", "pdf-book-touch"]
        app.launch()
        XCTAssertTrue(app.segmentedControls.buttons["Circle"].firstMatch.waitForExistence(timeout: 20), "the reader shows its tools")
        sleep(4) // The scenario is still opening the PDF; a tap before that is lost.
        lookUp(section: "1.1 Products", page: "2", query: "vectors")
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

/// Talks to Claude (a stand-in) with real touches and the keyboard: the field stays above
/// the keyboard, the page still scrolls beside the conversation, and the menu works.
final class ChatTouchTests: XCTestCase {
    let out = ProcessInfo.processInfo.environment["OUT"] ?? "/tmp"
    var app: XCUIApplication!

    func snap(_ name: String) {
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(out)/chat-\(name).png"))
    }

    func testChat() throws {
        app = XCUIApplication(bundleIdentifier: "com.ravonhenson.mathdb")
        app.launchArguments = ["-uiScenario", "pdf-chat-touch"]
        app.launch()
        XCTAssertTrue(app.segmentedControls.buttons["Circle"].firstMatch.waitForExistence(timeout: 20), "the reader shows its tools")
        sleep(4)
        let close = app.buttons["Close"].firstMatch
        if !close.exists { app.buttons["Claude"].firstMatch.tap() }
        XCTAssertTrue(close.waitForExistence(timeout: 5), "the conversation opens beside the page")
        // At the largest text sizes the toolbar itself has no room for Make Cards.
        let isLargeText = ProcessInfo.processInfo.environment["LARGE_TEXT"] == "1"
        XCTAssertTrue(app.segmentedControls.buttons["Circle"].firstMatch.isHittable
                      && (isLargeText || app.descendants(matching: .any)["Make Cards"].firstMatch.isHittable), "every tool still has its place")
        let field = app.descendants(matching: .any).matching(NSPredicate(
            format: "label == 'Message to Claude' AND elementType IN {%d, %d}",
            XCUIElement.ElementType.textView.rawValue, XCUIElement.ElementType.textField.rawValue)).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "there's a field")
        field.tap()
        sleep(1)
        app.typeText("What does the cross product give, and why is it perpendicular?")
        sleep(1)
        snap("1-typing")
        let keyboard = app.keyboards.firstMatch
        // Off screen when the simulator has a hardware keyboard.
        if keyboard.exists, keyboard.frame.minY < app.frame.maxY - 50 {
            XCTAssertLessThanOrEqual(field.frame.maxY, keyboard.frame.minY, "the field is above the keyboard")
        } else {
            print("no keyboard on screen")
        }
        app.buttons["Send"].firstMatch.tap()
        let copy = app.webViews.buttons["Copy reply"].firstMatch
        XCTAssertTrue(copy.waitForExistence(timeout: 20), "the reply finishes and can be copied")
        sleep(1)
        snap("2-replied")
        for _ in 0..<6 where !copy.isHittable { app.webViews.firstMatch.swipeUp() }
        copy.tap()
        XCTAssertTrue(app.webViews.buttons["Copied"].firstMatch.waitForExistence(timeout: 2), "Copy copies")
        snap("3-end")

        let page = app.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.4))
        page.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.15)))
        XCTAssertTrue(copy.exists, "the page scrolls with the conversation open")

        let handle = app.descendants(matching: .any)["Resize Panel"].firstMatch
        let before = close.frame.maxX - handle.frame.midX
        let grip = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        grip.press(forDuration: 0.1, thenDragTo: grip.withOffset(CGVector(dx: 30, dy: 0)))
        sleep(1)
        let after = close.frame.maxX - handle.frame.midX
        XCTAssertEqual(before - after, 30, accuracy: 15, "dragging the line resizes the conversation")
        let moved = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        moved.press(forDuration: 0.1, thenDragTo: moved.withOffset(CGVector(dx: -30, dy: 0)))

        app.buttons["Conversations"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Conversations"].waitForExistence(timeout: 5), "the title opens the conversations")
        sleep(1)
        snap("4-conversations")
        app.collectionViews.buttons.firstMatch.tap()
        sleep(1)
        app.buttons["New Conversation"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Quiz Me"].firstMatch.waitForExistence(timeout: 5) && !copy.exists, "a new conversation starts empty, with suggestions")
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)
        snap("5-landscape")
        XCUIDevice.shared.orientation = .portrait
        sleep(2)
        close.tap()
        XCTAssertTrue(app.buttons["Claude"].firstMatch.waitForExistence(timeout: 5) && !field.exists, "Close closes it")
    }
}

/// Makes postils with real touches: on a page, written with the "Pencil", opened again from
/// its marker in the margin; then on a held word, and deleted from the list.
final class PostilTouchTests: XCTestCase {
    let out = ProcessInfo.processInfo.environment["OUT"] ?? "/tmp"
    var app: XCUIApplication!

    func snap(_ name: String) {
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(out)/postil-\(name).png"))
    }

    func p(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }

    func testPostils() throws {
        app = XCUIApplication(bundleIdentifier: "com.ravonhenson.mathdb")
        app.launchArguments = ["-uiScenario", "pdf-postil-touch", "-fingerIsPencil"]
        app.launch()
        let make = app.buttons["Make Postil"].firstMatch
        XCTAssertTrue(make.waitForExistence(timeout: 20), "the toolbar has Make Postil")
        sleep(4) // The scenario is still opening the PDF; a tap before that is lost.
        let close = app.buttons["Close"].firstMatch
        if close.exists { close.tap(); sleep(1) }
        snap("0-open")

        make.tap()
        let done = app.buttons["Done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 5), "it opens a postil")
        sleep(1)
        let size = app.frame.size
        let x = size.width * 0.72, y = size.height * 0.5
        p(x, y).press(forDuration: 0.05, thenDragTo: p(x + 70, y + 70), withVelocity: 300, thenHoldForDuration: 0.05)
        p(x + 70, y).press(forDuration: 0.05, thenDragTo: p(x, y + 70), withVelocity: 300, thenHoldForDuration: 0.05)
        sleep(3)
        snap("1-written")
        XCTAssertTrue(app.buttons["Undo"].exists)
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5), "Done closes it")
        sleep(1)
        snap("2-marker")

        // The marker: 17 points in from the page's right and top edges, at the page's zoom.
        let marker = (ProcessInfo.processInfo.environment["MARKER"] ?? "").split(separator: ",").compactMap { Double($0) }
        guard marker.count == 2 else { return XCTFail("set MARKER=x,y from postil-2-marker.png") }
        p(marker[0], marker[1]).tap()
        XCTAssertTrue(done.waitForExistence(timeout: 5), "tapping the marker opens it")
        sleep(1)
        snap("3-reopened")
        done.tap(); sleep(1)

        p(130, 248).press(forDuration: 1)
        let onText = app.buttons["Postil"].firstMatch
        XCTAssertTrue(onText.waitForExistence(timeout: 5), "holding a word offers a postil on it")
        snap("4-selected")
        onText.tap()
        XCTAssertTrue(done.waitForExistence(timeout: 5), "it opens")
        app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Postil Text'")).firstMatch.tap()
        sleep(1)
        app.typeText("Typed with the keyboard")
        snap("5-typed")
        done.tap(); sleep(1)

        app.buttons["Postils"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["2 in this book"].waitForExistence(timeout: 5)
                      || app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '2 in this book'")).firstMatch.exists, "the list has both")
        sleep(1)
        snap("6-list")
        app.collectionViews.cells.containing(NSPredicate(format: "label CONTAINS 'Typed with'")).firstMatch.swipeLeft()
        let delete = app.buttons["Delete"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 5), "swiping shows Delete")
        delete.tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '1 in this book'")).firstMatch
            .waitForExistence(timeout: 5), "and deletes it")
    }
}

/// The book, its postils and Claude together, with real touches: the lines between them
/// drag, the Layout menu rearranges them, and full screen works upright and sideways.
final class WorkspaceTouchTests: XCTestCase {
    let out = ProcessInfo.processInfo.environment["OUT"] ?? "/tmp"
    var app: XCUIApplication!

    override func tearDown() { XCUIDevice.shared.orientation = .portrait }

    func snap(_ name: String) {
        sleep(1)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(out)/workspace-\(name).png"))
    }

    func element(_ label: String) -> XCUIElement { app.descendants(matching: .any)[label].firstMatch }

    func drag(_ label: String, by offset: CGVector) -> CGVector {
        let handle = element(label), before = handle.frame
        let grip = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        grip.press(forDuration: 0.1, thenDragTo: grip.withOffset(offset))
        sleep(1)
        return CGVector(dx: handle.frame.midX - before.midX, dy: handle.frame.midY - before.midY)
    }

    func testWorkspace() throws {
        app = XCUIApplication(bundleIdentifier: "com.ravonhenson.mathdb")
        app.launchArguments = ["-uiScenario", "pdf-chat-touch"]
        app.launch()
        XCTAssertTrue(app.buttons["Layout"].firstMatch.waitForExistence(timeout: 20), "the toolbar has Layout")
        sleep(4)
        if app.buttons["Claude"].firstMatch.exists { app.buttons["Claude"].firstMatch.tap(); sleep(1) }
        app.buttons["Postils"].firstMatch.tap()
        XCTAssertTrue(element("Resize Postils and Claude").waitForExistence(timeout: 5), "all three show")
        sleep(1) // It slides in; a line grabbed on the way is lost.
        XCTAssertEqual(drag("Resize Panel", by: CGVector(dx: 30, dy: 0)).dx, 30, accuracy: 12, "the book's line drags")
        XCTAssertEqual(drag("Resize Postils and Claude", by: CGVector(dx: 0, dy: -60)).dy, -60, accuracy: 15, "the other one too")
        snap("1-three")

        app.buttons["Layout"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Stacked"].firstMatch.waitForExistence(timeout: 5), "the menu offers arrangements")
        snap("2-menu")
        app.buttons["Stacked"].firstMatch.tap()
        sleep(1)
        XCTAssertEqual(drag("Resize Panel", by: CGVector(dx: 0, dy: 60)).dy, 60, accuracy: 15, "stacked, the line drags up and down")

        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)
        snap("3-landscape-stacked")
        app.buttons["Layout"].firstMatch.tap()
        app.buttons["Automatic"].firstMatch.tap()
        snap("4-landscape")
        app.buttons["Claude Full Screen"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Exit Full Screen"].firstMatch.waitForExistence(timeout: 5), "Claude goes full screen")
        XCTAssertFalse(app.buttons["Study"].firstMatch.isHittable, "without the tabs")
        snap("5-landscape-claude")
        app.buttons["Exit Full Screen"].firstMatch.tap()
        sleep(1)
        app.buttons["Postils Full Screen"].firstMatch.tap()
        app.buttons["Ask Claude"].firstMatch.tap()
        snap("6-landscape-postils-claude")
        let field = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Message to Claude'")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "Claude comes in beside the postils")
        field.tap()
        snap("7-landscape-typing")
        XCTAssertTrue(field.isHittable, "the field stays in reach of the keyboard")
        app.buttons["Exit Full Screen"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Book Full Screen"].firstMatch.waitForExistence(timeout: 5), "and the book comes back")
        XCTAssertTrue(app.buttons["Study"].firstMatch.waitForExistence(timeout: 5), "with the tabs")
    }

    /// The tabs' row and the book's toolbar stay apart, however the layout got there.
    func testToolbarClearOfTabs() throws {
        app = XCUIApplication(bundleIdentifier: "com.ravonhenson.mathdb")
        app.launchArguments = ["-uiScenario", "pdf-chat-touch"]
        app.launch()
        XCTAssertTrue(app.buttons["Layout"].firstMatch.waitForExistence(timeout: 20), "the toolbar has Layout")
        sleep(4)
        func check(_ step: String) {
            sleep(1)
            let tabs = app.buttons["Study"].firstMatch.frame, tools = app.buttons["Layout"].firstMatch.frame
            if tools.minY < tabs.maxY { snap("bar-\(step)") }
            XCTAssertGreaterThanOrEqual(tools.minY, tabs.maxY - 2, "\(step): the toolbar is below the tabs")
        }
        continueAfterFailure = true
        if !element("Resize Panel").exists { app.buttons["Claude"].firstMatch.tap() }
        app.buttons["Layout"].firstMatch.tap()
        app.buttons["Stacked"].firstMatch.tap()
        check("stacked")
        for (name, orientation) in [("portrait", UIDeviceOrientation.portrait), ("landscape", .landscapeLeft)] {
            XCUIDevice.shared.orientation = orientation
            check("\(name)-turned")
            for pane in ["Book", "Claude"] {
                app.buttons["\(pane) Full Screen"].firstMatch.tap()
                XCTAssertTrue(app.buttons["Exit Full Screen"].firstMatch.waitForExistence(timeout: 5))
                sleep(1)
                app.buttons["Exit Full Screen"].firstMatch.tap()
                check("\(name)-after-\(pane)")
            }
        }
        app.buttons["Claude Full Screen"].firstMatch.tap()
        sleep(1)
        XCUIDevice.shared.orientation = .portrait
        sleep(1)
        app.buttons["Exit Full Screen"].firstMatch.tap()
        check("turned-in-full-screen")
        app.buttons["Book Full Screen"].firstMatch.tap()
        sleep(1)
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(1)
        app.buttons["Exit Full Screen"].firstMatch.tap()
        check("turned-in-book-full-screen")
        let field = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Message to Claude'")).firstMatch
        field.tap()
        check("typing")
    }
}
