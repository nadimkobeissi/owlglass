# SPDX-FileCopyrightText: 2026 Nadim Kobeissi
# SPDX-License-Identifier: GPL-3.0-only

"""Offline regression tests for Tools/release.py."""

import base64
import hashlib
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import release


class ReleaseChecks(unittest.TestCase):
    def test_version_and_checksum(self):
        for version in ("1.0", "v1.0.0", "01.0.0", "1.0.0-rc.1", "1.0.0/../x"):
            with self.subTest(version=version), self.assertRaises(RuntimeError):
                release.render_cask(version, "a" * 64)
        with self.assertRaises(RuntimeError):
            release.render_cask("1.0.0", ":no_check")
        with self.assertRaises(RuntimeError):
            release.project_version("not-the-project-version")
        self.assertGreater(release.version_key("1.10.0"), release.version_key("1.9.9"))

    def test_cask_quits_the_app_and_preserves_dock_recovery(self):
        version, _ = release.project_version(None)
        cask = release.render_cask(version, "b" * 64).replace("#{version}", version)
        url = f"https://github.com/{release.APP_REPO}/releases/download/v{version}/OwlGlass-{version}.zip"
        self.assertIn(f'url "{url}"', cask)
        self.assertIn(f'uninstall quit: "{release.BUNDLE_ID}"', cask)
        self.assertNotIn("Dock.plist", cask)
        self.assertNotIn('"~/Library/Application Support/OwlGlass"', cask)

    def test_only_a_404_counts_as_missing(self):
        for code in (401, 403, 404, 500):
            failure = subprocess.CompletedProcess("gh", 1, '{"status":"%d"}' % code, "API failed")
            with self.subTest(code=code), patch("subprocess.run", return_value=failure):
                if code == 404:
                    self.assertIsNone(release.github("missing", optional=True))
                else:
                    with self.assertRaises(RuntimeError):
                        release.github("missing", optional=True)

    def test_source_must_be_clean_pushed_and_match_the_tag(self):
        origin = f"git@github.com:{release.APP_REPO}.git"
        main = "head\trefs/heads/main"
        tag = "\nobject\trefs/tags/v1.0.0\nhead\trefs/tags/v1.0.0^{}"
        for replies in (["dirty"], ["", "head", origin, "wrong"],
                        ["", "head", origin, origin, "old\trefs/heads/main"],
                        ["", "head", origin, origin, main + tag.replace("head", "old")],
                        ["", "head", origin, origin, main, "v1.0.0", "old"]):
            with self.subTest(replies=replies), patch.object(release, "output", side_effect=replies):
                with self.assertRaises(RuntimeError):
                    release.check_source("v1.0.0", "head")
        with patch.object(release, "output", side_effect=["", "head", origin, origin, main + tag]):
            self.assertTrue(release.check_source("v1.0.0", "head", tap_only=True))

    @patch.object(release, "run")
    @patch.object(release, "output", return_value='{"id":"test","status":"Invalid"}')
    def test_rejected_submission_is_never_stapled(self, output, run):
        with self.assertRaisesRegex(RuntimeError, "Notarization"):
            release.notarize(Path("OwlGlass.app"), Path("work"))
        self.assertFalse(any(call.args[:2] == ("xcrun", "stapler") for call in run.call_args_list))

    @patch.object(release, "check_source")
    @patch.object(release, "github", return_value={"tag_name": "v1.0.0"})
    @patch.object(release, "run")
    def test_download_must_match_published_checksum(self, run, github, check_source):
        data = b"signed app"
        digest = hashlib.sha256(data).hexdigest()

        def download(*args):
            path = args[args.index("--output") + 1]
            if path.suffix == ".zip":
                path.write_bytes(data)
            else:
                path.write_text(f"{digest}  OwlGlass-1.0.0.zip\n")

        run.side_effect = download
        with tempfile.TemporaryDirectory() as work:
            archive, actual = release.published_files(Path(work), "1.0.0", "head")
            self.assertEqual(archive.read_bytes(), data)
            self.assertEqual(actual, digest)
        data = b"changed download"
        with tempfile.TemporaryDirectory() as work, self.assertRaisesRegex(RuntimeError, "checksum mismatch"):
            release.published_files(Path(work), "1.0.0", "head")

    @patch.object(release, "writable_repo", return_value={"full_name": release.TAP_REPO})
    @patch.object(release, "github")
    @patch.object(release, "put_file")
    def test_tap_retry_never_overwrites_a_published_build(self, put, github, repo):
        cask = release.render_cask("1.0.0", "a" * 64).encode()
        github.return_value = {"content": base64.b64encode(cask)}
        release.update_tap("1.0.0", cask)
        for version in ("1.0.0", "0.9.9"):
            with self.subTest(version=version), self.assertRaises(RuntimeError):
                release.update_tap(version, release.render_cask(version, "b" * 64).encode())
        put.assert_not_called()


if __name__ == "__main__":
    unittest.main(buffer=True)
