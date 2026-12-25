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

    /// A note on `pdf` over `rect` (page points, top left) of a page, as the reader makes one.
    @MainActor
    @discardableResult
    static func note(on pdf: PDFItem, page index: Int, rect: CGRect, selection: Bool, text: String,
                     into context: ModelContext) -> PDFNote {
        let document = PDFStore.document(for: pdf)!
        let page = document.page(at: index)!
        let portion = PDFStore.portion(of: page, in: document, pageRect: PDFStore.pageSpace(rect, on: page),
                                       isTextSelection: selection)
        let note = PDFNote(pdf: pdf, pageIndex: index, rect: portion.rect, quotedText: portion.text,
                           isTextSelection: selection, snapshot: portion.image)
        note.text = text
        context.insert(note)
        return note
    }
}
#endif
