#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Nadim Kobeissi
# SPDX-License-Identifier: GPL-3.0-only

"""Rehearse or publish one OwlGlass release. See Documentation/Releasing.md."""

import argparse
import base64
from contextlib import contextmanager
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import secrets
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
APP_REPO = "nadimkobeissi/owlglass"
TAP_REPO = "nadimkobeissi/homebrew-owlglass"
CASK = "Casks/owlglass.rb"
BUNDLE_ID = "com.nadimkobeissi.owlglass"


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


def run(*command, **kwargs):
    subprocess.run(command, check=True, **kwargs)


def output(*command):
    return subprocess.check_output(command, text=True).strip()


def version_key(version):
    require(re.fullmatch(r"(?:0|[1-9][0-9]*)(?:\.(?:0|[1-9][0-9]*)){2}", version),
            f"Expected a stable version like 1.0.0, got {version!r}")
    return tuple(map(int, version.split(".")))


def project_version(requested):
    source = (ROOT / "project.yml").read_text()
    versions = re.findall(r'^ +MARKETING_VERSION: "?([0-9.]+)"?$', source, re.M)
    builds = re.findall(r"^ +CURRENT_PROJECT_VERSION: ([0-9]+)$", source, re.M)
    require(len(versions) == len(builds) == 1, "Expected one marketing version and build number in project.yml.")
    version, build = versions[0], builds[0]
    version_key(version)
    if requested is not None:
        require(requested == version, f"Requested {requested}, but project.yml specifies {version}")
    return version, build


def verify_app(app, version, build, team):
    contents = app / "Contents"
    info = plistlib.loads((contents / "Info.plist").read_bytes())
    for key, value in {
        "CFBundleIdentifier": BUNDLE_ID,
        "CFBundleShortVersionString": version,
        "CFBundleVersion": build,
        "LSMinimumSystemVersion": "26.0",
    }.items():
        require(info.get(key) == value, f"Expected {key} = {value}, got {info.get(key)}")
    for permission in ("CalendarsFullAccess", "RemindersFullAccess", "AppleEvents",
                       "DocumentsFolder", "DesktopFolder", "DownloadsFolder"):
        key = f"NS{permission}UsageDescription"
        require(info.get(key), f"Missing {key}")

    resources = contents / "Resources"
    require((resources / "AppIcon.icns").stat().st_size, "Missing app icon")
    adapter = ROOT / "ThirdParty/MediaRemoteAdapter"
    for src in (ROOT / "LICENSE", adapter / "run.pl", adapter / "MediaRemoteAdapter-LICENSE.txt"):
        require((resources / src.name).read_bytes() == src.read_bytes(), f"Wrong bundled {src.name}")

    framework = contents / "Frameworks/MediaRemoteAdapter.framework"
    for binary in (contents / "MacOS/OwlGlass", framework / "MediaRemoteAdapter"):
        require(os.access(binary, os.X_OK), f"Missing executable {binary}")
        require({"arm64", "x86_64"} <= set(output("lipo", "-archs", binary).split()),
                f"Expected a universal binary at {binary}")
    run("codesign", "--verify", "--deep", "--strict", app)
    entitlements = plistlib.loads(subprocess.check_output(
        ["codesign", "--display", "--entitlements", "-", "--xml", app], stderr=subprocess.DEVNULL))
    require(entitlements == plistlib.loads((ROOT / "OwlGlass/OwlGlass.entitlements").read_bytes()),
            "The signed app has unexpected entitlements.")
    if team:
        for bundle in (framework, app):
            details = subprocess.check_output(["codesign", "-dv", "--verbose=4", bundle],
                                              stderr=subprocess.STDOUT, text=True)
            require("Authority=Developer ID Application:" in details and
                    f"TeamIdentifier={team}" in details and "Timestamp=" in details,
                    f"Expected a timestamped Developer ID signature from {team} on {bundle}")


def zip_app(app, archive):
    run("ditto", "-c", "-k", "--sequesterRsrc", "--keepParent", app, archive)


def notarize(app, work):
    submission = work / "submission.zip"
    zip_app(app, submission)
    profile = os.environ.get("NOTARY_PROFILE", "OwlGlass")
    print(f"Waiting for Apple notarization with Keychain profile {profile}…", flush=True)
    result = json.loads(output("xcrun", "notarytool", "submit", submission,
                               "--keychain-profile", profile, "--wait", "--output-format", "json"))
    run("xcrun", "notarytool", "log", result["id"], "--keychain-profile", profile)
    require(result["status"] == "Accepted", f"Notarization failed: {result}")
    run("xcrun", "stapler", "staple", app)


