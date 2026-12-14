import ctypes
import ctypes.util
import importlib.util
import json
import os
from pathlib import Path
import tempfile
import unittest

spec = importlib.util.spec_from_file_location("mirror", Path(__file__).with_name("zen-desktop-mirror.py"))
mirror = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mirror)


class DesktopMirrorTests(unittest.TestCase):
    def fixture(self):
        return {
            "lastCollected": 1700000000000,
            "spaces": [{"uuid": "s", "name": "Work", "theme": {"secret": "ignore"}}],
            "tabs": [
                {"index": 1, "zenWorkspace": "s",
                 "entries": [{"url": "https://example.org/active?q=1", "title": "active"},
                             {"url": "https://example.org/history-secret"}],
                 "formdata": {"password": "ignore"}},
                {"zenEssential": True, "entries": [{"url": "https://example.org/pinned"}]},
                {"incognito": True, "entries": [{"url": "https://example.org/private"}]},
                {"entries": [{"url": "https://user:secret@example.org/"}]},
                {"entries": [{"url": "javascript:alert(1)"}]},
                {"zenWorkspace": "gone", "entries": [{"url": "https://example.net/other"}]},
            ],
            "cookies": ["ignore"],
            "_closedTabs": [{"url": "https://example.org/closed-secret"}],
        }

    def test_only_current_public_web_fields_and_real_spaces(self):
        result = mirror.make_snapshot(self.fixture())
        self.assertEqual(result["capturedAtMs"], 1700000000000)
        self.assertEqual([s["name"] for s in result["groups"]], ["Zen Essentials", "Work", "Other Tabs"])
        self.assertEqual(result["groups"][1]["tabs"], [{"url": "https://example.org/active?q=1", "title": "active"}])
        output = json.dumps(result)
        for value in ["history-secret", "formdata", "private", "cookies", "closed-secret", "user:secret", "javascript:"]:
            self.assertNotIn(value, output)

    def test_rejects_unrecognised_private_and_invalid_timestamp(self):
        for change in [{"isPrivate": True}, {"lastCollected": 0}, {"spaces": {}}]:
            with self.assertRaises(ValueError):
                mirror.make_snapshot(dict(self.fixture(), **change))

    def test_real_mozlz4_roundtrip_atomic_overwrite_and_invalid_input(self):
        lib = ctypes.CDLL(ctypes.util.find_library("lz4"))
        compress = lib.LZ4_compress_default
        compress.argtypes = [ctypes.c_char_p, ctypes.c_void_p, ctypes.c_int, ctypes.c_int]
        compress.restype = ctypes.c_int
        data = json.dumps(self.fixture()).encode()
        buf = ctypes.create_string_buffer(len(data) * 2)
        length = compress(data, buf, len(data), len(buf))
        self.assertGreater(length, 0)
        with tempfile.TemporaryDirectory() as directory:
            folder = Path(directory)
            source = folder / mirror.INPUT_NAME
            source.write_bytes(b"mozLz40\0" + len(data).to_bytes(4, "little") + buf.raw[:length])
            expected = source.read_bytes()
            output = folder / mirror.OUTPUT_NAME
            output.write_text("old")
            mirror.export(source, folder)
            self.assertEqual(json.loads(output.read_text()), mirror.make_snapshot(self.fixture()))
            self.assertEqual(source.read_bytes(), expected)
            self.assertEqual(os.stat(output).st_mode & 0o777, 0o600)
            self.assertEqual(set(folder.iterdir()), {source, output})
            before = output.read_bytes()
            source.write_bytes(b"bad")
            with self.assertRaises(ValueError):
                mirror.export(source, folder)
            self.assertEqual(output.read_bytes(), before)


if __name__ == "__main__":
    unittest.main()
