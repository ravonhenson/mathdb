"""TexTeller (Apache-2.0, github.com/OleehyO/TexTeller): a ViT encoder and a RoBERTa
decoder trained on 80M formula images, printed and handwritten. Weights come from
Hugging Face (OleehyO/TexTeller) on first load and are cached (HF_HOME)."""

import logging
import re

import numpy as np

from app.recognition.base import RecognizerUnavailable
from app.recognition.tidy import tidy

log = logging.getLogger(__name__)


class TexTellerRecognizer:
    name = "texteller-3"

    def __init__(self, device: str = "auto", num_beams: int = 1) -> None:
        self._device_setting = device
        self._num_beams = num_beams
        self._model = None
        self._tokenizer = None
        self._device = None

    def load(self) -> None:
        import torch
        from texteller import load_model, load_tokenizer

        self._device = torch.device(self._resolve_device(torch))
        log.info("loading TexTeller on %s", self._device)
        self._model = load_model()
        self._tokenizer = load_tokenizer()
        log.info("TexTeller loaded; torch uses %d threads", torch.get_num_threads())

    def read(self, images: list[np.ndarray]) -> list[str]:
        if self._model is None:
            raise RecognizerUnavailable("TexTeller isn't loaded")
        from texteller import img2latex

        # keep_style keeps \mathbf, \mathrm and the like (vectors, units).
        results = img2latex(self._model, self._tokenizer, images, device=self._device,
                            num_beams=self._num_beams, keep_style=True)
        return [tidy(unwrap(latex)) for latex in results]

    def _resolve_device(self, torch) -> str:
        if self._device_setting != "auto":
            return self._device_setting
        return "cuda" if torch.cuda.is_available() else "cpu"


_DISPLAY = re.compile(r"^\s*(?:\\\[(?P<a>.*)\\\]|\$\$(?P<b>.*)\$\$)\s*$", re.DOTALL)


def unwrap(latex: str) -> str:
    """TexTeller wraps formulas in \\[ … \\]; the API returns bare LaTeX."""
    match = _DISPLAY.match(latex)
    if match:
        latex = match.group("a") if match.group("a") is not None else match.group("b")
    return latex.strip()
