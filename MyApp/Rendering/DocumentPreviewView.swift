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
    /// When set, a document taller than this is typeset smaller (down to a floor) so
    /// all of it shows in a box of this height, instead of being cut off.
    var fitHeight: CGFloat? = nil
    /// Laid out for a card: prose left-aligned instead of justified.
    var isCard = false
    /// Shown as plain text until the first render is ready, so there's never a blank
    /// box while WebKit and KaTeX load (seconds on a cold start).
    var placeholder: String? = nil
    /// Called after each render with `true` if every equation was valid LaTeX.
    var onRendered: (Bool) -> Void = { _ in }

    /// Taken from `KaTeXPages` when shown, given back when not: a page with KaTeX
    /// already loaded typesets in one script call instead of parsing it all again.
    @State private var page: WebPage?
    @State private var hasRendered = false
    @State private var appearedAt = Date.now
    @State private var isLoaded = false
    @State private var loading: Task<Bool, Never>?
    @State private var contentHeight: CGFloat = 44
    /// Laid out again when the width changes: wrapping, and so the fitted size, depend on it.
    @State private var width: CGFloat = 0
    @ScaledMetric(relativeTo: .body) private var fontSize: CGFloat = 18

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let page {
                WebView(page)
                    .webViewContentBackground(.hidden)
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(height: hasRendered || placeholder == nil ? contentHeight : 1)
                    .opacity(hasRendered || placeholder == nil ? 1 : 0)
            } else {
                Color.clear.frame(height: placeholder == nil ? contentHeight : 1)
            }
            if !hasRendered, let placeholder {
                Text(placeholder)
                    .font(.system(size: fontSize, design: .serif))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel(placeholder)
            }
        }
            .onGeometryChange(for: CGFloat.self) { ($0.size.width).rounded() } action: { width = $0 }
            .onAppear {
                guard page == nil else { return }
                let taken = KaTeXPages.take()
                page = taken.page
                isLoaded = taken.isLoaded
                appearedAt = .now
            }
            .onDisappear {
                if let page, isLoaded { KaTeXPages.give(page) }
                page = nil
                isLoaded = false
                loading = nil
                hasRendered = false
            }
            .task(id: RenderKey(document: document, fontSize: fontSize, width: width, isCard: isCard,
                                page: page.map(ObjectIdentifier.init))) {
                guard width > 0, page != nil else { return }
                // Lines often finish in quick succession; render once they settle.
                // A newer document cancels this task, so only the last one renders.
                if isLoaded {
                    try? await Task.sleep(for: .milliseconds(120))
                    guard !Task.isCancelled else { return }
                }
                await render()
            }
    }

    /// Fills the pool of loaded pages at launch, so the first card or note preview
    /// typesets straight away.
    @MainActor static func warmUp() {
        KaTeXPages.fill()
    }

    private struct RenderKey: Equatable {
        let document: NoteDocument
        let fontSize: CGFloat
        let width: CGFloat
        let isCard: Bool
        let page: ObjectIdentifier?
    }

    /// Loads KaTeX into the page once. Renders wait for it; a render that's cancelled
    /// (a newer document, a new width) doesn't cancel the load, so two loads never race.
    private func loaded() async -> Bool {
        if isLoaded { return true }
        guard let page else { return false }
        let load = loading ?? Task { @MainActor in await KaTeXPages.load(page) }
        loading = load
        let ok = await load.value
        if ok { isLoaded = true } else { loading = nil }
        return ok
    }

    private func render() async {
        let interval = Log.signposter.beginInterval("preview")
        defer { Log.signposter.endInterval("preview", interval) }
        guard await loaded() else {
            if !Task.isCancelled { onRendered(false) }
            return
        }

        var result: Any?
        do {
            var arguments: [String: Any] = ["json": document.renderJSON, "fontSize": Double(fontSize), "card": isCard]
            arguments["fit"] = fitHeight.map(Double.init) ?? 0
            arguments["width"] = Double(width)
            guard let page else { return }
            result = try await page.callJavaScript(
                "return await renderDocument(json, fontSize, false, card, fit, width)", arguments: arguments)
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
        // A newer render (new text or width) has the say.
        guard !Task.isCancelled, info["stale"] as? Bool != true else { return }
        if let height = info["height"] as? Double, height > 0 {
            contentHeight = height
        }
        if !hasRendered {
            hasRendered = true
            Log.export.info("Preview: first render after \(Date.now.timeIntervalSince(appearedAt), format: .fixed(precision: 2)) s")
        }
        onRendered(info["ok"] as? Bool ?? false)
    }
}

/// Pages with KaTeX and the document script loaded, ready to typeset. `katex.html` is
/// 640 KB with its fonts inside; parsing it takes a second or more per page, which a
/// card's back showing on reveal would otherwise wait for every time.
@MainActor
enum KaTeXPages {
    private static var ready: [WebPage] = []
    private static var filling = 0
    /// Enough for a study card's two sides and the next to come.
    private static let target = 3
    private static let maxKept = 8

    /// Loads pages in the background until `target` are ready.
    static func fill() {
        while ready.count + filling < target {
            filling += 1
            let page = WebPage()
            Task { @MainActor in
                let start = Date.now
                let ok = await load(page)
                filling -= 1
                if ok {
                    ready.append(page)
                    Log.export.info("Preview: a page loaded in \(Date.now.timeIntervalSince(start), format: .fixed(precision: 2)) s; \(ready.count) ready")
                }
            }
        }
    }

    /// A ready page if there is one (and starts loading another), else a new, empty one.
    static func take() -> (page: WebPage, isLoaded: Bool) {
        defer { fill() }
        if let page = ready.popLast() { return (page, true) }
        return (WebPage(), false)
    }

    /// A loaded page no longer shown, to use again.
    static func give(_ page: WebPage) {
        if ready.count < maxKept { ready.append(page) }
    }

    static func load(_ page: WebPage) async -> Bool {
        guard let url = Bundle.main.url(forResource: "katex", withExtension: "html"),
              let html = try? String(contentsOf: url, encoding: .utf8) else {
            Log.export.error("Preview: katex.html is missing")
            return false
        }
        do {
            for try await _ in page.load(html: html) {}
            _ = try await page.callJavaScript(DocumentScript.source)
            return true
        } catch {
            Log.export.error("Preview: couldn't load KaTeX: \(error)")
            return false
        }
    }
}
