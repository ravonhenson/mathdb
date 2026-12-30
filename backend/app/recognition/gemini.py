"""Reads printed math with Gemini (Google's API). Every result is checked with the app's
KaTeX; one that won't render goes back to the model once with the error, and if it
still won't render the read fails (422) instead of putting a broken card in front of
the user."""

import io
import json
import logging

import numpy as np
from PIL import Image

from app.katex import KaTeX
from app.recognition.base import RecognizerUnavailable, UnreadableMath
from app.recognition.tidy import tidy

log = logging.getLogger(__name__)

PROMPT = r"""You transcribe printed mathematics from a cropped picture of a textbook page into LaTeX that KaTeX renders.

Rules:
- Transcribe exactly what is printed. Don't solve, simplify, reorder or correct it.
- Give math-mode LaTeX only, with no $, $$, \[ or \] delimiters.
- Several lines become one block, lines separated by \\: \begin{aligned} ... \end{aligned} when the lines continue one derivation (put & before the relation they line up on), otherwise \begin{gathered} ... \end{gathered}.
- An item label such as (a) is \text{(a)}\quad before its line.
- Bold symbols (vectors, matrices) are \mathbf{...}. Upright words or units inside math are \text{...} or \mathrm{...}.
- Leave out equation numbers at the margin such as (2.10), frame lines and boxes, and anything cut off at the edge of the picture.
- Use only commands KaTeX supports. Never use \mbox, \hbox, \kern, \hskip, \boxed, \scalebox or \vrule.
- If there's no math in the picture, set has_math to false and latex to "".
"""

SCHEMA = {
    "type": "object",
    "properties": {"has_math": {"type": "boolean"}, "latex": {"type": "string"}},
    "required": ["has_math", "latex"],
}


class GeminiRecognizer:
    def __init__(self, api_key: str, model: str, thinking_level: str | None = None) -> None:
        self.name = model
        self._api_key = api_key
        self._model = model
        self._thinking_level = thinking_level
        self._client = None
        self._katex = None

    def load(self) -> None:
        from google import genai

        if not self._api_key:
            raise RecognizerUnavailable("No Gemini API key (MATHDB_GEMINI_API_KEY).")
        self._client = genai.Client(api_key=self._api_key)
        self._client.models.get(model=self._model)  # fails now, not on the first read
        self._katex = KaTeX()
        log.info("Gemini %s ready", self._model)

    def read(self, images: list[np.ndarray]) -> list[str]:
        if self._client is None:
            raise RecognizerUnavailable("Gemini isn't set up")
        return [self._read(image) for image in images]

    def _read(self, image: np.ndarray) -> str:
        from google.genai import types

        buffer = io.BytesIO()
        Image.fromarray(image).save(buffer, format="PNG")
        picture = types.Part.from_bytes(data=buffer.getvalue(), mime_type="image/png")
        contents: list = [picture, "Transcribe the math in this picture."]
        for attempt in range(2):
            reply = self._ask(contents)
            if not reply.get("has_math") or not reply.get("latex", "").strip():
                return ""
            latex = tidy(reply["latex"])
            error = self._katex.error(latex)
            if error is None:
                return latex
            log.warning("unrenderable LaTeX (attempt %d): %s", attempt + 1, error)
            contents = [picture, "Transcribe the math in this picture.",
                        types.Content(role="model", parts=[types.Part.from_text(text=json.dumps(reply))]),
                        f"KaTeX can't render that: {error}\nGive a corrected transcription that KaTeX renders."]
        raise UnreadableMath("The math there couldn't be read cleanly. Type it, or write it on the page.")

    def _ask(self, contents: list) -> dict:
        from google.genai import types

        config = types.GenerateContentConfig(
            system_instruction=PROMPT,
            response_mime_type="application/json",
            response_json_schema=SCHEMA,
            thinking_config=types.ThinkingConfig(thinking_level=self._thinking_level) if self._thinking_level else None,
        )
        response = self._client.models.generate_content(model=self._model, contents=contents, config=config)
        try:
            return json.loads(response.text or "{}")
        except json.JSONDecodeError:
            log.warning("Gemini reply wasn't JSON: %r", (response.text or "")[:200])
            return {"has_math": False, "latex": ""}
