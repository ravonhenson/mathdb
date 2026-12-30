import io

import pytest
from fastapi.testclient import TestClient
from PIL import Image
from pydantic import SecretStr

from app.config import Settings
from app.main import create_app
from app.recognition.fake import FakeRecognizer


def png(width=120, height=40, mode="RGB", color="white") -> bytes:
    buffer = io.BytesIO()
    Image.new(mode, (width, height), color).save(buffer, "PNG")
    return buffer.getvalue()


@pytest.fixture
def recognizer():
    return FakeRecognizer("f(x)=x^{2}+3x")


@pytest.fixture
def make_client(recognizer):
    def make(**settings):
        app = create_app(Settings(_env_file=None, **settings), lambda _: recognizer)
        return TestClient(app)
    return make


@pytest.fixture
def client(make_client):
    with make_client() as client:
        yield client


KEY = SecretStr("test-key")
