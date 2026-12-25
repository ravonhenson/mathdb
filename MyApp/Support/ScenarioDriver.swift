#if DEBUG
import MathDBCore
import PDFKit
import PencilKit
import UIKit

/// Drives the real app for UI scenarios (`Support/UIScenarios.swift`): presses controls
/// through the accessibility tree, as VoiceOver and UI tests do, taps line boxes through
/// the canvas's own tap handling, and records checks.
///
/// Console protocol, read by `tools/run_scenarios.sh`:
///
///     SCENARIO STEP <name> <text>
///     SCENARIO SNAP <name> <label>       a screenshot is wanted now (the app waits)
///     SCENARIO CHECK <name> PASS|FAIL <text>
///     SCENARIO RESULT <name> PASS|FAIL expected=… got=…
@MainActor
final class ScenarioDriver {
    let name: String
    private(set) var failures: [String] = []
    private var checks = 0
    private var snaps = 0

    init(name: String) {
        self.name = name
    }

    /// Turns on accessibility automation, as UI-testing tools (XCUITest, KIF) do, so
    /// SwiftUI builds the accessibility tree that `press` reads. Debug scenarios only.
    static func enableAccessibilityAutomation() {
        guard let handle = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW) else {
            print("SCENARIO ERROR couldn't load libAccessibility")
            return
        }
        typealias SetEnabled = @convention(c) (Bool) -> Void
        if let symbol = dlsym(handle, "_AXSSetAutomationEnabled") {
            unsafeBitCast(symbol, to: SetEnabled.self)(true)
        } else {
            print("SCENARIO ERROR no _AXSSetAutomationEnabled")
        }
        if let symbol = dlsym(handle, "_AXSApplicationAccessibilitySetEnabled") {
            unsafeBitCast(symbol, to: SetEnabled.self)(true)
        }
    }

    // MARK: - Reporting

    func step(_ text: String) {
        print("SCENARIO STEP \(name) \(text)")
    }

    func check(_ condition: Bool, _ text: String) {
        checks += 1
        print("SCENARIO CHECK \(name) \(condition ? "PASS" : "FAIL") \(text)")
        if !condition { failures.append(text) }
    }

    /// Asks the runner for a screenshot and waits while it's taken.
    func snap(_ label: String) async {
        snaps += 1
        let safe = label.replacingOccurrences(of: " ", with: "-")
        print("SCENARIO SNAP \(name) \(String(format: "%02d", snaps))-\(safe)")
        try? await Task.sleep(for: .seconds(3))
    }

    /// Prints the result and quits.
    func finish() async -> Never {
        let verdict = failures.isEmpty ? "PASS" : "FAIL"
        print("SCENARIO RESULT \(name) \(verdict) expected=\(checks)-checks got=\(checks - failures.count)-passed"
              + (failures.isEmpty ? "" : " failed: \(failures.joined(separator: "; "))"))
        try? await Task.sleep(for: .seconds(1))
        exit(failures.isEmpty ? 0 : 1)
    }

    // MARK: - Waiting

    /// Waits until `condition` holds, up to `timeout` seconds. Returns whether it did.
    @discardableResult
    func wait(_ timeout: Double = 10, until condition: () -> Bool) async -> Bool {
        let deadline = Date.now.addingTimeInterval(timeout)
        while !condition() {
            if Date.now > deadline { return false }
            try? await Task.sleep(for: .milliseconds(150))
        }
        return true
    }

    func pause(_ seconds: Double = 0.8) async {
        try? await Task.sleep(for: .seconds(seconds))
    }

    // MARK: - Views

    private var window: UIWindow? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first { $0.isKeyWindow } ?? UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first
    }

    /// Every page canvas on screen, largest first (the page before an answer box).
    var canvases: [PageCanvas] {
        guard let window else { return [] }
        var found: [PageCanvas] = []
        func visit(_ view: UIView) {
            if let canvas = view as? PageCanvas, canvas.window != nil, !canvas.isHidden { found.append(canvas) }
            view.subviews.forEach(visit)
        }
        visit(window)
        return found.sorted { $0.bounds.height > $1.bounds.height }
    }

    var canvas: PageCanvas? { canvases.first }

    /// The open PDF's reader, if a PDF is showing (its view's overlay provider).
    var pdfReader: PDFReaderController? {
        guard let window else { return nil }
        func find(_ view: UIView) -> PDFView? {
            if let pdf = view as? PDFView, pdf.window != nil { return pdf }
            for sub in view.subviews { if let found = find(sub) { return found } }
            return nil
        }
        return find(window)?.pageOverlayViewProvider as? PDFReaderController
    }

    // MARK: - Controls

    private struct Control {
        let object: NSObject
        let label: String
        let traits: UIAccessibilityTraits
    }

    /// Accessibility elements in the window, in tree order.
    private func controls() -> [Control] {
        guard let window else { return [] }
        var result: [Control] = []
        var seen = Set<ObjectIdentifier>()
        func visit(_ object: NSObject, depth: Int) {
            guard depth < 60, seen.insert(ObjectIdentifier(object)).inserted else { return }
            if let view = object as? UIView, view.isHidden || view.alpha < 0.01 { return }
            if object.isAccessibilityElement {
                result.append(Control(object: object, label: object.accessibilityLabel ?? "",
                                      traits: object.accessibilityTraits))
            }
            let count = object.accessibilityElementCount()
            if count != NSNotFound, count > 0 {
                for index in 0..<count {
                    if let child = object.accessibilityElement(at: index) as? NSObject { visit(child, depth: depth + 1) }
                }
            } else if let elements = object.accessibilityElements as? [NSObject] {
                elements.forEach { visit($0, depth: depth + 1) }
            }
            if let view = object as? UIView {
                view.subviews.forEach { visit($0, depth: depth + 1) }
            }
        }
        visit(window, depth: 0)
        return result
    }

    private func control(_ label: String, exact: Bool = true) -> Control? {
        let matches = controls().filter { exact ? $0.label == label : $0.label.contains(label) }
        // Prefer a button when a label is also plain text (e.g. "Front").
        return matches.first { $0.traits.contains(.button) } ?? matches.first
    }

    /// A registered control (`ScenarioControls`), matched exactly or by containing `label`.
    private func registered(_ label: String, exact: Bool) -> (label: String, entry: ScenarioControls.Entry)? {
        if let entry = ScenarioControls.entries[label] { return (label, entry) }
        guard !exact else { return nil }
        return ScenarioControls.entries.sorted { $0.key < $1.key }.first { $0.key.contains(label) }.map { ($0.key, $0.value) }
    }

    func exists(_ label: String, exact: Bool = true) -> Bool {
        registered(label, exact: exact) != nil || control(label, exact: exact) != nil
    }

    func isEnabled(_ label: String) -> Bool? {
        if let registered = registered(label, exact: true) { return registered.entry.enabled }
        guard let control = control(label) else { return nil }
        return !control.traits.contains(.notEnabled)
    }

    func isSelected(_ label: String) -> Bool? {
        if let registered = registered(label, exact: true) { return registered.entry.selected }
        guard let control = control(label) else { return nil }
        return control.traits.contains(.selected)
    }

    /// Activates the control with this accessibility label, as VoiceOver's double-tap
    /// would. Returns false (and records a failure) if there's none.
    @discardableResult
    func press(_ label: String, exact: Bool = true) async -> Bool {
        if let registered = registered(label, exact: exact) {
            if registered.entry.enabled {
                registered.entry.action()
                step("pressed \(registered.label)")
            } else {
                step("pressed \(registered.label) (disabled, nothing happens)")
            }
            await pause()
            return registered.entry.enabled
        }
        guard let control = control(label, exact: exact) else {
            let labels = ScenarioControls.entries.keys.sorted() + controls().map(\.label).filter { !$0.isEmpty }
            check(false, "press \(label): not found among \(labels.prefix(40))")
            return false
        }
        var activated = control.object.accessibilityActivate()
        if !activated, let uiControl = control.object as? UIControl {
            uiControl.sendActions(for: .primaryActionTriggered)
            uiControl.sendActions(for: .touchUpInside)
            activated = true
        }
        if !activated, let point = Optional(control.object.accessibilityActivationPoint),
           let view = window?.hitTest(point, with: nil) as? UIControl {
            view.sendActions(for: .touchUpInside)
            activated = true
        }
        step("pressed \(label)\(activated ? "" : " (not activated)")")
        await pause()
        return activated
    }

    /// The current text of the registered text field `label`.
    func textField(_ label: String) -> String? {
        ScenarioControls.textFieldValues[label]?()
    }

    /// Replaces the text of the registered text field `label`, as typing would.
    func type(_ text: String, into label: String) async {
        guard let set = ScenarioControls.textFields[label] else {
            check(false, "type into \(label): no such field among \(ScenarioControls.textFields.keys.sorted())")
            return
        }
        set(text)
        step("typed \"\(text)\" into \(label)")
        await pause(0.5)
    }

    /// The file names in a zip, read from its central directory.
    static func zipEntries(_ url: URL) -> [String] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let bytes = [UInt8](data)
        func u16(_ i: Int) -> Int { Int(bytes[i]) | Int(bytes[i + 1]) << 8 }
        var names: [String] = []
        var i = 0
        while i + 46 <= bytes.count {
            // Central directory file header: PK\u{1}\u{2}.
            if bytes[i] == 0x50, bytes[i + 1] == 0x4B, bytes[i + 2] == 0x01, bytes[i + 3] == 0x02 {
                let nameLength = u16(i + 28), extra = u16(i + 30), comment = u16(i + 32)
                guard i + 46 + nameLength <= bytes.count else { break }
                names.append(String(decoding: bytes[(i + 46)..<(i + 46 + nameLength)], as: UTF8.self))
                i += 46 + nameLength + extra + comment
            } else {
                i += 1
            }
        }
        return names
    }

    // MARK: - Page

    /// The page's lines as shown on the canvas.
    var lines: [NoteLine] { canvas?.lines ?? [] }

    /// Each line's mode and what it was read as, to see whether a tap changed them.
    func kinds(of canvas: PageCanvas? = nil) -> [String] {
        (canvas ?? self.canvas)?.lines.map { line in
            let composition = line.composition.map { "\($0)" } ?? "unread"
            return "\(line.mode.rawValue)/\(composition)"
        } ?? []
    }

    /// The highlight title or badge on each line ("-" for none).
    func highlightTitles(of canvas: PageCanvas? = nil) -> [String] {
        guard let canvas = canvas ?? self.canvas else { return [] }
        return canvas.lines.map { line in
            let highlight = canvas.highlights.first { line.strokeIndices.contains($0.stroke) }
            return highlight?.title ?? highlight?.badge ?? "-"
        }
    }

    /// The color each line's box is drawn in, by name: a highlight's tint, gray for a
    /// neutral highlight (orange while reading), else purple for math, green for text.
    func boxColors(of canvas: PageCanvas? = nil) -> [String] {
        guard let canvas = canvas ?? self.canvas else { return [] }
        let names: [(UIColor, String)] = [(.systemBlue, "blue"), (.systemPink, "pink"), (.systemGreen, "green"),
                                          (.systemPurple, "purple"), (.systemOrange, "orange"), (.systemGray, "gray")]
        return canvas.lines.map { line in
            let highlight = canvas.highlights.first { line.strokeIndices.contains($0.stroke) }
            let color: UIColor
            if let tint = highlight?.tint {
                color = tint
            } else if case .pending = line.status {
                color = .systemOrange
            } else if highlight?.isNeutral == true {
                color = .systemGray
            } else {
                color = line.composition == .math ? .systemPurple : .systemGreen
            }
            return names.first { $0.0 == color }?.1 ?? "other"
        }
    }

    /// Titles of the boxes drawn on the page (card mode's Box tool).
    func regionTitles(of canvas: PageCanvas? = nil) -> [String] {
        (canvas ?? self.canvas)?.regions.map { $0.title ?? "-" } ?? []
    }

    /// Drags a box from corner to corner in page coordinates, as in Box mode.
    func drawBox(_ rect: CGRect, on canvas: PageCanvas? = nil) async {
        guard let canvas = canvas ?? self.canvas else { return check(false, "draw box: no canvas") }
        canvas.debugDrawBox(rect)
        step("drew box \(Int(rect.minX)),\(Int(rect.minY)) \(Int(rect.width))×\(Int(rect.height))")
        await pause()
    }

    /// A box around line `index` with some margin.
    func box(aroundLine index: Int, margin: CGFloat = 12) -> CGRect {
        guard let line = lines[safe: index] else { return .zero }
        return line.bounds.insetBy(dx: -margin, dy: -margin)
    }

    func tapLine(_ index: Int, on canvas: PageCanvas? = nil) async {
        guard let canvas = canvas ?? self.canvas else { return check(false, "tap line \(index): no canvas") }
        let ok = canvas.debugTapLine(index)
        step("tapped line \(index + 1)\(ok ? "" : " (no such line)")")
        if !ok { check(false, "tap line \(index + 1) exists") }
        await pause()
    }

    /// Waits until every line on the canvas has been read.
    @discardableResult
    func waitForReadings(_ timeout: Double = 30, on canvas: PageCanvas? = nil) async -> Bool {
        await wait(timeout) {
            guard let lines = (canvas ?? self.canvas)?.lines, !lines.isEmpty else { return false }
            return !lines.contains(where: \.isPending)
        }
    }
}
#endif
