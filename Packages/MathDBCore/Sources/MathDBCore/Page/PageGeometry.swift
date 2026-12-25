import CoreGraphics
import Foundation

/// The note page's fixed width and spacing, in page points (1/72 inch).
///
/// Ink is stored in these coordinates and the canvas zooms to fit the window's width,
/// so the same ink sits in the same place on every device and window size. The page
/// has no fixed height: it grows as you write. You can write across the full width;
/// the generated LaTeX document uses the page's margins for its own layout.
public struct PageGeometry: Equatable, Sendable {
    /// US Letter width.
    public var width: CGFloat = 612
    /// The margins of the generated LaTeX document. Not enforced on the page.
    public var horizontalMargin: CGFloat = 72
    /// Typical distance between handwritten lines: the scale that line, column, and
    /// paragraph detection work at.
    public var lineSpacing: CGFloat = 40

    public init(width: CGFloat = 612, horizontalMargin: CGFloat = 72, lineSpacing: CGFloat = 40) {
        self.width = width
        self.horizontalMargin = horizontalMargin
        self.lineSpacing = lineSpacing
    }

    public static let letter = PageGeometry()

    /// The margin as a LaTeX length, e.g. "1in".
    public var marginLaTeX: String {
        let inches = Double(horizontalMargin / 72)
        return String(format: "%gin", (inches * 100).rounded() / 100)
    }
}
