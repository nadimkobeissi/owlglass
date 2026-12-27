# Releasing OwlGlass

OwlGlass ships a universal app ZIP on [GitHub Releases](https://github.com/nadimkobeissi/owlglass/releases). The [release script](../Tools/release.py) publishes the matching cask to `nadimkobeissi/homebrew-owlglass`. A commit to that tap’s default branch makes the new version available through `brew update` and `brew upgrade`. No second GitHub release or pull request to Homebrew is needed.

## Rehearse locally

Use a Mac with Xcode 27 or later, Python 3.9 or later and current Homebrew. Run this from the checkout.

```sh
make release-check
```

This is also the default mode of `Tools/release.py`. It allows a dirty checkout and needs no signing credentials or GitHub access. Homebrew may download its developer tools on first use. The script runs lint and tests, builds an ad hoc universal app in a temporary directory, archives it and checks the extracted app. It verifies both architectures of the app and embedded framework, bundle metadata, permissions, icon, licenses, player helper and code signatures.

Inspect the ZIP, SHA-256 file and rendered `Casks/owlglass.rb` in `dist/preview/v1.0.0/`. The rehearsal uses a temporary local tap and isolated trust settings for `brew style` and `brew audit --strict`. It never launches OwlGlass or publishes the preview. Keep the preview private. Its checksum will differ from the signed release.

## Prepare a version

The first version is already set to **1.0.0** (build **1**), tagged **v1.0.0** on publication.

1. For later versions, edit `MARKETING_VERSION` and increment `CURRENT_PROJECT_VERSION` in [project.yml](../project.yml). Use three numeric components for a stable version. Run `xcodegen generate` and include the regenerated project in the release commit.
2. Review [the 1.0.0 release notes](Releases/1.0.0.md). For future releases, add `Documentation/Releases/<version>.md` or let GitHub generate the notes.
3. Review the [cask template](../Homebrew/Casks/owlglass.rb.in) if the app name, deployment target or bundle ID changes. Run the rehearsal and [interactive checks](../CONTRIBUTING.md#test-a-change) appropriate to the release. Commit and push the reviewed changes to `main`.

## Set up the publishing Mac

### 1. Install the signing identity

You need an active Apple Developer Program membership. The Account Holder can [create a Developer ID certificate](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/). If the signing identity is already on another Mac, you can [export it as a password-protected `.p12`](https://help.apple.com/xcode/mac/current/en.lproj/dev154b28f09.html) and double-click it on this Mac to import the certificate and private key.

1. Open **Xcode → Settings → Apple Accounts** and sign in.
2. Select your paid developer team and click **Manage Certificates**.
3. Click **+ → Developer ID Application**. OwlGlass ships as an app in a ZIP. The Installer certificate is for `.pkg` files.
4. In Terminal, verify that the signing identity is available.

```sh
security find-identity -v -p codesigning
```

Find the **Developer ID Application** line. Copy the ten-character Team ID in parentheses at the end. If you only see **Apple Development**, check that you selected the right team and have the private key on this Mac.

### 2. Save notarization credentials in Keychain

Sign in to [account.apple.com](https://account.apple.com/) with the same Apple Account. Under **Sign-In and Security → App-Specific Passwords**, [generate a password](https://support.apple.com/en-us/102654) named `OwlGlass Notarization`. This requires two-factor authentication.

Replace `YOURTEAMID` and the email below. Paste the generated password **only at the secure prompt**. Keep passwords and private keys out of shell commands and the repository.

```sh
export DEVELOPMENT_TEAM=YOURTEAMID
xcrun notarytool store-credentials OwlGlass \
  --apple-id "you@example.com" \
  --team-id "$DEVELOPMENT_TEAM"
```

[Test the saved credentials](https://developer.apple.com/documentation/technotes/tn3147-migrating-to-the-latest-notarization-tool) without uploading an app. An empty history is fine.

```sh
xcrun notarytool history --keychain-profile OwlGlass
```

The script uses the Keychain profile `OwlGlass` by default. Set `NOTARY_PROFILE` only if you chose a different profile name. The profile persists across Terminal sessions. Set `DEVELOPMENT_TEAM` again in each new shell before publishing.

### 3. Check GitHub access

Run `gh api user --jq .login`. Sign in as `nadimkobeissi` with `gh auth login` if needed to create the public tap on the first release. Once the tap exists, write access to both repositories is enough. Git must be able to push tags to `origin`.

## Publish both releases

From a clean checkout at the pushed `origin/main` commit, substitute your team ID and run the following.

```sh
export DEVELOPMENT_TEAM=YOURTEAMID
Tools/release.py 1.0.0 --publish
```

The script repeats the checks with Developer ID signing, submits a ZIP to Apple, staples the accepted ticket to the app and repacks it. It verifies the final ZIP with `codesign`, `stapler` and `syspolicy_check` before creating an annotated tag and publishing the GitHub release with its ZIP and checksum. Local copies go to `dist/releases/v1.0.0/`.

The script downloads the public assets, compares the SHA-256 with the local ZIP and runs Homebrew’s online audit. It then creates the tap if needed and commits the cask. The [tap README](../Homebrew/README.md) is added only when absent. Existing tags must point to the release commit. The script never moves a tag, replaces a published asset or downgrades the tap.

## Recover and verify

- If signing or notarization fails, fix the reported issue and rerun `--publish`. No tag is pushed before the local checks pass.
- If the tag exists but publication failed, inspect GitHub for an incomplete draft. Resolve any draft first, then retry `--publish` from the same commit.
- If the GitHub release is public and the tap update failed, check out the tagged commit, set `DEVELOPMENT_TEAM` and run `Tools/release.py 1.0.0 --tap-only`. It verifies the latest published archive, checksum, signing team and notarization without rebuilding or changing GitHub release assets. It also checks the saved release checksum if present. An identical cask needs no update.
- Investigate mismatches before retrying. Ship a new version for a changed binary.

On a clean test Mac, check the public install and quit from the menu bar owl before uninstalling. Verify that quitting restores the Dock.

```sh
brew install --cask nadimkobeissi/owlglass/owlglass
brew info --cask owlglass
brew livecheck --cask nadimkobeissi/owlglass/owlglass
open -a OwlGlass
```

Then run `HOMEBREW_NO_AUTOREMOVE=1 brew uninstall --cask owlglass` to leave unrelated dependencies in place during testing. The cask requests a normal quit on removal and upgrades. Even `--zap` preserves any pending `Dock.plist` [recovery backup](Guide.md#dock-and-recovery).

## Homebrew conventions

The [tap layout](https://docs.brew.sh/How-to-Create-and-Maintain-a-Tap) and [fully qualified install command](https://docs.brew.sh/Tap-Trust) let users trust just this cask. The [Cask Cookbook](https://docs.brew.sh/Cask-Cookbook) describes the minimum macOS symbol, uninstall and zap stanzas. The standard GitHub release URL supports automatic [version detection](https://docs.brew.sh/Brew-Livecheck). Each version pins the [SHA-256 of the exact download](https://docs.brew.sh/Checksum-Requirements).