def build_app(work, team):
    print("Checking formatting and running tests…", flush=True)
    run("make", "lint", "test", f"DERIVED_DATA={work / 'DerivedData'}", "DEVELOPMENT_TEAM=")
    print("Building the universal app…", flush=True)
    signing = ["CODE_SIGN_IDENTITY=-"]
    if team:
        signing = ["CODE_SIGN_IDENTITY=Developer ID Application", f"DEVELOPMENT_TEAM={team}",
                   "OTHER_CODE_SIGN_FLAGS=--timestamp"]
    run("xcodebuild", "-quiet", "-project", "OwlGlass.xcodeproj", "-scheme", "OwlGlass",
        "-destination", "generic/platform=macOS", "-configuration", "Release",
        "-derivedDataPath", work / "DerivedData", "ARCHS=arm64 x86_64", "ONLY_ACTIVE_ARCH=NO",
        "CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO", *signing, "build")
    return work / "DerivedData/Build/Products/Release/OwlGlass.app"


def render_cask(version, digest):
    version_key(version)
    require(re.fullmatch("[0-9a-f]{64}", digest), "Invalid SHA-256")
    template = (ROOT / "Homebrew" / (CASK + ".in")).read_text()
    return template.replace("@VERSION@", version).replace("@SHA256@", digest)


@contextmanager
def temporary_tap(work, cask):
    # Modern brew audit takes a tapped name. Isolate trust from the user's taps.
    tap = work / "homebrew-owlglass"
    (tap / "Casks").mkdir(parents=True, exist_ok=True)
    shutil.copyfile(ROOT / "Homebrew/README.md", tap / "README.md")
    (tap / CASK).write_bytes(cask)
    run("git", "init", "-q", "-b", "main", tap)
    run("git", "add", "README.md", CASK, cwd=tap)
    run("git", "-c", "user.name=OwlGlass", "-c", "user.email=check@localhost",
        "-c", "commit.gpgsign=false", "commit", "-qm", "Check cask", cwd=tap)
    name = "owlglass-check/preview-" + secrets.token_hex(6)
    package = name + "/owlglass"
    env = dict(os.environ, XDG_CONFIG_HOME=str(work / "config"), HOMEBREW_NO_AUTO_UPDATE="1",
               HOMEBREW_NO_AUTOREMOVE="1", HOMEBREW_NO_INSTALL_CLEANUP="1",
               HOMEBREW_NO_ANALYTICS="1", HOMEBREW_DEVELOPER="1")
    run("brew", "tap", name, tap.as_uri(), env=env)
    try:
        run("brew", "trust", "--cask", package, env=env)
        run("brew", "style", "--cask", package, env=env)
        run("brew", "audit", "--cask", "--strict", package, env=env)
        yield package, env
    finally:
        run("brew", "untap", name, env=env)


def github(path, *, optional=False, data=None):
    """Distinguish a missing repository/file from a failed GitHub request."""
    args = ["gh", "api", f"repos/{path}"]
    if data is not None:
        args += ["--method", "PUT", "--input", "-"]
    result = subprocess.run(args, input=json.dumps(data) if data is not None else None,
                            capture_output=True, text=True)
    if result.returncode:
        if optional and result.stdout.startswith("{") and json.loads(result.stdout).get("status") == "404":
            return None
        raise RuntimeError(result.stderr.strip() or f"GitHub request failed for {path}")
    return json.loads(result.stdout)


def writable_repo(name, *, optional=False):
    repo = github(name, optional=optional)
    if repo:
        require(repo["full_name"] == name and not repo["private"] and not repo.get("archived")
                and not repo.get("disabled") and repo["permissions"]["push"],
                f"Need write access to the public {name} repository")
    return repo


def tap_status(version, *, create=False, allow_same=False):
    repo = writable_repo(TAP_REPO, optional=True)
    if not repo:
        # A collaborator can publish the app but cannot create another user's tap.
        owner = TAP_REPO.split("/")[0]
        require(output("gh", "api", "user", "--jq", ".login") == owner,
                f"Sign in to gh as {owner} or arrange write access to {TAP_REPO} before releasing.")
        if create:
            run("gh", "repo", "create", TAP_REPO, "--public", "--description", "Homebrew tap for OwlGlass")
        return None
    current = github(f"{TAP_REPO}/contents/{CASK}", optional=True)
    if current:
        source = base64.b64decode(current["content"]).decode()
        match = re.search(r'^  version "([^"]+)"$', source, re.M)
        require(match and version_key(match[1]) <= version_key(version),
                "Refusing to overwrite an unknown or newer cask")
        require(allow_same or match[1] != version, "This version already exists in the tap.")
    return current


