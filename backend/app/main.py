import logging
import time
from collections.abc import Callable
from contextlib import asynccontextmanager
from typing import Annotated

from fastapi import Depends, FastAPI, File, HTTPException, Request, UploadFile
from fastapi.responses import JSONResponse
from pydantic import BaseModel

from app import images
from app.auth import require_api_key
from app.config import Settings, get_settings
from app.reader import MathReader
from app.recognition import MathRecognizer, RecognizerUnavailable, UnreadableMath

log = logging.getLogger("mathdb")


class LatexResult(BaseModel):
    latex: str
    model: str
    ms: int


def make_recognizer(settings: Settings) -> MathRecognizer:
    if settings.recognizer == "fake":
        from app.recognition.fake import FakeRecognizer
        return FakeRecognizer()
    if settings.recognizer == "gemini":
        from app.recognition.gemini import GeminiRecognizer
        return GeminiRecognizer(settings.gemini_api_key.get_secret_value(), settings.gemini_model,
                                settings.gemini_thinking or None)
    from app.recognition.texteller import TexTellerRecognizer
    return TexTellerRecognizer(device=settings.device, num_beams=settings.num_beams)


def create_app(
    settings: Settings | None = None,
    recognizer_factory: Callable[[Settings], MathRecognizer] = make_recognizer,
) -> FastAPI:
    settings = settings or get_settings()
    if settings.env == "prod" and not settings.api_keys:
        raise RuntimeError("MATHDB_API_KEYS is required in prod.")

    @asynccontextmanager
    async def lifespan(app: FastAPI):
        reader = MathReader(recognizer_factory(settings), settings.max_concurrent)
        app.state.reader = reader
        await reader.load()
        yield

    app = FastAPI(title="mathdb", version="0.1.0", lifespan=lifespan,
                  docs_url="/docs" if settings.env == "dev" else None, redoc_url=None)
    app.dependency_overrides[get_settings] = lambda: settings

    def get_reader(request: Request) -> MathReader:
        return request.app.state.reader

    @app.exception_handler(UnreadableMath)
    async def unreadable(_: Request, error: UnreadableMath):
        return JSONResponse({"detail": str(error)}, status_code=422)

    @app.exception_handler(RecognizerUnavailable)
    async def unavailable(_: Request, error: RecognizerUnavailable):
        return JSONResponse({"detail": str(error)}, status_code=503, headers={"Retry-After": "10"})

    @app.get("/healthz")
    async def healthz() -> dict:
        """The process is up."""
        return {"ok": True}

    @app.get("/readyz")
    async def readyz(reader: Annotated[MathReader, Depends(get_reader)]):
        """The model is loaded and requests will be read."""
        if not reader.ready:
            return JSONResponse({"ready": False, "error": reader.load_error}, status_code=503)
        return {"ready": True, "model": reader.recognizer.name}

    @app.post("/v1/latex", response_model=LatexResult, dependencies=[Depends(require_api_key)])
    async def read_latex(
        reader: Annotated[MathReader, Depends(get_reader)],
        image: Annotated[UploadFile, File(description="A PNG or JPEG crop of one piece of math.")],
    ) -> LatexResult:
        data = await image.read(settings.max_upload_bytes + 1)
        if len(data) > settings.max_upload_bytes:
            raise HTTPException(413, "The image is too large.")
        try:
            pixels = images.decode(data, max_pixels=settings.max_pixels, max_side=settings.max_side)
        except images.BadImage as error:
            raise HTTPException(422, str(error)) from None
        start = time.perf_counter()
        latex = await reader.read(pixels)
        ms = round((time.perf_counter() - start) * 1000)
        log.info("read %dx%d in %d ms", pixels.shape[1], pixels.shape[0], ms)
        return LatexResult(latex=latex, model=reader.recognizer.name, ms=ms)

    return app


def app() -> FastAPI:
    """Factory for uvicorn: `uvicorn app.main:app --factory`."""
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(name)s %(message)s")
    return create_app()
