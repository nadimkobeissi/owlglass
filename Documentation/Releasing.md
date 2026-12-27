# Releasing OwlGlass

1. Set `MARKETING_VERSION` to a stable `X.Y.Z` and increment `CURRENT_PROJECT_VERSION` in [project.yml](../project.yml). Run `xcodegen generate` and include the updated project in the release commit.
2. Optionally add `Documentation/Releases/X.Y.Z.md`. Otherwise GitHub generates the release notes.
3. Run `make release-check` with Xcode 27+, Python 3.9+ and Homebrew. It lints, tests, builds an ad hoc universal ZIP and checks the [cask](../Homebrew/Casks/owlglass.rb.in) in a temporary tap. The preview in `dist/preview/vX.Y.Z/` is for local checks only.
4. Commit and push the reviewed changes to `origin/main`.

## Publish

Use a clean checkout at the pushed commit. You need a **Developer ID Application** identity, permission to push tags, and GitHub CLI write access to the app and [Homebrew tap](https://github.com/nadimkobeissi/homebrew-owlglass).

Set your Apple team ID. On first use, save notarization credentials in Keychain, entering the app-specific password at the prompt.

```sh
export DEVELOPMENT_TEAM=YOURTEAMID
xcrun notarytool store-credentials OwlGlass --apple-id you@example.com --team-id "$DEVELOPMENT_TEAM"
```

Run `Tools/release.py X.Y.Z --publish` with the version from the project. The [script](../Tools/release.py) signs, notarizes and verifies the app, pushes the tag, publishes the ZIP and checksum on GitHub, then verifies the download before updating the cask. Local copies go to `dist/releases/vX.Y.Z/`.

If publication stops, check for a draft or conflicting tag before retrying. If the release is public and only the tap failed, check out the tagged commit and run `Tools/release.py X.Y.Z --tap-only`. Investigate any checksum mismatch. Ship a new version for a changed binary.
