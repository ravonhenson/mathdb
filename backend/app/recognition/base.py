from typing import Protocol

import numpy as np


class RecognizerUnavailable(RuntimeError):
    """The model isn't loaded (still starting, or failed to load)."""


class UnreadableMath(ValueError):
    """The picture was read, but not into math the app can show (a 422)."""


class MathRecognizer(Protocol):
    """Reads pictures of math into LaTeX. Blocking; the API runs it off the event loop."""

    name: str

    def load(self) -> None:
        """Load weights. Slow; called once at startup."""

    def read(self, images: list[np.ndarray]) -> list[str]:
        """One LaTeX string per RGB image (H×W×3, uint8)."""
