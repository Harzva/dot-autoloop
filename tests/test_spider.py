"""All filesystem checks use a disposable, synthetic project."""
import contextlib
import io
import json
import os
from pathlib import Path
import stat
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch

from plugins.spider import spider


class SpiderTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name).resolve()
        self.root = self.home / "LOCAL_ROOT_ONLY"
        self.root.mkdir()
        home = patch.dict(os.environ, HOME=str(self.home), USERPROFILE=str(self.home))
        home.start()
        self.addCleanup(home.stop)

    def cli(self, *args, expected=0):
        out, err = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            try:
                code = spider.main(list(map(str, args)))
            except SystemExit as exc:
                code = exc.code
        self.assertEqual(code, expected, err.getvalue())
        for marker in (str(self.home), self.root.name, "Traceback", "DO_NOT_PRINT"):
            self.assertNotIn(marker, out.getvalue() + err.getvalue())
        if code:
            self.assertFalse(out.getvalue())
            self.assertTrue(err.getvalue())
            return
        self.assertFalse(err.getvalue())
        data = json.loads(out.getvalue())
        self.assertEqual(set(data), {"version", "kind", "folders", "truncated", "skipped"})
        self.assertEqual((data["version"], data["kind"]), (1, "spider-folders"))
        self.assertIs(type(data["truncated"]), bool)
        self.assertIs(type(data["skipped"]), int)
        return data

    def test_demo_is_independent(self):
        with patch.object(spider, "scan", side_effect=AssertionError):
            demo = self.cli("--demo")
            self.cli("--demo", self.root, expected=2)
            self.cli("--demo", "--limit", 1, expected=2)
        self.assertEqual(len(set(demo["folders"])), 9)
        self.assertFalse(demo["truncated"])
        self.assertEqual(self.cli(self.root)["folders"], [])

    def test_relative_names_and_no_file_access(self):
        for folder in ("乙/两 个字", "甲", "乙/a"):
            (self.root / folder).mkdir(parents=True)
        (self.root / "DO_NOT_PRINT.txt").write_text("DO_NOT_PRINT")
        with patch("builtins.open", side_effect=AssertionError), patch("io.open", side_effect=AssertionError):
            data = spider.scan(self.root)
        self.assertEqual(data["folders"], ["乙", "甲", "乙/a", "乙/两 个字"])
        self.assertFalse(data["truncated"])
        self.assertEqual(data["skipped"], 0)
        self.assertEqual(self.cli(self.root), data)

    def test_exclusions(self):
        names = [".hidden", "Credentials", "API-Keys", "TOKEN", "keychains",
                 ".git", "密码", "AppData", "library", "my secrets", "node_modules"]
        for name in names:
            (self.root / name / "DO_NOT_PRINT").mkdir(parents=True)
            self.cli(self.root / name, expected=2)
        (self.root / "normal").mkdir()
        data = self.cli(self.root)
        self.assertEqual(data["folders"], ["normal"])
        self.assertEqual(data["skipped"], len(names))
        self.assertFalse(data["truncated"])

    def test_symlinks_and_loop(self):
        outside = self.home / "DO_NOT_PRINT"
        outside.mkdir()
        link = self.root / "pointer"
        try:
            link.symlink_to(outside, target_is_directory=True)
            (self.root / "cycle").symlink_to(self.root, target_is_directory=True)
        except (OSError, NotImplementedError):
            self.skipTest("Symlinks unavailable")
        self.cli(link, expected=2)
        data = self.cli(self.root)
        self.assertEqual((data["folders"], data["skipped"]), ([], 2))

    def test_scope_and_argument_errors_are_generic(self):
        document = self.root / "DO_NOT_PRINT"
        document.touch()
        for args in ((), ("",), (self.home,), (document,), (self.root / "missing",),
                     (self.root / "..",), ("--DO_NOT_PRINT",), (self.root, "--depth", "DO_NOT_PRINT"),
                     (self.root, "--depth", 0), (self.root, "--depth", 6),
                     (self.root, "--limit", -1), (self.root, "--limit", 501)):
            with self.subTest(args=args):
                self.cli(*args, expected=2)
        with patch("os.path.ismount", return_value=True), patch("os.scandir", side_effect=AssertionError):
            self.cli(self.root, expected=2)

    def test_depth_and_limit_do_not_leave_orphans(self):
        for folder in ("a/b/c", "z"):
            (self.root / folder).mkdir(parents=True)
        for args, expected in (([], ["a", "z", "a/b"]), (["--depth", 1], ["a", "z"]),
                               (["--limit", 1], ["a"])):
            data = self.cli(self.root, *args)
            self.assertEqual(data["folders"], expected)
            self.assertTrue(data["truncated"])
            self.assertGreater(data["skipped"], 0)
        full = self.cli(self.root, "--depth", 5, "--limit", 500)
        self.assertEqual(full["folders"], ["a", "z", "a/b", "a/b/c"])
        self.assertFalse(full["truncated"])

    def test_extra_budget_also_counts_regular_files(self):
        for n in range(4):
            (self.root / str(n)).touch()
        with patch.object(spider, "ENTRY_BUDGET", 2):
            data = self.cli(self.root)
        self.assertTrue(data["truncated"])
        self.assertEqual(data["folders"], [])

    def test_inaccessible_folder_does_not_block_others(self):
        (self.root / "ok").mkdir()
        (self.root / "DO_NOT_PRINT").mkdir()
        original = spider.entries

        def restricted(path, expected):
            if path.name == "DO_NOT_PRINT":
                raise PermissionError(str(path))
            return original(path, expected)

        with patch.object(spider, "entries", restricted):
            data = self.cli(self.root)
        self.assertEqual((data["folders"], data["skipped"]), (["ok"], 1))
        with patch.object(spider, "entries", side_effect=PermissionError(str(self.root))):
            self.cli(self.root, expected=2)

    def test_cross_device_entry_is_not_visited(self):
        info = SimpleNamespace(st_mode=stat.S_IFDIR, st_dev=self.root.stat().st_dev + 1)
        item = SimpleNamespace(name="DO_NOT_PRINT", is_symlink=lambda: False,
                               is_dir=lambda **kwargs: True, stat=lambda **kwargs: info)
        with patch.object(spider, "entries", return_value=contextlib.nullcontext([item])) as visit:
            data = self.cli(self.root)
        visit.assert_called_once()
        self.assertEqual((data["folders"], data["skipped"]), ([], 1))

    def test_folder_swap_is_rejected(self):
        path = self.root / "old"
        path.mkdir()
        expected = path.lstat()
        path.rename(self.root / "moved")
        path.mkdir()
        with self.assertRaises(OSError), spider.entries(path, expected):
            self.fail("Replaced directory opened")


if __name__ == "__main__":
    unittest.main()
