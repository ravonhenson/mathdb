"""Typesets known formulas, sends them to a running server, and checks what comes back.

    uv run uvicorn app.main:app --factory &      # then:
    uv run python tools/smoke.py [--url http://127.0.0.1:8000] [--key KEY] [--dpi 200]

A formula passes when the LaTeX matches after normalizing (spaces, braces around single
tokens, \\left/\\right), which is what renders the same.
"""

import argparse
import io
import re
import statistics
import sys

import httpx
import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402

# (mathtext source, the LaTeX we expect back)
FORMULAS = [
    (r"f(x)=x^2+3x", r"f(x)=x^{2}+3x"),
    (r"\frac{a}{b}+\frac{c}{d}", r"\frac{a}{b}+\frac{c}{d}"),
    (r"\int_0^1 x^2\,dx=\frac{1}{3}", r"\int_{0}^{1}x^{2}\,dx=\frac{1}{3}"),
    (r"\sum_{n=1}^{\infty}\frac{1}{n^2}=\frac{\pi^2}{6}", r"\sum_{n=1}^{\infty}\frac{1}{n^{2}}=\frac{\pi^{2}}{6}"),
    (r"\sqrt{x^2+y^2}", r"\sqrt{x^{2}+y^{2}}"),
    (r"e^{i\pi}+1=0", r"e^{i\pi}+1=0"),
    (r"\lim_{x\to 0}\frac{\sin x}{x}=1", r"\lim_{x\to0}\frac{\sin x}{x}=1"),
    (r"\mathbf{v}\cdot\mathbf{w}=|\mathbf{v}||\mathbf{w}|\cos\theta",
     r"\mathbf{v}\cdot\mathbf{w}=|\mathbf{v}||\mathbf{w}|\cos\theta"),
    (r"x=\frac{-b\pm\sqrt{b^2-4ac}}{2a}", r"x=\frac{-b\pm\sqrt{b^{2}-4ac}}{2a}"),
    (r"\nabla\times\mathbf{E}=-\frac{\partial\mathbf{B}}{\partial t}",
     r"\nabla\times\mathbf{E}=-\frac{\partial\mathbf{B}}{\partial t}"),
]


def render(source: str, dpi: int) -> bytes:
    figure = plt.figure()
    figure.text(0, 0, f"${source}$", fontsize=16)
    buffer = io.BytesIO()
    figure.savefig(buffer, format="png", dpi=dpi, bbox_inches="tight", pad_inches=0.08, facecolor="white")
    plt.close(figure)
    return buffer.getvalue()


def normalize(latex: str) -> str:
    latex = re.sub(r"\\(left|right|displaystyle)\b", "", latex)
    latex = re.sub(r"\\[td]frac\b", r"\\frac", latex)
    latex = re.sub(r"\\[,;!: ]|\s+", "", latex)
    latex = re.sub(r"\{([^{}\\])\}", r"\1", latex)   # x^{2} == x^2
    return latex


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--url", default="http://127.0.0.1:8000")
    parser.add_argument("--key")
    parser.add_argument("--dpi", type=int, default=200)
    args = parser.parse_args()
    headers = {"X-API-Key": args.key} if args.key else {}

    passed, times = 0, []
    with httpx.Client(base_url=args.url, headers=headers, timeout=120) as client:
        client.post("/v1/latex", files={"image": ("w.png", render("x", args.dpi), "image/png")})  # warm-up
        for source, expected in FORMULAS:
            response = client.post("/v1/latex", files={"image": ("f.png", render(source, args.dpi), "image/png")})
            response.raise_for_status()
            body = response.json()
            ok = normalize(body["latex"]) == normalize(expected)
            passed += ok
            times.append(body["ms"])
            print(f"{'✔' if ok else '✘'} {body['ms']:>5} ms  {body['latex']}" + ("" if ok else f"\n           want {expected}"))
    print(f"\n{passed}/{len(FORMULAS)} exact; model time median {statistics.median(times)} ms, max {max(times)} ms")
    return 0 if passed == len(FORMULAS) else 1


if __name__ == "__main__":
    sys.exit(main())
