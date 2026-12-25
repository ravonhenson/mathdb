import MathDBCore
import PencilKit
import SwiftUI

/// One side of a card: its text typeset (prose with inline and displayed math), then
/// its handwriting, on white like the page it was written on.
struct CardFaceView: View {
    let text: String
    /// `PKDrawing` data.
    var ink: Data?
    /// A picture (PNG), such as a portion of a PDF.
    var image: Data? = nil
    /// Called after each render with `true` if every equation was valid LaTeX.
    var onRendered: (Bool) -> Void = { _ in }

    @Environment(\.displayScale) private var displayScale
    @State private var inkImage: UIImage?

    private var document: NoteDocument { CardText.document(text) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !document.isEmpty {
                DocumentPreviewView(document: document, onRendered: onRendered)
            }
            if let image, let picture = UIImage(data: image) {
                Image(uiImage: picture)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: picture.size.width, maxHeight: 360)
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("Card picture")
            }
            if let inkImage {
                Image(uiImage: inkImage)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: inkImage.size.width)
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("Handwriting")
            }
        }
        .task(id: ink) {
            inkImage = ink.flatMap { Self.image(of: $0, scale: displayScale) }
        }
    }

    static func image(of data: Data, scale: CGFloat) -> UIImage? {
        guard let drawing = try? PKDrawing(data: data), !drawing.strokes.isEmpty else { return nil }
        // Always drawn as on paper (dark ink); the card's background is white.
        var image: UIImage?
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            image = drawing.image(from: drawing.bounds.insetBy(dx: -8, dy: -8), scale: scale)
        }
        return image
    }
}

/// A card face on a white rounded card.
struct CardSurface<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.white, in: .rect(cornerRadius: 16))
            .environment(\.colorScheme, .light)
            .shadow(color: .black.opacity(0.08), radius: 6, y: 2)
    }
}

#Preview {
    CardSurface {
        CardFaceView(text: "Differentiate $f(x)=x^2\\sin x$.\n$$f'(x)=2x\\sin x+x^2\\cos x$$")
    }
    .padding()
}
