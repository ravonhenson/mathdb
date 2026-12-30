import numpy as np
import pytest

from app.recognition.base import RecognizerUnavailable
from tests.conftest import KEY, png


def post(client, data: bytes, **headers):
    return client.post("/v1/latex", files={"image": ("crop.png", data, "image/png")}, headers=headers)


def test_reads_an_image(client, recognizer):
    response = post(client, png(120, 40))
    assert response.status_code == 200
    body = response.json()
    assert body["latex"] == "f(x)=x^{2}+3x"
    assert body["model"] == "fake"
    assert isinstance(body["ms"], int)
    assert recognizer.calls == [[(40, 120, 3)]]  # H×W×RGB


def test_transparent_crop_goes_on_white(client, recognizer, monkeypatch):
    seen = []
    monkeypatch.setattr(recognizer, "read", lambda images: seen.extend(images) or ["x"])
    assert post(client, png(20, 20, mode="RGBA", color=(0, 0, 0, 0))).status_code == 200
    assert seen[0].shape == (20, 20, 3) and (seen[0] == 255).all()


@pytest.mark.parametrize("data, message", [
    (b"", "empty"),
    (b"not an image at all", "isn't an image"),
    (png(4, 4), "too small"),
    (png(5000, 20), "too big"),
])
def test_rejects_bad_images(client, data, message):
    response = post(client, data)
    assert response.status_code == 422
    assert message in response.json()["detail"]


def test_rejects_formats_it_doesnt_take(client):
    import io
    from PIL import Image
    buffer = io.BytesIO()
    Image.new("RGB", (40, 40)).save(buffer, "GIF")
    response = post(client, buffer.getvalue())
    assert response.status_code == 422 and "GIF" in response.json()["detail"]


def test_rejects_large_uploads(make_client):
    with make_client(max_upload_bytes=1000) as client:
        response = post(client, png(120, 40) + b"\0" * 2000)
    assert response.status_code == 413


def test_requires_an_image_field(client):
    assert client.post("/v1/latex").status_code == 422


def test_trims_the_latex(client, recognizer):
    recognizer.answer = "  x^{2}\n"
    assert post(client, png()).json()["latex"] == "x^{2}"


class TestAuth:
    def test_dev_without_keys_is_open(self, client):
        assert post(client, png()).status_code == 200

    def test_keys_are_required_once_set(self, make_client):
        with make_client(api_keys=[KEY]) as client:
            assert post(client, png()).status_code == 401
            assert post(client, png(), **{"X-API-Key": "wrong"}).status_code == 401
            assert post(client, png(), **{"X-API-Key": "test-key"}).status_code == 200

    def test_health_needs_no_key(self, make_client):
        with make_client(api_keys=[KEY]) as client:
            assert client.get("/healthz").status_code == 200

    def test_prod_refuses_to_start_without_keys(self, make_client):
        with pytest.raises(RuntimeError, match="MATHDB_API_KEYS"):
            make_client(env="prod")

    def test_prod_hides_docs(self, make_client):
        with make_client(env="prod", api_keys=[KEY]) as client:
            assert client.get("/docs").status_code == 404


class TestReadiness:
    def test_ready_once_loaded(self, client):
        assert client.get("/readyz").json() == {"ready": True, "model": "fake"}

    def test_a_model_that_fails_to_load_is_reported_not_fatal(self, make_client, recognizer, monkeypatch):
        def fail():
            raise OSError("weights missing")
        monkeypatch.setattr(recognizer, "load", fail)
        with make_client() as client:
            ready = client.get("/readyz")
            assert ready.status_code == 503 and "weights missing" in ready.json()["error"]
            assert client.get("/healthz").status_code == 200
            response = post(client, png())
            assert response.status_code == 503 and response.headers["Retry-After"] == "10"

    def test_reader_errors_while_reading_surface_as_503(self, client, recognizer, monkeypatch):
        def boom(_):
            raise RecognizerUnavailable("gone")
        monkeypatch.setattr(recognizer, "read", boom)
        assert post(client, png()).status_code == 503


@pytest.mark.parametrize("raw, bare", [
    (r"\[x^{2}\]", "x^{2}"),
    (r" \[ \frac{a}{b} \] ", r"\frac{a}{b}"),
    (r"$$x$$", "x"),
    (r"x^{2}", "x^{2}"),
    (r"\[a\]+\[b\]", r"a\]+\[b"),  # only the outer pair: TexTeller gives one formula
])
def test_texteller_output_is_unwrapped(raw, bare):
    from app.recognition.texteller import unwrap
    assert unwrap(raw) == bare


