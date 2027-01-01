#if DEBUG
import PDFKit
import SwiftData
import UIKit

/// A small PDF made on the fly for scenarios: five US Letter pages with known text in
/// known places.
enum TestPDF {
    static let pageCount = 5
    static let pageSize = CGSize(width: 612, height: 792)
    /// On page 1 (index 0), in page points from the top left.
    static let definition = "A limit describes the value a function approaches."
    static let definitionRect = CGRect(x: 72, y: 140, width: 468, height: 28)
    /// On page 2 (index 1): printed math, as a picture would show it.
    static let equation = "f(x) = x^2 + 3x"
    static let equationRect = CGRect(x: 72, y: 300, width: 300, height: 40)
    /// Also on page 2: the same equation typeset as a math textbook prints it (italic
    /// serif letters, a raised exponent), for reading printed math.
    static let typesetLaTeX = "f(x)=x^{2}+3x"
    static let typesetRect = CGRect(x: 72, y: 420, width: 260, height: 50)
    /// Only on page 3 (index 2).
    static let searchWord = "Derivative"
    static let searchRect = CGRect(x: 72, y: 220, width: 300, height: 28)

    static func data(title: String) -> Data {
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: pageSize))
        return renderer.pdfData { context in
            for page in 0..<pageCount {
                context.beginPage()
                draw("\(title), page \(page + 1)", in: CGRect(x: 72, y: 72, width: 468, height: 30), size: 22, bold: true)
                switch page {
                case 0: draw(definition, in: definitionRect, size: 16)
                case 1:
                    draw(equation, in: equationRect, size: 26)
                    typeset(in: typesetRect)
                case 2: draw("\(searchWord) of a sum is the sum of derivatives.", in: searchRect, size: 16)
                default: draw("Practice problems for section \(page + 1).", in: CGRect(x: 72, y: 140, width: 468, height: 28), size: 16)
                }
            }
        }
    }

    private static func draw(_ text: String, in rect: CGRect, size: CGFloat, bold: Bool = false) {
        let font = bold ? UIFont.boldSystemFont(ofSize: size) : UIFont.systemFont(ofSize: size)
        (text as NSString).draw(in: rect, withAttributes: [.font: font, .foregroundColor: UIColor.black])
    }

    /// f(x) = x² + 3x in Times: letters italic, digits and symbols upright, 2 raised.
    private static func typeset(in rect: CGRect) {
        let size: CGFloat = 28
        let italic = UIFont(name: "TimesNewRomanPS-ItalicMT", size: size) ?? .italicSystemFont(ofSize: size)
        let upright = UIFont(name: "TimesNewRomanPSMT", size: size) ?? .systemFont(ofSize: size)
        let small = UIFont(name: "TimesNewRomanPSMT", size: size * 0.65) ?? .systemFont(ofSize: size * 0.65)
        let text = NSMutableAttributedString()
        func add(_ string: String, _ font: UIFont, raised: CGFloat = 0) {
            text.append(NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: UIColor.black,
                                                                        .baselineOffset: raised]))
        }
        add("f", italic); add("(", upright); add("x", italic); add(") = ", upright)
        add("x", italic); add("2", small, raised: size * 0.4); add(" + 3", upright); add("x", italic)
        text.draw(in: rect)
    }

    /// The PDF as a file named `title`.pdf in a fresh temporary folder, as the Files
    /// picker would hand it over.
    static func file(title: String) -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "\(title).pdf")
        try? data(title: title).write(to: url)
        return url
    }

    /// A small book written out by hand, for what the renderer above can't make: a table
    /// of contents and printed page numbers (i, ii, 1, 2, 3). Page ii is a "scan" (shapes,
    /// no text); page 2 breaks "cross product" over a line and hyphenates "vectors".
    static let bookPages = [["Preface", "How to read this book."], [], ["Chapter 1 Vectors", "A vector has a length."],
                            ["1.1 Products", "Take the cross", "product of two vec-", "tors in space."], ["Chapter 2 Matrices", "A matrix acts on a vector."]]

    static func bookData() -> Data {
        var objects = ["<< /Type /Catalog /Pages 2 0 R /Outlines 4 0 R /PageLabels << /Nums [0 << /S /r >> 2 << /S /D /St 1 >>] >> >>"]
        let firstPage = 9
        let kids = bookPages.indices.map { "\(firstPage + $0 * 2) 0 R" }.joined(separator: " ")
        objects.append("<< /Type /Pages /Count \(bookPages.count) /Kids [\(kids)] >>")
        objects.append("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>")
        func dest(_ page: Int) -> String { "/Dest [\(firstPage + page * 2) 0 R /Fit]" }
        objects.append("<< /Type /Outlines /First 5 0 R /Last 8 0 R /Count 4 >>")
        objects.append("<< /Title (Preface) /Parent 4 0 R /Next 6 0 R \(dest(0)) >>")
        objects.append("<< /Title (Chapter 1 Vectors) /Parent 4 0 R /Prev 5 0 R /Next 8 0 R /First 7 0 R /Last 7 0 R /Count 1 \(dest(2)) >>")
        objects.append("<< /Title (1.1 Products) /Parent 6 0 R \(dest(3)) >>")
        objects.append("<< /Title (Chapter 2 Matrices) /Parent 4 0 R /Prev 6 0 R \(dest(4)) >>")
        for (index, lines) in bookPages.enumerated() {
            objects.append("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 3 0 R >> >> /Contents \(firstPage + index * 2 + 1) 0 R >>")
            let content = lines.isEmpty ? "0.3 g 100 300 400 200 re f 150 550 120 60 re f"
                : "BT /F1 20 Tf 26 TL 72 700 Td " + lines.map { "(\($0)) Tj T*" }.joined(separator: " ") + " ET"
            objects.append("<< /Length \(content.utf8.count) >>\nstream\n\(content)\nendstream")
        }
        var file = "%PDF-1.4\n"
        var offsets: [Int] = []
        for (index, object) in objects.enumerated() {
            offsets.append(file.utf8.count)
            file += "\(index + 1) 0 obj\n\(object)\nendobj\n"
        }
        let table = file.utf8.count
        file += "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
            + offsets.map { String(format: "%010d 00000 n \n", $0) }.joined()
            + "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(table)\n%%EOF\n"
        return Data(file.utf8)
    }

    /// Imports the book above.
    @MainActor
    @discardableResult
    static func importBook(title: String, into context: ModelContext) throws -> PDFItem {
        let url = file(title: title)
        try bookData().write(to: url)
        return try PDFStore.importFile(at: url, into: context)
    }

    /// A file named .pdf that isn't one.
    static func brokenFile() -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString)-broken.pdf")
        try? Data("not a pdf".utf8).write(to: url)
        return url
    }

    /// Imports a test PDF into `context`.
    @MainActor
    @discardableResult
    static func importPDF(title: String, into context: ModelContext) throws -> PDFItem {
        try PDFStore.importFile(at: file(title: title), into: context)
    }

    /// As long and as mathematical as Claude's real ones.
    static let longAnswer = #"""
        The cross product of two vectors gives a new vector **perpendicular to both**. Its length is the area of the parallelogram they span:

        $$\|\mathbf{P}\times\mathbf{Q}\| = \|\mathbf{P}\|\,\|\mathbf{Q}\|\sin\alpha$$

        **In components**

        $$\mathbf{P}\times\mathbf{Q} = \begin{bmatrix} P_yQ_z - P_zQ_y \\ P_zQ_x - P_xQ_z \\ P_xQ_y - P_yQ_x \end{bmatrix}$$

        Two things to notice:

        1. Each component leaves out its own axis: the $x$ component uses only $y$ and $z$.
        2. Swapping the vectors flips the sign, so $\mathbf{Q}\times\mathbf{P} = -(\mathbf{P}\times\mathbf{Q})$.

        To see why it's perpendicular, take the dot product with $\mathbf{P}$:

        $$\mathbf{P}\cdot(\mathbf{P}\times\mathbf{Q}) = P_x(P_yQ_z - P_zQ_y) + P_y(P_zQ_x - P_xQ_z) + P_z(P_xQ_y - P_yQ_x) = 0$$

        Every term appears twice with opposite signs, so they cancel. The same works for $\mathbf{Q}$.

        ---

        The book defines it on p. 2; the area reading is my addition. Want to try one with numbers?
        """#
}
#endif
