# mathdb backend

FastAPI service that reads pictures of math into LaTeX with
Gemini (`gemini-3.8-flash`, low thinking; set `MATHDB_GEMINI_API_KEY`) by default; every result is
checked with the app's own KaTeX (`app/katex.py`), and one that won't render is sent back
once, then refused with a 422. The older local model is still here:
[TexTeller](https://github.com/OleehyO/TexTeller) (Apache-2.0, weights `OleehyO/TexTeller`
on Hugging Face, about 1.1 GB). The app will send crops circled on a PDF.

## Run

```sh
uv sync --extra model            # Python 3.12 venv in .venv (TexTeller pins transformers 4.47)
uv run uvicorn app.main:app --factory --reload
```

The first start downloads the weights to `~/.cache/huggingface` (`HF_HOME`). Until the
model is loaded, `/readyz` and `/v1/latex` answer 503 with `Retry-After`.

Without the model: `MATHDB_RECOGNIZER=fake uv run uvicorn app.main:app --factory`.

## API

| | |
|---|---|
| `POST /v1/latex` | multipart field `image` (PNG, JPEG, HEIF, WebP; at most 4 MB, 4096 px a side, 4 MP). Header `X-API-Key`. Returns `{"latex": "x^{2}", "model": "texteller-3", "ms": 380}`: bare LaTeX, no `$` or `\[ \]`. 422 with a reason for a bad image, 413 too large, 401 bad key, 503 model not ready. |
| `GET /healthz` | the process is up (liveness) |
| `GET /readyz` | the model is loaded (readiness) |
| `GET /docs` | OpenAPI UI, dev only |

## Settings

Environment, prefix `MATHDB_` (or `.env`): `ENV` (dev/prod), `API_KEYS` (JSON list; required
in prod, and with none in dev there's no auth), `RECOGNIZER` (gemini/texteller/fake), `GEMINI_API_KEY`, `GEMINI_MODEL`, `GEMINI_THINKING`, `DEVICE`
(auto/cpu/cuda/mps), `NUM_BEAMS`, `MAX_CONCURRENT` (reads at once per process, default 1),
`MAX_UPLOAD_BYTES`, `MAX_PIXELS`, `MAX_SIDE`.

## Layout

- `app/main.py`: `create_app(settings, recognizer_factory)`, routes, lifespan.
- `app/reader.py`: runs the recognizer in a thread, `MAX_CONCURRENT` at a time; readiness.
- `app/recognition/`: `MathRecognizer` protocol; `gemini.py` (default), `texteller.py` (local model), `tidy.py` (LaTeX clean-up), `fake.py` (tests). The real-textbook check is in `../tools/math_acceptance/`.
- `app/images.py`: checks the upload (header size before decoding), fixes EXIF rotation,
  puts transparent crops on white.
- `app/auth.py`: API keys, constant-time compare.

## Test

```sh
uv run pytest                                  # fast, uses the fake recognizer
uv run python tools/smoke.py --url http://127.0.0.1:8000   # real model, typeset formulas
```

The smoke test on an M5, CPU: 9/10 exact (the miss: `\text{cos}` for `\cos`), median
0.39 s a formula.

## Deploy

Deployed on AWS Lambda with a Function URL; see `deploy/README.md`. `Dockerfile` builds a
small linux/arm64 image (no model in it; Gemini does the reading) with the Lambda Web
Adapter, so the same image also runs with plain `docker run`.

Not yet: batching several crops a request, rate limits per key, metrics.
