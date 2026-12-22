import contextlib
import io
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import probe


class ProbeTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name).resolve()
        env = patch.dict(os.environ, HOME=str(self.home), USERPROFILE=str(self.home))
        env.start()
        self.addCleanup(env.stop)
        self.addCleanup(os.chdir, Path.cwd())
        self.project = self.home / "示例 项目"
        self.project.mkdir()
        os.chdir(self.project)
        self.keep = self.project / "dot-probe-existing.txt"
        self.keep.write_text("keep")

    def attempt(self, respond, expected, retained=False):
        output = io.StringIO()

        def answer(_):
            self.path, = set(self.project.glob("dot-probe-*.txt")) - {self.keep}
            self.value = self.path.read_text().strip()
            self.assertIn("<项目绝对路径>/" + self.path.name, output.getvalue())
            self.assertNotIn(self.value, self.path.name)
            return respond()

        with contextlib.redirect_stdout(output), patch("builtins.input", answer):
            self.assertEqual(probe.main(), expected)
        self.assertNotIn(self.value, output.getvalue())
        self.assertNotIn(str(self.home), output.getvalue())
        self.assertEqual(self.path.exists(), retained)
        self.assertEqual(self.keep.read_text(), "keep")

    def test_match_and_mismatch(self):
        self.attempt(lambda: self.value + "\n", 0)
        name, value = self.path.name, self.value
        self.attempt(lambda: value, 1)
        self.assertNotEqual(name, self.path.name)
        self.assertNotEqual(value, self.value)

    def test_cancel(self):
        self.attempt(lambda: "", 2)
        for error in (EOFError, KeyboardInterrupt, OSError):
            def cancel():
                raise error
            self.attempt(cancel, 2)

    def test_modified_file_retained(self):
        def edit():
            self.path.write_text("edited")
            return self.value
        self.attempt(edit, 2, retained=True)
        self.assertEqual(self.path.read_text(), "edited")

    def test_replacement_with_identical_contents_retained(self):
        def replace():
            other = self.project / "replacement"
            other.write_bytes(self.path.read_bytes())
            other.replace(self.path)
            return self.value
        self.attempt(replace, 2, retained=True)

    def test_missing_file(self):
        def remove():
            self.path.unlink()
            return self.value
        self.attempt(remove, 2)

    def test_refuse_home_and_volume(self):
        os.chdir(self.home)
        with patch("probe.NamedTemporaryFile", side_effect=AssertionError), \
                contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(probe.main(), 2)
            os.chdir(self.project)
            with patch.object(Path, "is_mount", return_value=True):
                self.assertEqual(probe.main(), 2)
