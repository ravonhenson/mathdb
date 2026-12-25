import CoreGraphics
import Testing
@testable import MathDBCore

@Suite("Card draft")
struct CardDraftTests {
    func run(_ kind: InkKind, _ content: String) -> NoteRun {
        NoteRun(kind: kind, content: content, bounds: .zero, strokeIndices: [0])
    }

    func line(_ id: Int, y: CGFloat, x: CGFloat = 80, _ runs: [NoteRun]) -> NoteLine {
        NoteLine(id: id, bounds: CGRect(x: x, y: y, width: 200, height: 24), strokeIndices: [id],
                 mode: .auto, status: .recognized(runs))
    }

    var page: [NoteLine] {
        [
            line(0, y: 48, [run(.text, "Derivative of a cube")]),
            line(1, y: 88, [run(.math, "f(x)=x^{3}")]),
            line(2, y: 128, [run(.math, "f'(x)=3x^{2}")]),
            line(3, y: 168, [run(.text, "so the slope at"), run(.math, "x=1"), run(.text, "is 3")]),
        ]
    }

    @Test func facesReadInPageOrderWhateverTheTapOrder() {
        var draft = CardDraft()
        draft.toggle(1)
        draft.toggle(0)
        draft.target = .back
        draft.toggle(2)
        #expect(draft.text(of: .front, lines: page) == "Derivative of a cube\n$$f(x)=x^{3}$$")
        #expect(draft.text(of: .back, lines: page) == "$$f'(x)=3x^{2}$$")
        #expect(draft.canAdd)
    }

    @Test func linesNeedNotBeNextToEachOther() {
        var draft = CardDraft()
        draft.toggle(3)
        draft.toggle(0)
        let text = draft.text(of: .front, lines: page)
        #expect(text == "Derivative of a cube\nso the slope at $x=1$ is 3")
    }

    @Test func tappingASelectedLineRemovesItFromEitherFace() {
        var draft = CardDraft()
        draft.toggle(1)
        draft.target = .back
        draft.toggle(2)
        draft.toggle(1)          // on the front, though the target is the back
        #expect(draft.face(of: 1) == nil)
        #expect(draft.face(of: 2) == .back)
        #expect(!draft.canAdd)
    }

    @Test func unreadableAndPendingLinesAreLeftOut() {
        var lines = page
        lines[1].status = .failed(.failed("unreadable"))
        lines[2].status = .pending
        var draft = CardDraft()
        for index in 0...2 { draft.toggle(index) }
        #expect(draft.text(of: .front, lines: lines) == "Derivative of a cube")
        #expect(draft.isPending(lines: lines))
        #expect(!draft.isPending(lines: page))
    }

    @Test func columnsReadInTheGivenLineOrder() {
        // Lines arrive in reading order: the left column, then the right.
        let lines = [
            line(0, y: 48, x: 40, [run(.math, "a=1")]),
            line(1, y: 88, x: 40, [run(.math, "b=2")]),
            line(2, y: 48, x: 340, [run(.math, "c=3")]),
        ]
        var draft = CardDraft()
        draft.toggle(2)
        draft.toggle(0)
        #expect(draft.text(of: .front, lines: lines) == "$$a=1$$\n$$c=3$$")
    }

    @Test func clearResets() {
        var draft = CardDraft(front: [1], back: [2], target: .back)
        draft.clear()
        #expect(draft.isEmpty)
        #expect(draft.target == .front)
    }

    @Test func aLineIsOnOneFaceAtMost() {
        var draft = CardDraft()
        draft.toggle(1)
        draft.target = .back
        draft.toggle(1)   // removes it from the front, doesn't add to the back
        #expect(draft.face(of: 1) == nil)
        draft.toggle(1)
        #expect(draft.face(of: 1) == .back)
        #expect(draft.selection(of: .front).isDisjoint(with: draft.selection(of: .back)))
    }

    @Test func aCardNeedsAFront() {
        var draft = CardDraft()
        #expect(!draft.canAdd)
        draft.target = .back
        draft.toggle(2)
        #expect(!draft.canAdd)   // back only
        draft.target = .front
        draft.toggle(1)
        #expect(draft.canAdd)    // front only is fine, like a card with no back yet
        draft.target = .back
        draft.toggle(2)
        #expect(draft.canAdd)
    }

    @Test func pendingOnlyCountsPickedLines() {
        var lines = page
        lines[0].status = .pending
        var draft = CardDraft()
        draft.toggle(1)
        #expect(!draft.isPending(lines: lines))
        draft.toggle(0)
        #expect(draft.isPending(lines: lines))
    }

    @Test func stalePicksPastTheEndAreIgnored() {
        var draft = CardDraft()
        draft.toggle(1)
        draft.toggle(9)   // a line that's gone (erased)
        #expect(draft.text(of: .front, lines: page) == "$$f(x)=x^{3}$$")
        #expect(!draft.isPending(lines: page))
    }

    @Test func emptyFaceHasNoText() {
        let draft = CardDraft()
        #expect(draft.text(of: .front, lines: page).isEmpty)
        #expect(draft.text(of: .back, lines: page).isEmpty)
    }
}
