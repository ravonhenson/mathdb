"""Checks LaTeX with the same KaTeX build the app renders cards with
(MyApp/Rendering/katex.html; copied to app/recognition/katex.min.js). A result that
fails here would show as an error on the card."""

import threading
from pathlib import Path

import quickjs

_SCRIPT = Path(__file__).parent / "recognition" / "katex.min.js"


class KaTeX:
    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._context = quickjs.Context()
        self._context.eval("var window = globalThis; var self = globalThis; var document = undefined;")
        self._context.eval(_SCRIPT.read_text())
        self._check = self._context.eval(
            "(function (latex) { try { katex.renderToString(latex, {displayMode: true, throwOnError: true});"
            " return ''; } catch (e) { return String(e.message || e); } })")

    def error(self, latex: str) -> str | None:
        """KaTeX's error for `latex` as display math, or None when it renders."""
        with self._lock:
            message = self._check(latex)
        return message or None
