#!/usr/bin/env python3
"""Tests for filesearch.py: python3 shell/apps/search/test_filesearch.py"""
import json
import os
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import filesearch as fs   # noqa: E402


class Search(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = self.tmp.name
        for p in ("Documents/Tax 2026.pdf", "Documents/old/tax 2019.pdf", "Pictures/my syntax.png", "Pictures/new-tax.png",
                  ".secret/tax.txt", "code/node_modules/tax/index.js", "Tax/readme.md", "share/tax-remote.txt"):
            full = os.path.join(self.root, p)
            os.makedirs(os.path.dirname(full), exist_ok=True)
            open(full, "w").close()
        os.symlink(self.root, os.path.join(self.root, "loop"))

    def tearDown(self):
        self.tmp.cleanup()

    def names(self, q, **kw):
        return [f["n"] for f in fs.search(self.root, q, limit=50, **kw)]

    def test_order_and_skips(self):
        got = self.names("tax", skip_mounts={os.path.join(self.root, "share")})
        self.assertEqual(got, ["Tax", "Tax 2026.pdf", "tax 2019.pdf", "new-tax.png", "my syntax.png"])

    def test_words_in_any_order(self):
        self.assertEqual(self.names("2026 tax"), ["Tax 2026.pdf"])

    def test_folder_flag_and_limit(self):
        got = fs.search(self.root, "tax", limit=1)
        self.assertEqual([(f["n"], f["d"]) for f in got], [("Tax", True)])

    def test_nothing(self):
        self.assertEqual(self.names("zzz"), [])
        self.assertEqual(self.names("  "), [])

    def test_budget_stops_the_walk(self):
        self.assertEqual(self.names("tax", budget=-1), [])

    def test_bad_utf8_name_is_left_out(self):
        open(os.path.join(os.fsencode(self.root), b"tax\xff.txt"), "w").close()
        self.assertNotIn("tax\udcff.txt", self.names("tax"))

    def test_mounts(self):
        f = os.path.join(self.root, "mi")
        with open(f, "w") as h:
            h.write("36 1 0:32 / /home/a/my\\040nas rw - cifs //nas/x rw\n37 1 8:1 / /home/a/usb rw - fuseblk /dev/sdb1 rw\n")
        self.assertEqual(fs.slow_mounts(f), {"/home/a/my nas"})

    def test_command(self):
        r = subprocess.run([sys.executable, "-I", os.path.join(HERE, "filesearch.py"), "--root", self.root, "--", "-tax"],
                           capture_output=True, text=True, check=True)
        self.assertEqual(json.loads(r.stdout)["files"][0]["n"], "new-tax.png")


if __name__ == "__main__":
    unittest.main()
