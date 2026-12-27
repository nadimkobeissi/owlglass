# SPDX-FileCopyrightText: 2026 Nadim Kobeissi
# SPDX-License-Identifier: GPL-3.0-only

"""Offline regression tests for Tools/release.py."""

import base64
import hashlib
import io
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
from types import SimpleNamespace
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

    def test_install_instructions_and_cask_agree(self):
        command = "brew install --cask nadimkobeissi/owlglass/owlglass"
        for path in ("README.md", "Homebrew/README.md", "docs/index.html"):
            self.assertIn(command, (release.ROOT / path).read_text())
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


class ReleaseFlow(unittest.TestCase):
    """Simulate GitHub, Apple and command execution, retaining real file and digest handling."""

    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        shutil.copytree(release.ROOT / "Homebrew", self.root / "Homebrew")
        (self.root / "project.yml").write_text("    MARKETING_VERSION: 1.0.0\n    CURRENT_PROJECT_VERSION: 1\n")
        self.commands = []
        self.files = {}
        self.has_tap = False
        self.login = release.TAP_REPO.split("/")[0]
        self.published = False
        self.archive = b"signed and stapled"
        self.remote = self.archive
        self.checksum = None
        self.notary = "Accepted"
        self.args = SimpleNamespace(version="1.0.0", publish=True, tap_only=False)
        for replacement in (
            patch.object(release, "ROOT", self.root),
            patch.object(release, "verify_app"),
            patch.object(release, "check_source", return_value=False),
            patch.object(release, "run", side_effect=self.command),
            patch.object(release, "github", side_effect=self.api),
            patch.object(release, "output", side_effect=self.output),
            patch.dict(os.environ, DEVELOPMENT_TEAM="ABCDEFGHIJ"),
            patch("shutil.which", return_value="/usr/bin/tool"),
            patch("sys.stdout", new_callable=io.StringIO),
        ):
            replacement.start()
            self.addCleanup(replacement.stop)

    def output(self, *args):
        if args[:3] == ("gh", "api", "user"):
            return self.login
        if args[0] == "security":
            return '1) X "Developer ID Application: Test (ABCDEFGHIJ)"'
        if args[:3] == ("xcrun", "notarytool", "submit"):
            return '{"id":"submission","status":"%s"}' % self.notary
        if args[:2] == ("git", "rev-parse"):
            return "commit"
        return ""

    def command(self, *args, **kwargs):
        self.commands.append(args)
        if args[:2] == ("ditto", "-c"):
            args[-1].write_bytes(self.archive)
        if args[:3] == ("gh", "release", "create"):
            self.assertIn("--verify-tag", args)
            self.assertEqual(args[4].read_bytes(), self.archive)
            self.published = True
        if args[0] == "curl":
            self.assertTrue(self.published)
            path = args[-2]
            if path.suffix == ".zip":
                path.write_bytes(self.remote)
            else:
                digest = self.checksum or hashlib.sha256(self.remote).hexdigest()
                path.write_text(f"{digest}  OwlGlass-1.0.0.zip\n")
        if args[:3] == ("gh", "repo", "create"):
            self.assertTrue(self.published)
            self.has_tap = True

    def api(self, path, *, optional=False, data=None):
        if path in (release.APP_REPO, release.TAP_REPO):
            if path == release.TAP_REPO and not self.has_tap:
                return None
            return {"full_name": path, "private": False, "permissions": {"push": True}}
        if path.startswith(release.APP_REPO + "/releases/"):
            return {"tag_name": "v1.0.0"} if self.published else None
        name = path.removeprefix(release.TAP_REPO + "/contents/")
        if data is not None:
            self.assertTrue(self.has_tap)
            self.assertTrue(any("--online" in cmd for cmd in self.commands))
            self.assertEqual(data.get("sha"), "previous" if name in self.files else None)
            self.files[name] = base64.b64decode(data["content"])
            return {"commit": {"html_url": "test"}}
        if name in self.files:
            return {"sha": "previous", "content": base64.b64encode(self.files[name])}
        self.assertTrue(optional)
        return None

    def test_dry_run_never_publishes_or_contacts_apple(self):
        self.args.publish = False
        release.release(self.args)
        release.github.assert_not_called()
        self.assertFalse(any(cmd[0] in ("gh", "curl", "xcrun") or cmd[:2] == ("git", "push")
                             for cmd in self.commands))
        self.assertTrue((self.root / "dist/preview/v1.0.0" / release.CASK).exists())

    def test_first_release_then_tap_retry(self):
        release.release(self.args)
        self.assertTrue(self.published)
        self.assertTrue(self.has_tap)
        self.assertIn("README.md", self.files)
        self.assertIn(hashlib.sha256(self.archive).hexdigest().encode(), self.files[release.CASK])
        self.assertIn(("git", "push", "--no-follow-tags", "origin", "refs/tags/v1.0.0"), self.commands)
        self.commands.clear()
        self.args = SimpleNamespace(version="1.0.0", publish=False, tap_only=True)
        self.files[release.CASK] = b'  version "0.9.0"'
        release.release(self.args)
        release.release(self.args)  # Identical retry is a no-op.
        self.assertFalse(any(cmd[0] in ("xcodebuild", "gh") for cmd in self.commands))
        self.assertIn(b'version "1.0.0"', self.files[release.CASK])

    def test_notary_rejection_prevents_tag_and_release(self):
        self.notary = "Invalid"
        with self.assertRaisesRegex(RuntimeError, "Notarization"):
            release.release(self.args)
        self.assertFalse(self.published)
        self.assertFalse(any(cmd[:2] == ("git", "tag") for cmd in self.commands))

    def test_build_must_be_signed_for_the_requested_team(self):
        os.environ["DEVELOPMENT_TEAM"] = "ZZZZZZZZZZ"
        with self.assertRaisesRegex(RuntimeError, "Developer ID Application"):
            release.release(self.args)
        self.assertEqual(self.commands, [])

    def test_require_the_owner_only_when_creating_the_tap(self):
        self.login = "collaborator"
        with self.assertRaisesRegex(RuntimeError, "Sign in to gh"):
            release.release(self.args)
        self.assertEqual(self.commands, [])
        self.has_tap = True
        release.release(self.args)
        self.assertIn(release.CASK, self.files)

    def test_tap_only_checks_the_public_checksum_before_unpacking(self):
        self.args = SimpleNamespace(version="1.0.0", publish=False, tap_only=True)
        self.published = True
        self.checksum = "0" * 64
        with self.assertRaisesRegex(RuntimeError, "checksum mismatch"):
            release.release(self.args)
        self.assertFalse(any(cmd[0] == "ditto" for cmd in self.commands))
        self.assertFalse(self.has_tap)

    def test_failed_online_audit_leaves_the_tap_untouched(self):
        def fail_audit(*args, **kwargs):
            if "--online" in args:
                raise subprocess.CalledProcessError(1, args)
            self.command(*args, **kwargs)

        release.run.side_effect = fail_audit
        with self.assertRaises(subprocess.CalledProcessError):
            release.release(self.args)
        self.assertTrue(self.published)
        self.assertFalse(self.has_tap)
        self.assertEqual(self.commands[-1][:2], ("brew", "untap"))

    def test_changed_public_download_stops_before_creating_tap(self):
        self.remote = b"unexpected"
        with self.assertRaisesRegex(RuntimeError, "different bytes"):
            release.release(self.args)
        self.assertTrue(self.published)
        self.assertFalse(self.has_tap)
        self.assertEqual(self.commands[-1][:2], ("brew", "untap"))
        self.args = SimpleNamespace(version="1.0.0", publish=False, tap_only=True)
        with self.assertRaisesRegex(RuntimeError, "saved release"):
            release.release(self.args)
        self.assertFalse(self.has_tap)

    def test_never_replace_a_published_build(self):
        self.published = self.has_tap = True
        with self.assertRaisesRegex(RuntimeError, "already published"):
            release.release(self.args)
        for version in ("1.0.0", "1.1.0", "unknown"):
            self.files[release.CASK] = f'  version "{version}"'.encode()
            with self.subTest(version=version), self.assertRaises(RuntimeError):
                release.update_tap("1.0.0", b"different contents")


if __name__ == "__main__":
    unittest.main()
