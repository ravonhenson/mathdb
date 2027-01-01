import SwiftUI

/// Lets UI scenarios press a control by its label: the control registers the same
/// closure a tap runs, with whether it's enabled and selected. Debug builds only; in
/// release `scenarioControl` does nothing.
@MainActor
enum ScenarioControls {
    struct Entry {
        var enabled: Bool
        var selected: Bool
        var action: () -> Void
        /// The view that registered it; only that view's disappearing removes it, so a
        /// view going away can't take out the same label a new view just registered.
        var owner: UUID? = nil
    }

    #if DEBUG
    /// Label → entry, kept current as views re-render.
    private(set) static var entries: [String: Entry] = [:]
    static var isActive = false

    static func register(_ label: String, _ entry: Entry) {
        guard isActive else { return }
        entries[label] = entry
    }

    static func remove(_ label: String, owner: UUID? = nil) {
        guard owner == nil || entries[label]?.owner == owner else { return }
        entries[label] = nil
    }

    /// Label → a text field's setter, so scenarios can type into it.
    private(set) static var textFields: [String: (String) -> Void] = [:]
    /// Label → a text field's current text, so scenarios can check it.
    private(set) static var textFieldValues: [String: () -> String] = [:]

    static func registerTextField(_ label: String, _ set: @escaping (String) -> Void, get: @escaping () -> String) {
        guard isActive else { return }
        textFields[label] = set
        textFieldValues[label] = get
    }

    static func removeTextField(_ label: String) {
        textFields[label] = nil
        textFieldValues[label] = nil
    }
    #endif
}

private struct ScenarioTextFieldModifier: ViewModifier {
    let label: String
    let text: Binding<String>

    func body(content: Content) -> some View {
        #if DEBUG
        let binding = text
        let _ = ScenarioControls.registerTextField(label, { binding.wrappedValue = $0 }, get: { binding.wrappedValue })
        content.onDisappear { ScenarioControls.removeTextField(label) }
        #else
        content
        #endif
    }
}

private struct ScenarioControlModifier: ViewModifier {
    let label: String
    let enabled: Bool
    let selected: Bool
    let action: () -> Void
    @State private var owner = UUID()

    func body(content: Content) -> some View {
        #if DEBUG
        let entry = ScenarioControls.Entry(enabled: enabled, selected: selected, action: action, owner: owner)
        let _ = ScenarioControls.register(label, entry)
        // A list can take a row away and bring it back as it was.
        content.onAppear { ScenarioControls.register(label, entry) }
            .onDisappear { ScenarioControls.remove(label, owner: owner) }
        #else
        content
        #endif
    }
}

extension View {
    /// Registers this control for UI scenarios under `label` (see `ScenarioControls`).
    func scenarioControl(_ label: String, enabled: Bool = true, selected: Bool = false,
                         action: @escaping () -> Void) -> some View {
        modifier(ScenarioControlModifier(label: label, enabled: enabled, selected: selected, action: action))
    }

    /// Lets UI scenarios type into this text field under `label`.
    func scenarioTextField(_ label: String, text: Binding<String>) -> some View {
        modifier(ScenarioTextFieldModifier(label: label, text: text))
    }
}
