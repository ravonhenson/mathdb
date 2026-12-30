import numpy as np


class FakeRecognizer:
    """For tests and for running the API without the model."""

    name = "fake"

    def __init__(self, answer: str = "x^{2}") -> None:
        self.answer = answer
        self.calls: list[list[tuple[int, ...]]] = []

    def load(self) -> None:
        pass

    def read(self, images: list[np.ndarray]) -> list[str]:
        self.calls.append([image.shape for image in images])
        return [self.answer for _ in images]
