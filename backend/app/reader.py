"""Runs the recognizer off the event loop, a few images at a time, and reports readiness."""

import asyncio
import logging

import anyio.to_thread
import numpy as np

from app.recognition import MathRecognizer, RecognizerUnavailable

log = logging.getLogger(__name__)


class MathReader:
    def __init__(self, recognizer: MathRecognizer, max_concurrent: int) -> None:
        self.recognizer = recognizer
        self._slots = asyncio.Semaphore(max_concurrent)
        self._ready = False
        self.load_error: str | None = None

    @property
    def ready(self) -> bool:
        return self._ready

    async def load(self) -> None:
        try:
            await anyio.to_thread.run_sync(self.recognizer.load)
            self._ready = True
            log.info("recognizer %s ready", self.recognizer.name)
        except Exception as error:  # noqa: BLE001 - a bad model shouldn't kill the process
            self.load_error = f"{type(error).__name__}: {error}"
            log.exception("recognizer %s failed to load", self.recognizer.name)

    async def read(self, image: np.ndarray) -> str:
        if not self._ready:
            raise RecognizerUnavailable(self.load_error or "The model is still loading.")
        async with self._slots:
            [latex] = await anyio.to_thread.run_sync(self.recognizer.read, [image])
        return latex.strip()
