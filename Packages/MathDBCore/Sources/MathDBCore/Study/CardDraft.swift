import Foundation

/// A card being made from a note's lines: which lines are its front and back, and the
/// card text each face gets.
///
/// Lines are given by index into the note's lines, which are in reading order (the
/// layout's order, columns included), so a face reads as it does on the page no matter
/// the order the lines were tapped or whether they're next to each other.
public struct CardDraft: Equatable, Sendable {
    public enum Face: String, CaseIterable, Sendable {
        case front, back
    }

    /// The face that tapped lines are added to.
    public var target: Face = .front
    public private(set) var front: Set<Int> = []
    public private(set) var back: Set<Int> = []

    public init(front: Set<Int> = [], back: Set<Int> = [], target: Face = .front) {
        self.front = front
        self.back = back
        self.target = target
    }

    public var isEmpty: Bool { front.isEmpty && back.isEmpty }
    /// A card needs a front.
    public var canAdd: Bool { !front.isEmpty }

    public func face(of line: Int) -> Face? {
        if front.contains(line) { return .front }
        if back.contains(line) { return .back }
        return nil
    }

    /// Adds the line to the target face, or removes it if it's on either face.
    public mutating func toggle(_ line: Int) {
        if front.remove(line) != nil || back.remove(line) != nil { return }
        switch target {
        case .front: front.insert(line)
        case .back: back.insert(line)
        }
    }

    public mutating func clear() {
        front = []
        back = []
        target = .front
    }

    public func selection(of face: Face) -> Set<Int> {
        face == .front ? front : back
    }

    /// The face's card text, from the lines' readings in reading order.
    public func text(of face: Face, lines: [NoteLine], page: PageGeometry = .letter) -> String {
        Self.text(of: selection(of: face), lines: lines, page: page)
    }

    /// Whether any line of the card is still being read.
    public func isPending(lines: [NoteLine]) -> Bool {
        front.union(back).contains { lines.indices.contains($0) && lines[$0].isPending }
    }

    /// Card text for the given lines: displayed math stays displayed, prose with inline
    /// math stays one paragraph; lines that couldn't be read are left out.
    public static func text(of selected: Set<Int>, lines: [NoteLine], page: PageGeometry = .letter) -> String {
        let picked = lines.indices.filter(selected.contains).map { lines[$0] }
        guard !picked.isEmpty else { return "" }
        let parts = NoteDocument(lines: picked, page: page).parts.filter { part in
            switch part {
            case .pending, .unreadable: false
            default: true
            }
        }
        return CardText.text(from: parts)
    }
}
