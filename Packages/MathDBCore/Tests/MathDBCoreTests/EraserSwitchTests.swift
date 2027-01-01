import Testing
@testable import MathDBCore

struct EraserSwitchTests {
    private enum Tool: CaseIterable { case select, pen, eraser, circle }

    @Test(arguments: [Tool.select, .pen, .circle])
    private func goesToTheEraserAndBack(from tool: Tool) {
        var toggle = EraserSwitch(eraser: Tool.eraser, previous: .pen)
        toggle.picked(tool)
        let first = toggle.next(after: tool)
        #expect(first == .eraser)
        toggle.picked(first)
        #expect(toggle.next(after: first) == tool)
    }

    @Test func pickingByHandChangesWhereItGoesBackTo() {
        var toggle = EraserSwitch(eraser: Tool.eraser, previous: .pen)
        for tool in [Tool.pen, .eraser, .circle, .eraser] { toggle.picked(tool) }
        #expect(toggle.next(after: .eraser) == .circle)
    }

    @Test func pickingTheEraserTwiceKeepsThePreviousTool() {
        var toggle = EraserSwitch(eraser: Tool.eraser, previous: .pen)
        for tool in [Tool.circle, .eraser, .eraser] { toggle.picked(tool) }
        #expect(toggle.next(after: .eraser) == .circle)
    }

    @Test func startingOnTheEraserGoesBackToTheDefault() {
        let toggle = EraserSwitch(eraser: Tool.eraser, previous: .pen)
        #expect(toggle.next(after: .eraser) == .pen)
    }
}
