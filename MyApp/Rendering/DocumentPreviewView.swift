import OSLog
import MathDBCore
import SwiftUI
import WebKit

/// Shows a note's LaTeX layer typeset, exactly as the exported PDF will lay it out
/// (see `DocumentScript`). Works offline.
///
/// The view takes the full height of the document; put it in a scroll view to cap it.
struct DocumentPreviewView: View {
    let document: NoteDocument
    /// Called after each render with `true` if every equation was valid LaTeX.
    var onRendered: (Bool) -> Void = { _ in }

    @State private var page = WebPage()
    @State private var isLoaded = false
    @State private var contentHeight: CGFloat = 44
    @ScaledMetric(relativeTo: .body) private var fontSize: CGFloat = 18

    var body: some View {
        WebView(page)
            .webViewContentBackground(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: contentHeight)
            .task(id: RenderKey(document: document, fontSize: fontSize)) {
                // Lines often finish in quick succession; render once they settle.
                // A newer document cancels this task, so only the last one renders.
                if isLoaded {
                    try? await Task.sleep(for: .milliseconds(120))
                    guard !Task.isCancelled else { return }
                }
                await render()
            }
    }

    private struct RenderKey: Equatable {
        let document: NoteDocument
        let fontSize: CGFloat
    }

    private func render() async {
        let interval = Log.signposter.beginInterval("preview")
        defer { Log.signposter.endInterval("preview", interval) }
        if !isLoaded {
            guard let url = Bundle.main.url(forResource: "katex", withExtension: "html"),
                  let html = try? String(contentsOf: url, encoding: .utf8) else {
                Log.export.error("Preview: katex.html is missing")
                onRendered(false)
                return
            }
            do {
                for try await _ in page.load(html: html) {}
                _ = try await page.callJavaScript(DocumentScript.source)
            } catch {
                // A newer document cancels this render; that isn't a failure.
                if Task.isCancelled { return }
                Log.export.error("Preview: couldn't load KaTeX: \(error)")
                onRendered(false)
                return
            }
            isLoaded = true
        }

        let result: Any?
        do {
            result = try await page.callJavaScript(
                "return await renderDocument(json, fontSize, false)",
                arguments: ["json": document.renderJSON, "fontSize": Double(fontSize)]
            )
        } catch {
            if Task.isCancelled { return }
            Log.export.error("Preview: renderDocument failed: \(error)")
            onRendered(false)
            return
        }
        guard let info = result as? [String: Any] else {
            if Task.isCancelled { return }
            Log.export.error("Preview: render returned \(String(describing: result))")
            onRendered(false)
            return
        }
        if let height = info["height"] as? Double, height > 0 {
            contentHeight = height
        }
        onRendered(info["ok"] as? Bool ?? false)
    }
}
