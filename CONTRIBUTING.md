# Contributing to OwlGlass

## Start here

Use Xcode 27 or later with the macOS SDK. The project targets macOS 26, uses Swift 6 language mode with strict concurrency, and has no external package dependencies.

Open `OwlGlass.xcodeproj` and select the shared **OwlGlass** scheme, or use these commands from the repository root.

```sh
make lint
make test
make build
```

`make build` writes `dist/OwlGlass.app`. Quit any running copy before replacing it. Launching the app with `make run` temporarily hides the Dock and can move windows. The build and unit test commands leave the Dock alone.

## Local signing

The Xcode project defaults to ad hoc signing. The Makefile uses an Apple Development identity when it finds exactly one. To choose a team or reproduce the certificate-free CI build, use one of the following commands.

```sh
make build DEVELOPMENT_TEAM=YOUR_TEAM_ID
make build DEVELOPMENT_TEAM=
```

Keep your signing identity and install path consistent. After an ad hoc rebuild or a signature change, macOS may require you to remove and re-add the app in **Privacy & Security → Accessibility**. See [Apple’s code signing requirements](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements).

For upgrades from the previous name, quit the previous app before starting OwlGlass. The first launch imports supported preferences, pinned apps and window shortcuts, leaving the old preferences intact. Check **Open at Login** and reapprove any permissions you use. If you previously enabled Open at Login, you can request registration on the first launch with `open dist/OwlGlass.app --args --restore-login-item`.

## Where to make changes

| Path | Responsibility |
| --- | --- |
| `OwlGlass/Core` | Window identity, ordering, pinning, layout, snap geometry, preferences migration, shortcuts and dashboard models |
| `OwlGlass/Tracking` | Accessibility, workspace events, keyboard shortcuts, minimize controls, desktop restoration, EventKit and playback |
| `OwlGlass/Interface` | AppKit panels, SwiftUI views, previews and drag interactions |
| `OwlGlass/DockSession.swift` | Temporary Dock preferences, session locking and restoration |
| [`ThirdParty/MediaRemoteAdapter`](ThirdParty/MediaRemoteAdapter/README.md) | Source and license for the isolated system Now Playing helper |
| `Tests` and `Tools` | Swift Testing suites, live AppKit checks and icon generation |

The checked-in project is generated from [project.yml](project.yml). After adding files or editing targets, run `xcodegen generate` with [XcodeGen](https://github.com/yonaskolb/XcodeGen) and include the updated project. You only need XcodeGen for project changes.

The [SwiftUI artwork](OwlGlass/Interface/OwlGlassIcon.swift) draws the app icon, circular launcher and monochrome menu bar template. Run `make icons` after changing the artwork. Inspect the 16-point icon and all four taskbar sizes in light and dark mode.

## Test a change

[CI](.github/workflows/ci.yml) tests the release script and runs `make release-check` on GitHub’s [Xcode 27 runner](https://github.com/actions/runner-images/blob/main/images/macos/xcode-27-arm64-Readme.md). This checks formatting, runs the Swift tests, verifies the universal ad hoc app ZIP and audits the Homebrew cask. It never opens the app. Run `python3 -B Tools/test_release.py` to test the release safeguards separately. See [Releasing OwlGlass](Documentation/Releasing.md) for signing, notarization and publication.

Dashboard tests use sample dates, countdowns and playback messages. For dashboard changes, also check calendar and reminder access independently, player changes and seeking, and timer completion with the panel closed. Use test calendars and lists for writes. Confirm the playback helper exits when you close the dashboard or select a direct player.

Run relevant interactive checks one at a time in a logged-in macOS session. They create, move or hide test windows and may change focus.

| Command | What it exercises |
| --- | --- |
| `make check-controls` | The test app’s own minimize buttons, snapping, minimization and restoration |
| `make check-desktop` | Hiding and restoring two test processes, repeated clicks and previously hidden apps |
| `make check-drag` | Taskbar panel events, pin menus, reordering, drag cancellation, popup resizing, launcher focus, dismissal, calculations and keyboard selection |
| `make check-launcher` | Search ranking, duplicate filenames, punctuation, accents and hidden files in the live Spotlight index. Creates a temporary folder in the checkout, asks Spotlight to index it and removes it afterward. |
| `make check-placement` | A separate test window moved and resized against the running OwlGlass taskbar |
| `make benchmark` | CPU time in the running OwlGlass process during 360 moves with 12 windows |
| `make benchmark-titles` | The same workload with 360 title changes on a stationary window |

The placement check and both benchmarks require OwlGlass to be running with Accessibility enabled and a visible taskbar on the main display. See the [user guide](Documentation/Guide.md#limits) for known limitations.

## Submit a change

Describe the behavior you changed, the versions of macOS and Xcode you tested, and any untested cases. Add regression coverage when fixing a bug. For visual changes, use sample windows and crop out personal details. Keep local builds, signing files and user-specific Xcode state out of the pull request.

For sensitive reports, follow the [security policy](SECURITY.md). OwlGlass uses [GPL-3.0-only](LICENSE).
