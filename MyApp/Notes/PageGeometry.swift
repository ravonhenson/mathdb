import CoreGraphics
import Foundation

/// The note page's fixed width and spacing, in page points (1/72 inch).
///
/// Ink is stored in these coordinates and the canvas zooms to fit the window's width,
/// so the same ink sits in the same place on every device and window size. The page
/// has no fixed height: it grows as you write. You can write across the full width;
/// the generated LaTeX document uses the page's margins for its own layout.
nonisolated struct PageGeometry: Equatable {
    /// US Letter width.
    var width: CGFloat = 612
    /// The margins of the generated LaTeX document. Not enforced on the page.
    var horizontalMargin: CGFloat = 72
    /// Typical distance between handwritten lines: the scale the line segmenter and
    /// block detection work at.
    var lineSpacing: CGFloat = 40

    static let letter = PageGeometry()

    /// The margin as a LaTeX length, e.g. "1in".
    var marginLaTeX: String {
        let inches = Double(horizontalMargin / 72)
        return String(format: "%gin", (inches * 100).rounded() / 100)
    }
}
