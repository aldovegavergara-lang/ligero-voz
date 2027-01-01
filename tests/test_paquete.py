"""Tests for the local installer. No models or external processes required."""

import json
import runpy
import tempfile
import unittest
from pathlib import Path

root = Path(__file__).resolve().parents[1]
module = runpy.run_path(str(root / "tools/instalar.py"))


class PackageTests(unittest.TestCase):
    def test_layout(self):
        for family in ("qwen", "voice"):
            layout = json.loads(
                (root / "tools" / (family + "-layout.json")).read_bytes()
            )
            offsets = sorted(
                v["data_offsets"] for k, v in layout.items() if k != "__metadata__"
            )
            end = 0
            for left, right in offsets:
                self.assertEqual(left, end)
                self.assertGreater(right, left)
                end = right

    def test_tensor_selection(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp)
            layout = {"spoken": {"shape": [2], "dtype": "U8", "data_offsets": [0, 2]}}
            header = json.dumps(layout).encode()
            (path / "test-layout.json").write_bytes(header)
            layout["spoken"]["data_offsets"] = [1, 3]
            layout["unused"] = {"shape": [1], "dtype": "U8", "data_offsets": [0, 1]}
            raw = json.dumps(layout).encode()
            (path / "source").write_bytes(len(raw).to_bytes(8, "little") + raw + b"abc")
            prune = module["prune"]
            previous = prune.__globals__["TOOLS"]
            try:
                prune.__globals__["TOOLS"] = path
                prune(path / "source", path / "result", "test")
            finally:
                prune.__globals__["TOOLS"] = previous
            self.assertEqual(
                (path / "result").read_bytes(),
                len(header).to_bytes(8, "little") + header + b"bc",
            )

    def test_script(self):
        self.assertEqual(len(json.loads((root / "app/guion.json").read_text())), 24)


if __name__ == "__main__":
    unittest.main()