# Real TexTeller output for crops of a textbook page (Lengyel, Mathematics for 3D Game
# Programming, p. 22), after unwrap.
TEXTBOOK = {
    "norm_with_kerns": (
        r"\left|\kern-1.075pt\left|\mathbf{P}\times\mathbf{Q}\right|\kern-1.075pt\right| ^{2}= \left|\kern-1.075pt"
        r"\left|\left\langle P_{y}Q_{z}-P_{z}Q_{y},P_{z}Q_{x}-P_{x}Q_ {z},P_{x}Q_{y}-P_{y}Q_{x}\right\rangle\right|\kern-1.075pt\right|^{2}",
        r"\left\|\mathbf{P}\times\mathbf{Q}\right\| ^{2}= \left\|\left\langle P_{y}Q_{z}-P_{z}Q_{y},P_{z}Q_{x}-P_{x}Q_ {z},"
        r"P_{x}Q_{y}-P_{y}Q_{x}\right\rangle\right\|^{2}",
    ),
    "three_blocks": (
        r"\left|\kern-1.075pt\left|\mathbf{P}\!\times\!\mathbf{Q}\right| \kern-1.075pt\right|^{2} \!= \left(P_{x}^{\,2}+P_{y}^{\,2}\,\right)\] "
        r"\[\qquad\quad-\left(P_{x}Q_{x}+P_{y}Q_{y}\,\right)^{\,2}\] \[= \left|\kern-1.075pt\left|\mathbf{P}\right|\kern-1.075pt\right|^{2}.",
        r"\begin{aligned}\left\|\mathbf{P}\times\mathbf{Q}\right\|^{2} &= \left(P_{x}^{2}+P_{y}^{2}\right) \\ "
        r"&-\left(P_{x}Q_{x}+P_{y}Q_{y}\right)^{2} \\ &= \left\|\mathbf{P}\right\|^{2}.\end{aligned}",
    ),
    "rm_words": (
        r"P_{x}^{\,2}Q_{x}^{\,2}+P_{y}^{\,2}Q_{y}^{\,2}\ {\rm on\ the\ right\ side\ of\ this}",
        r"P_{x}^{2}Q_{x}^{2}+P_{y}^{2}Q_{y}^{2}\ \text{on the right side of this}",
    ),
}


@pytest.mark.parametrize("raw,clean", TEXTBOOK.values(), ids=TEXTBOOK.keys())
def test_textbook_output_is_tidied(raw, clean):
    from app.recognition.tidy import tidy
    assert tidy(raw) == clean


def test_plain_latex_is_left_alone():
    from app.recognition.tidy import tidy
    assert tidy(r"\int\frac{1}{x^{2}+1}dx") == r"\int\frac{1}{x^{2}+1}dx"
    assert tidy(r"\text{a b}\ x") == r"\text{a b}\ x"


def test_katex_check_matches_the_app():
    from app.katex import KaTeX
    katex = KaTeX()
    assert katex.error(r"\begin{aligned}a &= b \\ &= c\end{aligned}") is None
    assert katex.error(r"\text{(a)}\quad \mathbf{P}\cdot\mathbf{Q}") is None
    assert "mbox" in katex.error(r"\mbox{(a)} x")
    assert katex.error(r"a \] \[ b") is not None


class _Unreadable:
    name = "unreadable"

    def load(self):
        pass

    def read(self, images):
        from app.recognition import UnreadableMath
        raise UnreadableMath("couldn't read it")


@pytest.mark.parametrize("recognizer", [_Unreadable()])
def test_unreadable_math_is_a_422(client):
    from tests.conftest import png
    reply = client.post("/v1/latex", files={"image": ("m.png", png(), "image/png")})
    assert reply.status_code == 422 and reply.json()["detail"] == "couldn't read it"


def test_doubled_line_breaks_collapse():
    from app.recognition.tidy import tidy
    assert tidy(r"\begin{gathered}a\\\\ b\\c\end{gathered}") == r"\begin{gathered}a\\ b\\c\end{gathered}"


def test_gemini_key_may_be_a_json_list():
    from app.config import Settings
    assert Settings(_env_file=None, gemini_api_key='["abc"]').gemini_api_key.get_secret_value() == "abc"
    assert Settings(_env_file=None, gemini_api_key="abc").gemini_api_key.get_secret_value() == "abc"


def test_secrets_are_read_by_arn(monkeypatch):
    import app.config as config
    monkeypatch.setattr(config, "_secret", lambda arn: {"keys": '["k1", "k2"]', "gem": '["g1"]'}[arn])
    monkeypatch.setenv("MATHDB_API_KEYS_SECRET", "keys")
    monkeypatch.setenv("MATHDB_GEMINI_API_KEY_SECRET", "gem")
    config.get_settings.cache_clear()
    settings = config.get_settings()
    config.get_settings.cache_clear()
    assert [k.get_secret_value() for k in settings.api_keys] == ["k1", "k2"]
    assert settings.gemini_api_key.get_secret_value() == "g1"
