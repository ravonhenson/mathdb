import CoreGraphics
import PencilKit
import UIKit

/// Renders ink dark on white, at a size Vision's text recognizer reads well.
nonisolated enum InkRasterizer {
    /// Runs off the main actor: rendering a line is a few milliseconds, which adds up
    /// when an Auto line is read word by word.
    @concurrent
    static func image(of strokes: [PKStroke]) async -> CGImage? {
        guard let first = strokes.first else { return nil }
        let bounds = strokes.dropFirst().reduce(first.renderBounds) { $0.union($1.renderBounds) }
        let rect = bounds.insetBy(dx: -12, dy: -12)
        guard rect.width > 0, rect.height > 0 else { return nil }
        let scale = min(4, max(1.5, 128 / rect.height))
        // Light appearance, so black ink isn't inverted to white as in Dark Mode.
        var ink = UIImage()
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            ink = PKDrawing(strokes: strokes).image(from: rect, scale: scale)
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        return UIGraphicsImageRenderer(size: rect.size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: rect.size))
            ink.draw(at: .zero)
        }.cgImage
    }
}
