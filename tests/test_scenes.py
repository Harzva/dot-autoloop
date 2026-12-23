"""Regressions for public links, portable recipes and the CLI/browser contract."""
import json
from pathlib import Path
import re
import unittest

from plugins.spider import spider

ROOT = Path(__file__).resolve().parents[1]


class SceneTests(unittest.TestCase):
    def test_catalog_links_and_fields(self):
        source = (ROOT / "scenes/catalog.js").read_text(encoding="utf8")
        readme = (ROOT / "README.md").read_text(encoding="utf8")
        ids = re.findall(r'\bid:"([a-z0-9-]+)"', source)
        self.assertGreaterEqual(len(ids), 12)
        self.assertEqual(len(set(ids)), len(ids))
        self.assertTrue(set(ids) <= set(re.findall(r'scenes\.html#([a-z0-9-]+)', readme)))
        for key in ("group", "title", "outcome", "hint", "task", "check", "resume"):
            self.assertEqual(len(re.findall(r'\b' + key + r':"[^"]+"', source)), len(ids), key)

    def test_cli_and_page_show_same_demo(self):
        source = (ROOT / "scenes/map.js").read_text(encoding="utf8")
        data = json.loads(re.search(r"const demoFolders = (.+);", source).group(1))
        self.assertEqual(data, list(spider.DEMO))
        self.assertEqual(len(data), 9)

    def test_contributor_example(self):
        data = json.loads((ROOT / "scenes/example.json").read_text(encoding="utf8"))
        self.assertEqual(data["kind"], "dot-scene")
        self.assertEqual(data["version"], 1)
        limits = {"name": 36, "task": 600, "check": 500, "resume": 400}
        self.assertEqual(set(data), set(limits) | {"version","kind"})
        for key, limit in limits.items():
            self.assertTrue(0 < len(data[key]) <= limit, key)

    def test_scene_page_dependencies(self):
        source = (ROOT / "scenes.html").read_text(encoding="utf8")
        for script in re.findall(r'<script defer src="([^"]+)"', source):
            self.assertTrue((ROOT / script).is_file())
        self.assertIn("connect-src 'none'", source)
        self.assertIn('href="scenes.html"', (ROOT / "index.html").read_text(encoding="utf8"))
        self.assertIn('href="scenes.html"', (ROOT / "story.html").read_text(encoding="utf8"))