def put_file(path, contents, message, previous=None):
    data = {"message": message, "content": base64.b64encode(contents).decode()}
    if previous:
        data["sha"] = previous["sha"]  # GitHub rejects a concurrent change.
    result = github(f"{TAP_REPO}/contents/{path}", data=data)
    print(result["commit"]["html_url"])


def update_tap(version, cask):
    current = tap_status(version, create=True, allow_same=True)
    if current:
        previous = base64.b64decode(current["content"])
        if previous == cask:
            print("The tap already has this release.")
            return
        require(f'  version "{version}"'.encode() not in previous,
                "This version already has a different cask. Publish a new version instead.")
    if not github(f"{TAP_REPO}/contents/README.md", optional=True):
        put_file("README.md", (ROOT / "Homebrew/README.md").read_bytes(), "Document the OwlGlass tap")
    put_file(CASK, cask, f"owlglass {version}", current)


def check_source(tag, commit, *, tap_only=False):
    require(not output("git", "status", "--porcelain", "--untracked-files=normal"),
            "Commit or set aside local changes before publishing.")
    require(output("git", "rev-parse", "HEAD") == commit, "HEAD changed during the release.")
    for flag in ([], ["--push"]):
        remote = output("git", "remote", "get-url", *flag, "--all", "origin").removesuffix(".git")
        require(remote in (f"git@github.com:{APP_REPO}", f"https://github.com/{APP_REPO}",
                           f"ssh://git@github.com/{APP_REPO}"), f"Expected origin to point to {APP_REPO}.")
    ref = f"refs/tags/{tag}"
    lines = output("git", "ls-remote", "origin", "refs/heads/main", ref, ref + "^{}")
    refs = {name: sha for sha, name in map(str.split, lines.splitlines())}
    target = refs.get(ref + "^{}", refs.get(ref))
    require(target == commit or (not target and not tap_only), f"Missing or conflicting remote tag {tag}.")
    if not tap_only:
        require(refs.get("refs/heads/main") == commit, "Push the release commit to origin/main first.")
        if output("git", "tag", "--list", tag):
            require(output("git", "rev-parse", ref + "^{commit}") == commit,
                    f"Local tag {tag} points to a different commit.")
    return bool(target)


def publish_app(version, commit, archive, checksum):
    tag = "v" + version
    if not check_source(tag, commit):
        if not output("git", "tag", "--list", tag):
            run("git", "tag", "-a", tag, commit, "-m", f"OwlGlass {version}")
        run("git", "push", "--no-follow-tags", "origin", f"refs/tags/{tag}")
    notes = ROOT / f"Documentation/Releases/{version}.md"
    options = ["--notes-file", notes] if notes.exists() else ["--generate-notes"]
    run("gh", "release", "create", tag, archive, checksum, "--repo", APP_REPO,
        "--verify-tag", "--latest", "--title", f"OwlGlass {version}", *options)


def published_files(work, version, commit):
    tag = "v" + version
    check_source(tag, commit, tap_only=True)
    latest = github(f"{APP_REPO}/releases/latest")
    require(latest["tag_name"] == tag, f"Expected {tag} to be the latest published release.")
    download = work / "download"
    download.mkdir()
    archive = download / f"OwlGlass-{version}.zip"
    checksum = download / (archive.name + ".sha256")
    for path in (archive, checksum):
        url = f"https://github.com/{APP_REPO}/releases/download/{tag}/{path.name}"
        run("curl", "--fail", "--silent", "--show-error", "--location", "--retry", "3", "--retry-all-errors",
            "--proto", "=https", "--output", path, url)
    digest = hashlib.sha256(archive.read_bytes()).hexdigest()
    require(checksum.read_text() == f"{digest}  {archive.name}\n", "Published checksum mismatch.")
    return archive, digest


