/// What an Apple Pencil double-tap does where there are more tools than a pen and an
/// eraser: it picks the eraser, and the next one goes back to the tool before it.
public struct EraserSwitch<Tool: Equatable & Sendable>: Sendable {
    public let eraser: Tool
    /// The last tool used that isn't the eraser.
    public private(set) var previous: Tool

    /// - Parameter previous: what to go back to when the eraser was the first tool used.
    public init(eraser: Tool, previous: Tool) {
        self.eraser = eraser
        self.previous = previous
    }

    /// Call whenever a tool is picked, however it was picked.
    public mutating func picked(_ tool: Tool) {
        if tool != eraser { previous = tool }
    }

    /// The tool a double-tap picks while `tool` is in use.
    public func next(after tool: Tool) -> Tool {
        tool == eraser ? previous : eraser
    }
}
