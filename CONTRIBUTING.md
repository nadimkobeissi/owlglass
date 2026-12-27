# Contributing to OwlGlass

Use Xcode 27 or later. Open the shared **OwlGlass** scheme or run these commands from the repository root.

```sh
make lint
make test
make build
```

`make build` writes `dist/OwlGlass.app`. The Makefile uses a single available Apple Development identity. Set `DEVELOPMENT_TEAM` to choose a team, or use `make build DEVELOPMENT_TEAM=` for ad hoc signing. Changing the signature or install path may require granting Accessibility again.

## Working on the app

- [Core](OwlGlass/Core) holds the models and layout logic. [Tracking](OwlGlass/Tracking) talks to macOS. [Interface](OwlGlass/Interface) contains the AppKit panels and SwiftUI views.
- For file or target changes, edit [project.yml](project.yml) as needed, run [`xcodegen generate`](https://github.com/yonaskolb/XcodeGen) and commit the regenerated project.
- Run `make icons` after changing the [icon artwork](OwlGlass/Interface/OwlGlassIcon.swift). Open [docs/index.html](docs/index.html) directly to preview the GitHub Pages demo.

## Checking changes

The Swift tests run without launching OwlGlass. For window or taskbar changes, run `make check-controls` or `make check-drag` in a logged-in session. These checks open test windows and can change focus. Running the app itself hides the Dock and can move windows. [Quit from the menu bar owl](Documentation/Guide.md#dock-and-recovery) when done.

[CI](.github/workflows/ci.yml) runs `make release-check`, which also tests the release script and verifies a universal ZIP and Homebrew cask. See [Releasing](Documentation/Releasing.md) for signing and publishing.

In your pull request, describe the change and how you tested it. Report [security issues](SECURITY.md) privately.
