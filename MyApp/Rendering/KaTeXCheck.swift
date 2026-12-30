import Foundation
import JavaScriptCore
import OSLog

/// Whether LaTeX renders with the app's KaTeX (the copy in katex.html that cards use),
/// without a web view. Math from the server is checked before it goes on a card, so a
/// bad read is a message, never a card that shows an error.
@MainActor
enum KaTeXCheck {
    private static let render: JSValue? = {
        guard let url = Bundle.main.url(forResource: "katex", withExtension: "html"),
              let html = try? String(contentsOf: url, encoding: .utf8),
              let context = JSContext() else {
            Log.export.error("KaTeXCheck: katex.html is missing")
            return nil
        }
        context.evaluateScript("var window = this; var self = this; var document = undefined;")
        let pattern = try? NSRegularExpression(pattern: "<script[^>]*>([\\s\\S]*?)</script>")
        for match in pattern?.matches(in: html, range: NSRange(html.startIndex..., in: html)) ?? [] {
            guard let range = Range(match.range(at: 1), in: html) else { continue }
            let script = String(html[range])
            if script.contains("katex"), script.count > 10_000 { context.evaluateScript(script) }
        }
        return context.evaluateScript("""
            (function (latex) {
              try { katex.renderToString(latex, {displayMode: true, throwOnError: true}); return ""; }
              catch (e) { return String(e.message || e); }
            })
            """)
    }()

    /// KaTeX's error for `latex` as display math; nil when it renders (or when the
    /// check itself isn't available, so a missing file never blocks a card).
    static func error(_ latex: String) -> String? {
        guard let render, let message = render.call(withArguments: [latex])?.toString(), !message.isEmpty,
              message != "undefined" else { return nil }
        return message
    }
}
