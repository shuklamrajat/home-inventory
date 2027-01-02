#!/usr/bin/env python3
"""tool/asc_signing.py on a Mac that lacks PyJWT and requests, with nothing
to install: openssl signs the token and curl talks to Apple.

  asc_plain.py setup BUNDLE_ID OUT_DIR | cleanup OUT_DIR
"""
import base64
import json
import os
import runpy
import subprocess
import sys
import types


def b64(raw):
    return base64.urlsafe_b64encode(raw).rstrip(b"=").decode()


def encode(payload, key, algorithm, headers):
    """ES256. openssl writes the signature as two DER numbers, which lose
    leading zeros or gain one; the token wants both as exactly 32 bytes."""
    assert algorithm == "ES256"
    head = {"alg": "ES256", **headers}
    body = ".".join(b64(json.dumps(part, separators=(",", ":")).encode()) for part in (head, payload))
    der = subprocess.run(
        ["openssl", "dgst", "-sha256", "-sign", os.environ["KEY_PATH"]], input=body.encode(), check=True, capture_output=True
    ).stdout
    numbers, at = b"", 2
    for _ in range(2):
        size = der[at + 1]
        numbers += der[at + 2 : at + 2 + size].lstrip(b"\0").rjust(32, b"\0")
        at += 2 + size
    return f"{body}.{b64(numbers)}"


class Answer:
    def __init__(self, status, content):
        self.status_code, self.content, self.text = status, content, content.decode("utf-8", "replace")

    def json(self):
        return json.loads(self.content)


def request(method, url, headers, data=None, timeout=60):
    """The token goes to curl on stdin, never on a command line others can list."""
    quote = lambda s: '"' + s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n") + '"'
    lines = [f"url = {quote(url)}", f"request = {method}"]
    lines += [f"header = {quote(f'{k}: {v}')}" for k, v in headers.items()]
    if data is not None:
        lines.append(f"data-binary = {quote(data)}")
    done = subprocess.run(
        ["curl", "--silent", "--show-error", "--globoff", "--max-time", str(timeout), "--write-out", "\n%{http_code}", "--config", "-"],
        input="\n".join(lines).encode(),
        capture_output=True,
    )
    if done.returncode:
        raise SystemExit(f"Couldn't reach Apple: {done.stderr.decode().strip()}")
    content, _, status = done.stdout.rpartition(b"\n")
    return Answer(int(status), content)


if __name__ == "__main__":
    sys.modules["jwt"] = types.SimpleNamespace(encode=encode)
    sys.modules["requests"] = types.SimpleNamespace(request=request)
    runpy.run_path(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "asc_signing.py"), run_name="__main__")
