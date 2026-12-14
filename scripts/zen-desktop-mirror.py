#!/usr/bin/env python3
"""Export only the current HTTP(S) tabs and Space names from Zen's saved sidebar."""
import argparse
import ctypes
import ctypes.util
import json
import os
from pathlib import Path
import sys
import tempfile
import time
from urllib.parse import urlsplit

INPUT_NAME = "zen-sessions.jsonlz4"
OUTPUT_NAME = "poyolu-zen-tabs.json"
MAX_INPUT = 32 * 1024 * 1024
MAX_OUTPUT = 2 * 1024 * 1024
MAX_TIMESTAMP = 253_402_300_799_000


def read_session(path):
    with path.open("rb") as source:
        data = source.read(MAX_INPUT + 1)
    if len(data) > MAX_INPUT or len(data) <= 12 or data[:8] != b"mozLz40\0":
        raise ValueError("Unsupported Zen session file.")
    size = int.from_bytes(data[8:12], "little")
    if not 0 < size <= MAX_INPUT:
        raise ValueError("Zen session exceeds the supported size.")
    library = ctypes.util.find_library("lz4")
    if not library:
        raise ValueError("liblz4 was not found. On Arch install the lz4 package.")
    decode = ctypes.CDLL(library).LZ4_decompress_safe
    decode.argtypes = [ctypes.c_char_p, ctypes.c_void_p, ctypes.c_int, ctypes.c_int]
    decode.restype = ctypes.c_int
    out = ctypes.create_string_buffer(size)
    if decode(data[12:], out, len(data) - 12, size) != size:
        raise ValueError("Could not decompress Zen's session file.")
    return json.loads(out.raw)


def normal_web_url(value):
    if not isinstance(value, str) or len(value.encode("utf-8")) > 8192:
        return False
    if any(ord(c) <= 32 or ord(c) == 127 for c in value):
        return False
    try:
        url = urlsplit(value)
        _ = url.port
        return (url.scheme in ("http", "https") and bool(url.hostname)
                and url.username is None and url.password is None)
    except ValueError:
        return False


def make_snapshot(state):
    if (not isinstance(state, dict) or not isinstance(state.get("spaces"), list)
            or not isinstance(state.get("tabs"), list)
            or any(state.get(flag) for flag in ("isPrivate", "private", "incognito"))):
        raise ValueError("Not a supported normal Zen sidebar snapshot.")
    captured = state.get("lastCollected")
    if type(captured) is not int or not 0 < captured <= MAX_TIMESTAMP:
        raise ValueError("Zen's snapshot has no valid timestamp.")
    spaces = {}
    for space in state["spaces"]:
        if not isinstance(space, dict):
            continue
        ident, name = space.get("uuid"), space.get("name")
        if isinstance(ident, str) and ident and isinstance(name, str) and name.strip():
            spaces.setdefault(ident, {"name": name.strip()[:160], "tabs": []})
    if len(spaces) > 128:
        raise ValueError("Too many Spaces for this snapshot.")
    essentials = {"name": "Zen Essentials", "tabs": []}
    other = {"name": "Other Tabs", "tabs": []}
    total = 0
    for tab in state["tabs"]:
        if not isinstance(tab, dict) or any(tab.get(flag) for flag in
                                             ("isPrivate", "private", "incognito", "zenIsEmpty")):
            continue
        entries = tab.get("entries")
        index = tab.get("index")
        if not isinstance(entries, list) or not entries:
            continue
        if index is None and len(entries) == 1:
            index = 1
        if type(index) is not int or not 1 <= index <= len(entries):
            continue
        entry = entries[index - 1]
        if not isinstance(entry, dict) or not normal_web_url(entry.get("url")):
            continue
        title = entry.get("title")
        if not isinstance(title, str):
            title = ""
        workspace = tab.get("zenWorkspace")
        group = essentials if tab.get("zenEssential") is True else (
            spaces.get(workspace, other) if isinstance(workspace, str) else other)
        group["tabs"].append({"title": title[:500], "url": entry["url"]})
        total += 1
        if total > 1500:
            raise ValueError("Too many tabs for this snapshot.")
    return {"version": 1, "capturedAtMs": captured, "groups": [essentials, *spaces.values(), other]}


def export(source, folder):
    snapshot = make_snapshot(read_session(source))
    payload = json.dumps(snapshot, ensure_ascii=True, separators=(",", ":")).encode("ascii")
    if len(payload) > MAX_OUTPUT:
        raise ValueError("The exported snapshot is too large.")
    destination = folder / OUTPUT_NAME
    temp_path = None
    try:
        with tempfile.NamedTemporaryFile(dir=folder, prefix=".poyolu-", delete=False) as temporary:
            temp_path = Path(temporary.name)
            temporary.write(payload)
            temporary.flush()
            os.fsync(temporary.fileno())
        os.replace(temp_path, destination)
    finally:
        if temp_path is not None:
            temp_path.unlink(missing_ok=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--profile", type=Path, required=True, help="Zen profile root (about:profiles)")
    parser.add_argument("--folder", type=Path, required=True, help="Your chosen existing snapshot folder")
    parser.add_argument("--watch", action="store_true", help="Update when Zen writes a new sidebar snapshot")
    args = parser.parse_args()
    source = args.profile / INPUT_NAME
    folder = args.folder.resolve()
    if not folder.is_dir() or folder == args.profile.resolve() or args.profile.resolve() in folder.parents:
        parser.error("--folder must be an existing folder outside your Zen profile.")
    previous = None
    try:
        while True:
            try:
                stat = source.stat()
                marker = (stat.st_ino, stat.st_size, stat.st_mtime_ns)
                if marker != previous:
                    export(source, folder)
                    previous = marker
                    print("Updated " + OUTPUT_NAME, flush=True)
            except (OSError, ValueError, UnicodeError, RecursionError):
                print("No snapshot written. Check the Zen profile, output folder and liblz4.",
                      file=sys.stderr, flush=True)
                if not args.watch:
                    return 1
            if not args.watch:
                return 0
            time.sleep(10)
    except KeyboardInterrupt:
        return 0


if __name__ == "__main__":
    sys.exit(main())
