"""Cleans up recognized LaTeX so it renders in KaTeX and can be edited and checked:
the model writes multi-line math as separate display blocks and copies the source's
typesetting tweaks (kerns, thin spaces) that mean nothing on a card."""

import re

# \kern-1.075pt, \mkern2mu, \hspace{1em} and the like.
_KERN = re.compile(r"\\m?kern\s*-?\s*\d*\.?\d+\s*(?:pt|em|ex|mu|px)|\\hspace\*?\{[^{}]*\}")
# Thin, medium, thick and negative spaces (but not "\ ", a space in text).
_THIN = re.compile(r"\\[,;:!]")
# ‖x‖ typeset as two bars pulled together.
_NORM_LEFT = re.compile(r"\\left\s*\|\s*\\left\s*\|")
_NORM_RIGHT = re.compile(r"\\right\s*\|\s*\\right\s*\|")
# {\rm words\ here} → \text{words here}
_RM_TEXT = re.compile(r"\{\\rm\s+((?:[A-Za-z.,;:'()-]|\\ )+)\}")
_LEADING_QUAD = re.compile(r"^(?:\s*\\q?quad(?![A-Za-z]))+")
_BLOCKS = re.compile(r"\\\]\s*\\\[")
_SPACES = re.compile(r"[ \t]{2,}")
# Doubled line breaks (blank lines in a block).
_BREAKS = re.compile(r"(?:\\\\\s*){2,}")
# {\bf X} → \mathbf{X}
_BOLD_GROUP = re.compile(r"\{\\bf\s+([^{}]*)\}")
_FONT_SWITCH = re.compile(r"\\(?:bf|rm|it|sf|tt)(?![A-Za-z])\s*")
_LABEL = re.compile(r"^\(?[A-Za-z0-9]{1,3}[.)]$")


def _group(latex: str, start: int) -> int | None:
    """The index just past the brace group opening at `start`, or None if unbalanced."""
    depth = 0
    i = start
    while i < len(latex):
        c = latex[i]
        if c == "\\":
            i += 2
            continue
        if c == "{":
            depth += 1
        elif c == "}":
            depth -= 1
            if depth == 0:
                return i + 1
        i += 1
    return None


def _replace_command(latex: str, names: tuple[str, ...], replace) -> str:
    """Replaces each \\name{body} with replace(body), innermost text included."""
    pattern = re.compile(r"\\(?:" + "|".join(names) + r")\s*\{")
    out = []
    i = 0
    while (match := pattern.search(latex, i)) is not None:
        open_brace = match.end() - 1
        end = _group(latex, open_brace)
        if end is None:
            break
        out.append(latex[i:match.start()])
        out.append(replace(latex[open_brace + 1:end - 1]))
        i = end
    out.append(latex[i:])
    return "".join(out)


def _text_box(body: str) -> str:
    """\\mbox{…} as math KaTeX takes: a label such as (a) stays text; anything with math
    in it, or only punctuation, is math (the model boxes brackets and bars in text)."""
    body = _FONT_SWITCH.sub("", body).strip()
    if _LABEL.match(body):
        return r"\text{" + body + r"}\ "
    if "$" in body or not re.search(r"[A-Za-z]{2,}", body):
        return body.replace("$", "")
    return r"\text{" + body + "}"


def _unbox(latex: str) -> str:
    """A frame around the circled part comes back as \\boxed{…}; the frame isn't math."""
    if latex.startswith(r"\boxed") and (start := latex.find("{")) != -1 and _group(latex, start) == len(latex):
        return latex[start + 1:-1].strip()
    return latex


def tidy(latex: str) -> str:
    latex = _unbox(latex.strip())
    latex = _replace_command(latex, ("mbox", "hbox"), _text_box)
    latex = _replace_command(latex, ("boldsymbol",), lambda body: body if body.startswith("\\mathbf") else r"\boldsymbol{" + body + "}")
    latex = _BOLD_GROUP.sub(lambda m: r"\mathbf{" + m.group(1).strip() + "}", latex)
    latex = _BREAKS.sub(r"\\\\ ", latex)
    latex = _KERN.sub("", latex)
    latex = _THIN.sub("", latex)
    latex = _NORM_LEFT.sub(r"\\left\\|", latex)
    latex = _NORM_RIGHT.sub(r"\\right\\|", latex)
    latex = _RM_TEXT.sub(lambda m: r"\text{" + m.group(1).replace("\\ ", " ") + "}", latex)
    lines = [_LEADING_QUAD.sub("", line).strip() for line in _BLOCKS.split(latex)]
    lines = [line for line in lines if line]
    if len(lines) > 1:
        latex = _aligned(lines)
    else:
        latex = lines[0] if lines else ""
    # One line: card text is line based, and LaTeX doesn't need the breaks.
    return _SPACES.sub(" ", latex.replace("\n", " ")).strip()


def _aligned(lines: list[str]) -> str:
    """Lines as one aligned block: the first at its first top-level relation, the rest
    at their start (continuations such as "= …" or "- …")."""
    first = _mark_relation(lines[0])
    rest = ["&" + line for line in lines[1:]]
    if "&" not in first:
        first = "&" + first
    return "\\begin{aligned}" + " \\\\ ".join([first, *rest]) + "\\end{aligned}"


def _mark_relation(line: str) -> str:
    depth = 0
    for i, c in enumerate(line):
        if c in "{([":
            depth += 1
        elif c in "})]":
            depth = max(0, depth - 1)
        elif c == "=" and depth == 0:
            return line[:i] + "&" + line[i:]
    return line