def preflight(version, tap_only):
    require(shutil.which("gh"), "Install GitHub CLI with brew install gh.")
    os.environ["GH_HOST"] = "github.com"
    commit = output("git", "rev-parse", "HEAD")
    tag = "v" + version
    check_source(tag, commit, tap_only=tap_only)
    team = os.environ.get("DEVELOPMENT_TEAM", "")
    require(re.fullmatch("[A-Z0-9]{10}", team), "Set DEVELOPMENT_TEAM to your Apple team ID.")
    if not tap_only:
        identities = output("security", "find-identity", "-v", "-p", "codesigning")
        require(any("Developer ID Application:" in line and f"({team})" in line
                    for line in identities.splitlines()), "No Developer ID Application identity for this team.")
        writable_repo(APP_REPO)
        latest = github(f"{APP_REPO}/releases/latest", optional=True)
        require(not latest or version_key(latest["tag_name"].removeprefix("v")) < version_key(version),
                "Release already published or newer version available. Use --tap-only to retry the tap.")
        require(not github(f"{APP_REPO}/releases/tags/{tag}", optional=True), f"{tag} already exists.")
        drafts = output("gh", "release", "list", "--repo", APP_REPO, "--json", "tagName,isDraft",
                        "--jq", ".[] | select(.isDraft) | .tagName")
        require(tag not in drafts.splitlines(), f"Review the existing draft for {tag} before publishing.")
    tap_status(version, allow_same=tap_only)
    return commit, team


def release(args):
    version, build = project_version(args.version)
    tag = "v" + version
    preview = not (args.publish or args.tap_only)
    require(shutil.which("brew"), "Install Homebrew to check the cask.")
    commit = team = None
    if not preview:
        require(args.version, "Specify the version to publish explicitly.")
        commit, team = preflight(version, args.tap_only)

    destination = ROOT / "dist" / ("preview" if preview else "releases") / tag
    with tempfile.TemporaryDirectory(prefix="owlglass-") as directory:
        work = Path(directory)
        if args.tap_only:
            archive, digest = published_files(work, version, commit)
            saved = destination / (archive.name + ".sha256")
            if saved.exists():
                require(saved.read_text() == f"{digest}  {archive.name}\n",
                        "The public ZIP differs from the saved release. Check both files before retrying.")
        else:
            archive = work / f"OwlGlass-{version}.zip"
            app = build_app(work, team)
            if team:
                verify_app(app, version, build, team)
                notarize(app, work)
            # The ticket belongs to the app. Hash the new ZIP made after stapling.
            zip_app(app, archive)
            digest = hashlib.sha256(archive.read_bytes()).hexdigest()
        checksum = work / (archive.name + ".sha256")
        checksum.write_text(f"{digest}  {archive.name}\n")
        run("ditto", "-x", "-k", archive, work / "unpacked")
        unpacked = work / "unpacked/OwlGlass.app"
        verify_app(unpacked, version, build, team)
        if team:
            run("xcrun", "stapler", "validate", unpacked)
            run("syspolicy_check", "distribution", unpacked)
        cask = render_cask(version, digest).encode()
        with temporary_tap(work, cask) as (package, env):
            (destination / "Casks").mkdir(parents=True, exist_ok=True)
            for file in (archive, checksum):
                shutil.copyfile(file, destination / file.name)
            (destination / CASK).write_bytes(cask)
            print(f"Verified {archive.name} ({digest}) in {destination}", flush=True)
            if preview:
                print("Ad hoc preview only. No tag, release or tap was published.")
                return
            if args.publish:
                publish_app(version, commit, archive, checksum)
                print(f"GitHub release published. To retry the tap, run Tools/release.py {version} --tap-only")
                _, remote_digest = published_files(work, version, commit)
                require(remote_digest == digest, "GitHub served different bytes. Tap update aborted.")
            run("brew", "audit", "--cask", "--strict", "--online", package, env=env)
        update_tap(version, cask)
        print(f"Released https://github.com/{APP_REPO}/releases/tag/{tag}")
        print("brew install --cask nadimkobeissi/owlglass/owlglass")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("version", nargs="?", help="stable version from project.yml, e.g. 1.0.0")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--dry-run", action="store_true", help="build and check a local ad hoc ZIP and cask (default)")
    mode.add_argument("--publish", action="store_true", help="sign, notarize, tag and publish to GitHub and Homebrew")
    mode.add_argument("--tap-only", action="store_true", help="publish the cask from an existing verified release")
    args = parser.parse_args()
    os.chdir(ROOT)
    try:
        release(args)
    except subprocess.CalledProcessError as error:
        if error.stdout:
            print(error.stdout, file=sys.stderr)
        sys.exit(f"Release stopped: {error}")
    except (OSError, ValueError, RuntimeError) as error:
        sys.exit(f"Release stopped: {error}")


if __name__ == "__main__":
    main()
