import OSLog
import MathDBCore
import UIKit
import WebKit

/// Exports a note's LaTeX layer: a typeset, paginated US Letter PDF (the note's
/// finished form), or the `.tex` source.
///
/// The PDF is rendered on the device from the same KaTeX typesetting as the preview
/// (`DocumentScript`), with the page's margins. A real TeX engine isn't available on
/// iOS; the `.tex` export compiles with pdflatex for full LaTeX output.
@MainActor
enum DocumentExporter {
    enum ExportError: LocalizedError {
        case rendererMissing
        case renderFailed

        var errorDescription: String? {
            switch self {
            case .rendererMissing: "katex.html is missing from the app bundle. Run tools/build_katex_html.py."
            case .renderFailed: "The document couldn't be typeset."
            }
        }
    }

    /// US Letter, in points.
    static let paperSize = CGSize(width: 612, height: 792)
    /// Body text size for print, in CSS pixels; about LaTeX's default 11–12 pt.
    private static let printFontSize = 16

    /// Writes the PDF to a temporary file named after the note and returns its URL.
    static func pdfFile(for document: NoteDocument, named name: String) async throws -> URL {
        let url = try exportURL(named: name, extension: "pdf")
        try await pdfData(for: document).write(to: url, options: .atomic)
        return url
    }

    /// Writes the `.tex` source to a temporary file named after the note and returns its URL.
    static func texFile(for document: NoteDocument, named name: String) throws -> URL {
        let url = try exportURL(named: name, extension: "tex")
        try document.texSource.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    static func pdfData(for document: NoteDocument) async throws -> Data {
        let interval = Log.signposter.beginInterval("export")
        defer { Log.signposter.endInterval("export", interval) }
        guard let url = Bundle.main.url(forResource: "katex", withExtension: "html"),
              let html = try? String(contentsOf: url, encoding: .utf8) else {
            throw ExportError.rendererMissing
        }

        // WebKit only lays out and prints reliably for a web view in a window, so attach
        // it out of sight for the duration of the export.
        let webView = WKWebView(frame: CGRect(origin: CGPoint(x: -10_000, y: 0), size: paperSize))
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first { $0.isKeyWindow }
        window?.addSubview(webView)
        defer { webView.removeFromSuperview() }

        let loader = LoadWaiter()
        webView.navigationDelegate = loader
        webView.loadHTMLString(html, baseURL: nil)
        try await loader.wait()

        _ = try await webView.callAsyncJavaScript(DocumentScript.source, contentWorld: .page)
        let result = try await webView.callAsyncJavaScript(
            "return await renderDocument(json, fontSize, true)",
            arguments: ["json": document.renderJSON(includingPlaceholders: false), "fontSize": printFontSize],
            contentWorld: .page
        )
        guard result is [String: Any] else { throw ExportError.renderFailed }

        let margin = document.page.horizontalMargin
        let renderer = PageRenderer(paper: CGRect(origin: .zero, size: paperSize), margin: margin)
        renderer.addPrintFormatter(webView.viewPrintFormatter(), startingAtPageAt: 0)

        let data = NSMutableData()
        UIGraphicsBeginPDFContextToData(data, renderer.paperRect, [kCGPDFContextTitle as String: document.title])
        renderer.prepare(forDrawingPages: NSRange(location: 0, length: renderer.numberOfPages))
        for page in 0..<renderer.numberOfPages {
            UIGraphicsBeginPDFPage()
            renderer.drawPage(at: page, in: UIGraphicsGetPDFContextBounds())
        }
        UIGraphicsEndPDFContext()
        return data as Data
    }

    private static func exportURL(named name: String, extension fileExtension: String) throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appending(path: "Exports", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let safeName = name
            .components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>"))
            .joined(separator: "-")
            .trimmingCharacters(in: .whitespaces)
        return directory.appending(path: "\(safeName.isEmpty ? "Note" : safeName).\(fileExtension)")
    }
}

/// A print renderer with a fixed paper size and equal margins on every side.
private final class PageRenderer: UIPrintPageRenderer {
    private let paper: CGRect
    private let margin: CGFloat

    init(paper: CGRect, margin: CGFloat) {
        self.paper = paper
        self.margin = margin
        super.init()
    }

    override var paperRect: CGRect { paper }
    override var printableRect: CGRect { paper.insetBy(dx: margin, dy: margin) }
}

/// Waits for a web view's page load to finish.
private final class LoadWaiter: NSObject, WKNavigationDelegate {
    private var continuation: CheckedContinuation<Void, any Error>?
    private var result: Result<Void, any Error>?

    func wait() async throws {
        if let result { return try result.get() }
        try await withCheckedThrowingContinuation { continuation = $0 }
    }

    private func finish(_ result: Result<Void, any Error>) {
        guard self.result == nil else { return }
        self.result = result
        continuation?.resume(with: result)
        continuation = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finish(.success(()))
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        finish(.failure(error))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: any Error) {
        finish(.failure(error))
    }
}
