"""Sends every crop in a corpus (see crops.swift) to a math server and saves the
results beside the crops: results.json, one entry per crop.
usage: python3 run.py <corpus dir> <server url> [api key]"""
import json
import pathlib
import sys
import urllib.request
import uuid

corpus, url = pathlib.Path(sys.argv[1]), sys.argv[2].rstrip("/")
key = sys.argv[3] if len(sys.argv) > 3 else ""
results = []
for item in json.loads((corpus / "manifest.json").read_text()):
    boundary = uuid.uuid4().hex
    body = (f"--{boundary}\r\nContent-Disposition: form-data; name=\"image\"; filename=\"m.png\"\r\n"
            f"Content-Type: image/png\r\n\r\n").encode() + (corpus / f"{item['name']}.png").read_bytes() \
        + f"\r\n--{boundary}--\r\n".encode()
    request = urllib.request.Request(f"{url}/v1/latex", data=body, method="POST", headers={
        "Content-Type": f"multipart/form-data; boundary={boundary}", "X-API-Key": key})
    try:
        with urllib.request.urlopen(request, timeout=90) as response:
            reply = json.load(response)
        results.append({**item, "latex": reply["latex"], "ms": reply["ms"]})
    except Exception as error:  # noqa: BLE001 - a failed request is a result too
        results.append({**item, "latex": None, "error": str(error)})
    print(item["name"], results[-1].get("ms"), (results[-1]["latex"] or results[-1].get("error"))[:80], flush=True)
(corpus / "results.json").write_text(json.dumps(results, indent=1))
