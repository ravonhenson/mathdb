import CoreGraphics
import Foundation
import MathDBCore
import Testing

struct WorkspaceTests {
    private let portrait = CGSize(width: 744, height: 1000)
    private let landscape = CGSize(width: 1133, height: 620)
    private let phone = CGSize(width: 390, height: 700)

    private func workspace(_ panes: Workspace.Pane...) -> Workspace {
        var workspace = Workspace()
        panes.forEach { workspace.show($0) }
        return workspace
    }

    /// The panes and lines cover the window without overlapping.
    private func expectTiled(_ workspace: Workspace, in size: CGSize) {
        let places = workspace.places(in: size)
        let rects = Array(places.panes.values) + places.splits.map(\.frame)
        let area = rects.map { $0.width * $0.height }.reduce(0, +)
        #expect(abs(area - size.width * size.height) < 1)
        for (index, rect) in rects.enumerated() {
            #expect(CGRect(origin: .zero, size: size).contains(rect))
            for other in rects.dropFirst(index + 1) { #expect(rect.intersection(other).isEmpty) }
        }
    }

    @Test func everyArrangementFillsTheWindow() {
        for size in [portrait, landscape, phone] {
            for arrangement in Workspace.Arrangement.allCases {
                for flipped in [false, true] {
                    for panes in [[], [.postils], [.claude], [.postils, .claude]] as [[Workspace.Pane]] {
                        var workspace = Workspace()
                        panes.forEach { workspace.show($0) }
                        workspace.arrangement = arrangement
                        workspace.isFlipped = flipped
                        expectTiled(workspace, in: size)
                    }
                }
            }
        }
    }

    @Test func automaticGoesByTheWidth() {
        let both = workspace(.claude)
        #expect(both.places(in: landscape).splits.first?.isUpright == true)
        #expect(both.places(in: phone).splits.first?.isUpright == false)
    }

    @Test func allThreeGiveTheBookASide() throws {
        let places = workspace(.claude, .postils).places(in: portrait)
        let book = try #require(places.panes[.book]), postils = try #require(places.panes[.postils])
        let claude = try #require(places.panes[.claude])
        #expect(book.height == portrait.height && book.minX == 0)
        #expect(postils.minX == claude.minX && postils.maxY < claude.minY)
    }

    @Test func aSmallWindowKeepsTheLatest() {
        #expect(workspace(.claude, .postils).visible(in: phone) == [.book, .postils])
    }

    @Test func flippingPutsTheBookLast() throws {
        var both = workspace(.postils)
        both.isFlipped = true
        let places = both.places(in: landscape)
        #expect(try #require(places.panes[.book]).minX > #require(places.panes[.postils]).minX)
    }

    @Test func linesFollowTheFinger() {
        for arrangement in [Workspace.Arrangement.beside, .stacked] {
            for flipped in [false, true] {
                var all = workspace(.postils, .claude)
                all.arrangement = arrangement
                all.isFlipped = flipped
                let size = CGSize(width: 1400, height: 1400)
                for kind in [Workspace.Split.Kind.main, .side] {
                    guard let frame = all.places(in: size).splits.first(where: { $0.id == kind })?.frame else { Issue.record("no line"); continue }
                    let point = CGPoint(x: frame.midX + 40, y: frame.midY + 40)
                    all.move(kind, to: point, in: size)
                    let split = all.places(in: size).splits.first { $0.id == kind }
                    let moved = split.map { $0.isUpright ? $0.frame.midX - point.x : $0.frame.midY - point.y }
                    #expect(abs(moved ?? 99) <= 1)
                }
            }
        }
    }

    @Test func neitherSideGetsTooSmall() throws {
        var both = workspace(.claude)
        both.move(.main, to: .zero, in: landscape)
        #expect(try #require(both.places(in: landscape).panes[.book]).width >= 299)
        both.move(.main, to: CGPoint(x: 5000, y: 0), in: landscape)
        #expect(try #require(both.places(in: landscape).panes[.claude]).width >= 299)
    }

    @Test func typingKeepsItsRoom() throws {
        let all = workspace(.postils, .claude)
        func panes(_ size: CGSize, keyboard: CGFloat, _ workspace: Workspace) -> [Workspace.Pane: CGRect] {
            workspace.places(in: CGSize(width: size.width, height: size.height - keyboard), full: size, typing: .claude).panes
        }
        #expect(panes(portrait, keyboard: 0, all).count == 3)
        #expect(panes(portrait, keyboard: 320, all).count == 3)
        // Claude has the whole side meanwhile.
        #expect(Set(panes(landscape, keyboard: 380, all).keys) == [.book, .claude])
        var stacked = all
        stacked.arrangement = .stacked
        let alone = panes(landscape, keyboard: 380, stacked)
        #expect(Set(alone.keys) == [.claude] && alone[.claude]?.height == 240)
    }

    @Test func fullScreenComesBack() {
        var all = workspace(.postils)
        all.enterFullScreen(.postils)
        #expect(all.shown == [.postils] && all.isFullScreen)
        all.show(.claude)
        #expect(all.isFullScreen && all.shown == [.postils, .claude])
        all.enterFullScreen(.claude)
        #expect(all.shown == [.claude])
        #expect(all.settled.shown == [.book, .postils])
        all.hide(.claude)
        #expect(!all.isFullScreen && all.shown == [.book, .postils])
    }

    @Test func somethingAlwaysShows() {
        var book = Workspace()
        book.hide(.book)
        #expect(book.shown == [.book])
    }

    @Test func itsKept() throws {
        var all = workspace(.claude)
        all.arrangement = .stacked
        #expect(try JSONDecoder().decode(Workspace.self, from: JSONEncoder().encode(all)) == all)
    }
}
