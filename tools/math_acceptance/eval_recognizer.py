"""Reads every crop in a corpus (see crops.swift) with the backend's recognizer, in
parallel, and writes results-<model>.json: LaTeX (already checked with the app's
KaTeX), whether the read failed, and how long it took.
Run from backend/: uv run python ../tools/math_acceptance/eval_recognizer.py <corpus> <model> [thinking]"""
import json
import os
import pathlib
import sys
import time
from concurrent.futures import ThreadPoolExecutor

import numpy as np
from PIL import Image

sys.path.insert(0, os.getcwd())
from app.recognition import UnreadableMath  # noqa: E402
from app.recognition.gemini import GeminiRecognizer  # noqa: E402

corpus, model = pathlib.Path(sys.argv[1]), sys.argv[2]
thinking = sys.argv[3] if len(sys.argv) > 3 else None
recognizer = GeminiRecognizer(os.environ["MATHDB_GEMINI_API_KEY"], model, thinking)
recognizer.load()
items = json.loads((corpus / "manifest.json").read_text())


def read(item):
    image = np.array(Image.open(corpus / f"{item['name']}.png").convert("RGB"))
    start = time.perf_counter()
    try:
        latex, error = recognizer.read([image])[0], None
    except UnreadableMath as failure:
        latex, error = None, str(failure)
    except Exception as failure:  # noqa: BLE001 - an API error is a result too
        latex, error = None, f"{type(failure).__name__}: {failure}"
    return {**item, "latex": latex, "error": error, "ms": round((time.perf_counter() - start) * 1000)}


with ThreadPoolExecutor(8) as pool:
    results = list(pool.map(read, items))
suffix = model + (f"-{thinking}" if thinking else "")
(corpus / f"results-{suffix}.json").write_text(json.dumps(results, indent=1))
ms = sorted(r["ms"] for r in results)
print(f"{suffix}: {sum(r['error'] is None for r in results)}/{len(results)} read, "
      f"{sum(r['latex'] == '' for r in results)} no math, failed: {[r['name'] for r in results if r['error']]}, "
      f"median {ms[len(ms)//2]} ms, p90 {ms[int(len(ms)*.9)]} ms")
