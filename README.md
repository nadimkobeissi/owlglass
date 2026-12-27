<p align="center">
  <img src="OwlGlass/Assets.xcassets/AppIcon.appiconset/OwlGlass-128@2x.png" width="112" height="112" alt="">
</p>

<h1 align="center">OwlGlass</h1>

<p align="center">A taskbar for macOS that gives each window its own button. <a href="https://nadimkobeissi.github.io/owlglass/">Try the demo</a>.</p>

![OwlGlass taskbar with five windows, one minimized and one active](Documentation/Taskbar.png)

## Install

OwlGlass runs on **macOS 26 or later**. Starting with 1.0, install it with [Homebrew](https://brew.sh/).

```sh
brew install --cask nadimkobeissi/owlglass/owlglass
```

You can also download the app ZIP from [GitHub Releases](https://github.com/nadimkobeissi/owlglass/releases), unzip it and drag **OwlGlass.app** into **Applications**.

> [!IMPORTANT]
> OwlGlass restarts and hides the Dock while it runs. Choose **Quit OwlGlass** from the menu bar owl to restore your Dock settings. [Dock recovery](Documentation/Guide.md#dock-and-recovery)

Open **OwlGlass** from Applications. Enable it in **System Settings → Privacy & Security → Accessibility** to control individual windows. Without access, you’ll see one button per app.

## Using OwlGlass

| To | What to do |
| --- | --- |
| Switch windows | Click a window title. Click the active window again to minimize it. |
| Pin a window or app | Drag a window onto the owl. Hold Option while dragging to pin the app across launches. |
| Snap a window | Press ⌃⌥← or ⌃⌥→ for half the screen, or ⌃⌥↑ to fill it. |
| Search or calculate | Press ⌥Space or click the taskbar owl. Press Return to open a result or copy an answer. |
| Open the dashboard | Click the clock for CPU usage, memory pressure, playback, timers, reminders and your calendar. |

Choose **Settings** from the menu bar owl to change shortcuts, choose displays or enable **Open at Login**. The [user guide](Documentation/Guide.md) covers more gestures and [optional permissions](Documentation/Guide.md#permissions-and-privacy).

Quit OwlGlass before updating with `brew upgrade --cask owlglass` or removing it with `brew uninstall --cask owlglass`.

## For developers

With **Xcode 27 or later**, build and run from source.

```sh
git clone https://github.com/nadimkobeissi/owlglass.git OwlGlass
cd OwlGlass
make run
```

`make build` writes `dist/OwlGlass.app` without launching it. Run `make lint` and `make test` before submitting changes. See [Contributing](CONTRIBUTING.md), [Releasing](Documentation/Releasing.md) and [Security](SECURITY.md).

© 2026 [Nadim Kobeissi](https://github.com/nadimkobeissi) · [GPL-3.0-only](LICENSE) · Inspired by [uBar](https://ubarapp.com/) and [Taskbar](https://lawand.io/taskbar/).
