#!/usr/bin/env python3
"""Checks "screenshots" of plugins.json: up to 2 per plugin, each a .png, .jpg or .webp of at most
300 KB in the plugin's directory, with an optional one-line caption. sha256 is written on main by
index-hashes.py, so it is not asked for here."""
import json
import pathlib
import re
import sys

NAME = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]*$")
MAX_BYTES = 300 * 1024
# raster images only, by their first bytes too: an SVG can carry a script
MAGIC = {".png": lambda b: b.startswith(b"\x89PNG\r\n\x1a\n"),
         ".jpg": lambda b: b.startswith(b"\xff\xd8\xff"),
         ".jpeg": lambda b: b.startswith(b"\xff\xd8\xff"),
         ".webp": lambda b: b[:4] == b"RIFF" and b[8:12] == b"WEBP"}


def caption_ok(c):
    texts = list(c.values()) if isinstance(c, dict) and set(c) <= {"pl", "en"} else [c]
    return all(isinstance(t, str) and len(t) <= 80 and t.isprintable() for t in texts)


def check(shots, plugin_dir):
    if not isinstance(shots, list) or len(shots) > 2:
        return ["a list of up to 2"]
    errors = []
    for i, s in enumerate(shots):
        f = s.get("file") if isinstance(s, dict) else None
        parts = f.split("/") if isinstance(f, str) else []
        ext = pathlib.PurePosixPath(f).suffix.lower() if parts else ""
        if not 1 <= len(parts) <= 2 or not all(NAME.match(p) and ".." not in p for p in parts) or ext not in MAGIC:
            errors.append(f'[{i}].file: a .png, .jpg or .webp in the plugin, as "screenshots/main.png"')
            continue
        for k in set(s) - {"file", "caption", "sha256"}:
            errors.append(f"[{i}].{k}: unknown")
        if not caption_ok(s.get("caption", "")):
            errors.append(f'[{i}].caption: one line up to 80 characters, or {{"pl", "en"}}')
        img = plugin_dir / f
        if not img.is_file() or img.is_symlink():
            errors.append(f"[{i}].file: {f} is not in the plugin")
            continue
        data = img.read_bytes()
        if len(data) > MAX_BYTES:
            errors.append(f"[{i}].file: {f} is {len(data) // 1024} KB, at most {MAX_BYTES // 1024} KB")
        if not MAGIC[ext](data):
            errors.append(f"[{i}].file: {f} is not a {ext[1:]} image")
    return errors


def main(path="plugins.json"):
    root = pathlib.Path(path).parent
    failed = False
    for p in json.loads(pathlib.Path(path).read_text(encoding="utf-8"))["plugins"]:
        for e in check(p.get("screenshots", []), root / p.get("path", "")):
            print(f"ERROR: {p['id']}: screenshots{e if e.startswith('[') else ': ' + e}")
            failed = True
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main(*sys.argv[1:]))
