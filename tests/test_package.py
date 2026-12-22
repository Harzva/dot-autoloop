"""Verify the distribution without a network or an active Dot account."""
from contextlib import redirect_stdout
import io
import json
from pathlib import Path
import re
import unittest

import dotloop


ROOT = Path(__file__).resolve().parents[1]


class PackageTests(unittest.TestCase):
    def test_read_only_demo(self):
        output = io.StringIO()
        with redirect_stdout(output):
            dotloop.demo()
        self.assertIn("✓ 3/3", output.getvalue())

    def test_relative_links(self):
        for source in ROOT.rglob("*.md"):
            text = source.read_text(encoding="utf8")
            for target in re.findall(r"\]\(([^)]+)\)", text):
                if target.startswith(("https://", "#")):
                    continue
                dest = (source.parent / target.split("#")[0]).resolve()
                self.assertTrue(dest.is_relative_to(ROOT) and dest.is_file(), target)

    def test_embedded_example_matches_current_planner(self):
        html = (ROOT / "index.html").read_text(encoding="utf8")
        sample = json.loads(re.search(r"const example = (.+);", html).group(1))
        plan = json.loads((ROOT / "examples/interrupted.json").read_text(encoding="utf8"))
        self.assertEqual(sample, dotloop.snapshot(plan))
        self.assertEqual(set(re.findall(r'data-mode="(\w+)"', html)),
                         {"probe", "run", "resume", "schedule", "pause"})
        self.assertIn("connect-src 'none'", html)


if __name__ == "__main__":
    unittest.main()
