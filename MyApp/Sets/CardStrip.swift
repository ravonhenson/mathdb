import MathDBCore
import SwiftData
import SwiftUI

/// The colors of a card's sides wherever cards are made: the slot, the marks on a PDF,
/// the picked lines and boxes on a note. Never green or purple, the text and math
/// colors, or a picked line would look like its kind changed.
enum CardTint {
    static let front = UIColor.systemBlue
    static let back = UIColor.systemPink

    static func color(_ isFront: Bool) -> UIColor { isFront ? front : back }
}

/// The card being made, as one slim strip along the bottom of a note or a PDF: both
/// sides as they'll look on the card, the set, and Add Card; under them, what just
/// happened, the tools for picking, and Done.
///
/// Notes and PDFs make cards the same way, so they share this strip: tap a side to fill
/// it, and what you pick on the page goes there.
struct CardStrip<Tools: View>: View {
    let front: CardSlot
    let back: CardSlot
    let setTitle: String
    let setChoices: [ProblemSet]
    let newSetTitle: String
    @Binding var setID: UUID?
    let canAdd: Bool
    /// Registered for scenarios as this.
    let addControl: String
    let onAdd: () -> Void
    /// What just happened, or what to do next.
    let status: String?
    let onDone: () -> Void
    /// Whether studying asks for the back as a written answer and checks it. `nil`
    /// when the back isn't one expression that can be checked.
    var checksAnswer: Binding<Bool>? = nil
    @ViewBuilder var tools: Tools

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                front
                back
                VStack(alignment: .trailing, spacing: 10) {
                    setMenu
                    Spacer(minLength: 0)
                    if let checksAnswer {
                        Toggle("Check Answer", isOn: checksAnswer)
                            .font(.footnote)
                            .help("When studying, write the back as your answer and it's checked")
                            .scenarioControl("Check Answer", selected: checksAnswer.wrappedValue) {
                                checksAnswer.wrappedValue.toggle()
                            }
                    }
                    Button(action: onAdd) {
                        Label("Add Card", systemImage: "plus")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                    .disabled(!canAdd)
                    .scenarioControl(addControl, enabled: canAdd, action: onAdd)
                }
                .frame(width: 168, height: CardSlot.height)
            }
            Text(status ?? " ")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityHidden(status == nil)
            HStack(spacing: 14) {
                tools
                Spacer(minLength: 0)
                Button("Done", action: onDone)
                    .buttonStyle(.glass)
                    .scenarioControl("Done", action: onDone)
            }
            .frame(minHeight: 44)
        }
    }

    private var setMenu: some View {
        Menu {
            Picker("Add to Set", selection: $setID) {
                Text("New Set: \(newSetTitle)").tag(UUID?.none)
                ForEach(setChoices) { set in
                    Text(set.title).tag(Optional(set.id))
                }
            }
        } label: {
            VStack(alignment: .trailing, spacing: 1) {
                Text("Add to")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: 4) {
                    Text(setTitle)
                        .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption)
                }
                .font(.callout.weight(.medium))
            }
        }
        .accessibilityLabel("Add to \(setTitle)")
        .scenarioControl("Composer Set: \(setTitle)") {}
    }
}

/// One side of the card being made, as it will look on the card. Always the same size,
/// so nothing on the page moves as it fills. Tap it to make it the side picks go to.
struct CardSlot: View {
    let isFront: Bool
    let isActive: Bool
    let text: String
    var ink: Data?
    /// Shown while the side is empty and is the one picks go to.
    let hint: String
    var isReading = false
    var onSelect: () -> Void
    var onClear: (() -> Void)?
    /// Typing the side's text; nil where the text only comes from the page.
    var onEdit: (() -> Void)?
    /// Extra scenario names for selecting this side.
    var aliases: [String] = []

    static let height: CGFloat = 124

    private var title: String { isFront ? "Front" : "Back" }
    private var tint: Color { Color(CardTint.color(isFront)) }
    private var isEmpty: Bool { text.isEmpty && ink == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            header
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(8)
        .frame(maxWidth: .infinity)
        .frame(height: Self.height)
        .background(.white, in: .rect(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(isActive ? tint : Color.secondary.opacity(0.25), lineWidth: isActive ? 2.5 : 1)
        }
        .environment(\.colorScheme, .light)
        .contentShape(.rect(cornerRadius: 14))
        .onTapGesture(perform: onSelect)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(title) side")
        .accessibilityValue(isEmpty ? "empty" : CardText.summary(text))
        .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(named: "Fill \(title)", onSelect)
        .scenarioControl("\(title) face", selected: isActive, action: onSelect)
        .background {
            ForEach(aliases, id: \.self) { name in
                Color.clear.scenarioControl(name, selected: isActive, action: onSelect)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.caption.weight(.bold))
                .foregroundStyle(isActive ? .white : tint)
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .background(isActive ? tint : tint.opacity(0.12), in: .capsule)
            if isActive {
                Text(isEmpty ? "Filling" : "Adding here")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if let onEdit {
                Button("Edit", action: onEdit)
                    .font(.caption.weight(.medium))
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Edit \(title) Text")
                    .scenarioControl("Edit \(title) Text", action: onEdit)
            }
            if let onClear, !isEmpty {
                Button("Clear \(title)", systemImage: "xmark.circle.fill", action: onClear)
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.secondary)
                    .buttonStyle(.borderless)
                    .scenarioControl("Clear \(title)", action: onClear)
            }
        }
        .frame(height: 24)
    }

    /// The renderer stays loaded while the side is empty, so filling it shows at once.
    private var content: some View {
        ZStack {
            DocumentPreviewView(document: CardText.document(text), fitHeight: Self.height - 44, isCard: true)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                .opacity(text.isEmpty ? 0 : 1)
                .accessibilityHidden(text.isEmpty)
            if text.isEmpty, let ink {
                CardFaceView(text: "", ink: ink)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
            }
            if isEmpty {
                if isReading {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Reading…").font(.callout).foregroundStyle(.secondary)
                    }
                } else {
                    Text(isActive ? hint : "Tap to fill the \(title.lowercased())")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 4)
                }
            } else if isReading {
                ProgressView().controlSize(.small).padding(4)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            }
        }
    }
}
