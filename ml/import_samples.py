"""Bring handwriting samples exported from the app into a dataset split.

The app's Settings > Improve Handwriting Reading > Export Samples makes a zip of InkML
files in the MathWriting layout (see HandwritingSample.inkML in MathDBCore), plus a
manifest.json. This copies them into $MW/<split>/ so `prepare(<split>)` in data.py and
the rest of training read them like any other split.

    python import_samples.py ~/Downloads/handwriting-samples-20261224-120000.zip
    python import_samples.py export.zip --split own --kinds math,mixed --dry-run

By default only math samples are copied: the math model is trained on LaTeX labels,
and text or mixed lines (with $...$) aren't in its vocabulary. Files are named by sample
id, so importing the same export twice changes nothing.

Standard library only.
"""
from __future__ import annotations

import argparse
import json
import sys
import xml.etree.ElementTree as ET
import zipfile
from pathlib import Path

NS = "{http://www.w3.org/2003/InkML}"


def annotations(xml: bytes) -> dict:
    root = ET.fromstring(xml)
    return {a.get("type"): (a.text or "") for a in root.findall(NS + "annotation")}


def check(xml: bytes) -> str | None:
    """Why a sample can't be used, or None if it can."""
    root = ET.fromstring(xml)
    traces = root.findall(NS + "trace")
    if not traces:
        return "no strokes"
    for trace in traces:
        for point in (trace.text or "").strip().split(","):
            parts = point.split()
            if len(parts) < 2:
                return "a point without x and y"
            float(parts[0]), float(parts[1])
    if not annotations(xml).get("normalizedLabel", "").strip():
        return "no label"
    return None


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("zip", type=Path, help="the exported zip")
    parser.add_argument("--split", default="own", help="folder under $MW to copy into (default: own)")
    parser.add_argument("--kinds", default="math", help="comma-separated: math, text, mixed (default: math)")
    parser.add_argument("--dest", type=Path, help="copy here instead of $MW/<split>")
    parser.add_argument("--dry-run", action="store_true", help="report only; copy nothing")
    args = parser.parse_args(argv)

    kinds = {k.strip() for k in args.kinds.split(",") if k.strip()}
    if args.dest:
        dest = args.dest.expanduser()
    else:
        from paths import dataset_dir  # needs MW set
        dest = dataset_dir() / args.split

    copied = skipped = existing = 0
    reasons: dict[str, int] = {}
    with zipfile.ZipFile(args.zip) as archive:
        names = [n for n in archive.namelist() if n.endswith(".inkml")]
        manifest = next((n for n in archive.namelist() if n.endswith("manifest.json")), None)
        if manifest:
            info = json.loads(archive.read(manifest))
            if info.get("count") != len(names):
                print(f"warning: manifest lists {info.get('count')} samples, zip has {len(names)}", file=sys.stderr)
        if not args.dry_run:
            dest.mkdir(parents=True, exist_ok=True)
        for name in sorted(names):
            xml = archive.read(name)
            try:
                problem = check(xml)
                kind = annotations(xml).get("kind", "math")
            except (ET.ParseError, ValueError) as error:
                problem, kind = f"unreadable ({error})", None
            if problem is None and kind not in kinds:
                problem = f"kind {kind}"
            if problem:
                skipped += 1
                reasons[problem] = reasons.get(problem, 0) + 1
                continue
            target = dest / Path(name).name
            if target.exists():
                existing += 1
                continue
            if not args.dry_run:
                target.write_bytes(xml)
            copied += 1

    verb = "would copy" if args.dry_run else "copied"
    print(f"{verb} {copied} to {dest}; {existing} already there; {skipped} skipped")
    for reason, count in sorted(reasons.items()):
        print(f"  skipped {count}: {reason}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
