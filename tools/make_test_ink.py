"""Build handwriting fixtures for the app's study scenarios from MathWriting glyphs.

    ml/venv/bin/python tools/make_test_ink.py ~/repos/datasets   # -> MyApp/Support/TestInk/ink-fixtures.json

Stitches real handwritten glyphs from the dataset's `symbols/` (as its own synthetic
inks are made) into lines like f'(x)=3x^{2}, so scenarios can write on the page and in
the answer box without an Apple Pencil. Each line is rebuilt from different glyphs until
the trained model (ml/checkpoints/best.pt) reads it as intended, so a scenario failure
points at the app, not at an unreadable fixture. Coordinates are page points (the page is 612
wide), baseline of the first line at y=120. Glyphs are picked with a fixed seed, so the
output is stable. MathWriting is CC BY-NC-SA 4.0.
"""
from __future__ import annotations

import json
import random
import re
import sys
from collections import defaultdict
from pathlib import Path

OUT = Path(__file__).resolve().parent.parent / "MyApp" / "Support" / "TestInk" / "ink-fixtures.json"

# What the model may read each line as (spaces removed).
EXPECTED = {
    "f(x)=x^3": {"f(x)=x^{3}"},
    "f'(x)=3x^2": {"f'(x)=3x^{2}", "f^{\\prime}(x)=3x^{2}", "f^{'}(x)=3x^{2}"},
    "3x^2": {"3x^{2}"},
    "3x": {"3x"},
    "2x=8": {"2x=8"},
    "x=4": {"x=4"},
    "x=5": {"x=5"},
}

# The lines scenarios write. Tokens: glyph labels, with "^" starting a one-token superscript.
LINES = {
    "f(x)=x^3": ["f", "(", "x", ")", "=", "x", "^", "3"],
    "f'(x)=3x^2": ["f", "\\prime", "(", "x", ")", "=", "3", "x", "^", "2"],
    "3x^2": ["3", "x", "^", "2"],
    "3x": ["3", "x"],
    "2x=8": ["2", "x", "=", "8"],
    "x=4": ["x", "=", "4"],
    "x=5": ["x", "=", "5"],
    # Words, for text lines. Scenarios set these strokes to Text mode; the math model
    # can't check them, so they're built from a fixed seed without verification.
    "slope": ["s", "l", "o", "p", "e"],
    "Let": ["L", "e", "t"],
}

HEIGHT = 34.0                       # a digit or tall letter
SMALL = {"x", "e", "a", "c", "o", "u", "v", "w", "z", "n", "m", "r", "s", "p"}
OPERATORS = {"=", "+", "-"}
GAP = 7.0


def read_strokes(path: Path) -> list[list[tuple[float, float, float]]]:
    text = path.read_text(encoding="utf-8")
    strokes = []
    for trace in re.findall(r"<trace[^>]*>([^<]*)</trace>", text):
        points = []
        for point in trace.strip().split(","):
            values = point.split()
            if len(values) >= 2:
                t = float(values[2]) if len(values) > 2 else 0.0
                points.append((float(values[0]), float(values[1]), t))
        if points:
            strokes.append(points)
    return strokes


def glyph_index(root: Path) -> dict[str, list[Path]]:
    index: dict[str, list[Path]] = defaultdict(list)
    for path in sorted((root / "symbols").glob("*.inkml")):
        head = path.read_text(encoding="utf-8")[:400]
        match = re.search(r'<annotation type="label">([^<]*)</annotation>', head)
        if match:
            index[match.group(1)].append(path)
    return index


def bounds(strokes):
    xs = [p[0] for s in strokes for p in s]
    ys = [p[1] for s in strokes for p in s]
    return min(xs), min(ys), max(xs), max(ys)


def place(strokes, label, x, baseline, scale_factor=1.0, raise_by=0.0):
    """Scales and moves a glyph so it sits on the baseline at x; returns strokes and width."""
    x0, y0, x1, y1 = bounds(strokes)
    w, h = max(x1 - x0, 1e-3), max(y1 - y0, 1e-3)
    if label in OPERATORS:
        scale = 22.0 * scale_factor / w
        center = baseline - 13.0 * scale_factor - raise_by
        top = center - h * scale / 2
    elif label == "\\prime":
        scale = 12.0 * scale_factor / h
        top = baseline - HEIGHT * scale_factor - 2 - raise_by
    elif label in "()":
        scale = HEIGHT * 1.35 * scale_factor / h
        top = baseline - HEIGHT * 1.1 * scale_factor - raise_by
    else:
        target = HEIGHT * (0.62 if label in SMALL else 1.0) * scale_factor
        scale = target / h
        top = baseline - target - raise_by
    placed = [[(x + (px - x0) * scale, top + (py - y0) * scale, t) for px, py, t in s] for s in strokes]
    return placed, w * scale


def build_line(tokens, index, rng, baseline):
    x, strokes, clock = 60.0, [], 0.0
    i = 0
    while i < len(tokens):
        label, superscript = tokens[i], False
        if label == "^":
            label, superscript = tokens[i + 1], True
            i += 1
        glyph = read_strokes(rng.choice(index[label]))
        if superscript:
            placed, width = place(glyph, label, x - 2, baseline, scale_factor=0.6, raise_by=HEIGHT * 0.55)
        else:
            placed, width = place(glyph, label, x, baseline)
        for stroke in placed:
            # Times in seconds from the line's start, about as fast as handwriting.
            start = stroke[0][2]
            strokes.append([[round(px, 2), round(py, 2), round(clock + (t - start) / 1000.0, 3)]
                            for px, py, t in stroke])
            clock = strokes[-1][-1][2] + 0.15
        x += width + GAP
        i += 1
    return strokes


def load_reader():
    """The trained model as strokes -> LaTeX."""
    ml = Path(__file__).resolve().parent.parent / "ml"
    sys.path.insert(0, str(ml))
    import numpy as np
    import torch
    from inkml import ink_to_features
    from model import greedy_decode
    from train import load_checkpoint

    model, tokenizer, _ = load_checkpoint(str(ml / "checkpoints" / "best.pt"), "cpu")
    model.eval()

    def read(strokes):
        arrays = [np.asarray([p[:2] for p in s], dtype=np.float32) for s in strokes]
        features = ink_to_features(arrays)
        with torch.no_grad():
            log_probs, lens = model(torch.from_numpy(features)[None], torch.tensor([len(features)]))
        return tokenizer.decode(greedy_decode(log_probs, lens)[0]).replace(" ", "")
    return read


def main():
    root = Path(sys.argv[1] if len(sys.argv) > 1 else "~/repos/datasets").expanduser()
    index = glyph_index(root)
    read = load_reader()
    lines = {}
    for name, tokens in LINES.items():
        if name not in EXPECTED:
            lines[name] = build_line(tokens, index, random.Random(0), baseline=0.0)
            print(f"  {name}: seed 0 (text, not verified)")
            continue
        for seed in range(300):
            strokes = build_line(tokens, index, random.Random(seed), baseline=0.0)
            reading = read(strokes)
            if reading in EXPECTED[name]:
                lines[name] = strokes
                print(f"  {name}: seed {seed} reads {reading!r}")
                break
        else:
            sys.exit(f"No glyph choice for {name!r} reads as expected")
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps({"source": "MathWriting symbols (CC BY-NC-SA 4.0)", "lines": lines},
                              separators=(",", ":")))
    print(f"Wrote {len(lines)} lines to {OUT}")


if __name__ == "__main__":
    main()
