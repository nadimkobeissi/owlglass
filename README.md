<p align="center">
  <img src="OwlGlass/Assets.xcassets/AppIcon.appiconset/OwlGlass-128@2x.png" width="112" height="112" alt="">
</p>

<h1 align="center">OwlGlass</h1>

<p align="center">A macOS taskbar with a button for every window. <a href="https://nadimkobeissi.github.io/owlglass/">Try it in your browser</a>.</p>

![OwlGlass showing five windows, with Winter break minimized and OwlGlass active](Documentation/Taskbar.png)

## Install

Requires **macOS 26 or later**. Install with [Homebrew](https://brew.sh/).

```sh
brew install --cask nadimkobeissi/owlglass/owlglass
```

Or [download the latest release](https://github.com/nadimkobeissi/owlglass/releases/latest), unzip it and drag **OwlGlass.app** into **Applications**.

> [!IMPORTANT]
> OwlGlass restarts and hides the Dock while it runs. Choose **Quit OwlGlass** from the menu bar owl to restore the Dock before updating or uninstalling. [Dock recovery](Documentation/Guide.md#dock-and-recovery)

OwlGlass requires access to all apps to track and control windows. Open **System Settings → Privacy & Security → System & App Protection Override**, add OwlGlass with **+** if needed, and choose **Override System Protections**. On macOS versions before 27.3, turn on OwlGlass under **Accessibility** instead. Reopen OwlGlass after granting access.

## Using OwlGlass

- Press **⌘Tab** to switch back to your last window. Hold **⌘** to browse, hover to preview and click to switch.
- Click a window title to switch to it. Click again to minimize.
- Drag a window onto the owl to pin it. Hold Option to pin the app across launches.
- Press ⌃⌥← or ⌃⌥→ to snap a window to either side, or ⌃⌥↑ to fill the screen above the bar.
- Click the clock for timers, playback, reminders and your calendar.

### Launcher

Click the owl or press **⌥Space**. Press **Return** to switch back to your previous window, or type to search. Try `sfr` for Safari, `~/Downloads` for a folder, or `15% of 80` for an answer you can copy.

Choose **Windows**, **Apps**, **Files** or **Commands** from the **All** menu to narrow the results. Press **⌘K** on a result to pin a window, preview a file or save a favorite folder. **⌘Return** reveals a file, folder or app in Finder.

[Try the launcher with sample files](https://nadimkobeissi.github.io/owlglass/#launcher) · [Launcher shortcuts and examples](Documentation/Guide.md#launcher)

The [user guide](Documentation/Guide.md) covers gestures, shortcuts and [permissions](Documentation/Guide.md#permissions-and-privacy).

## Build from source

With **Xcode 27 or later**, open `OwlGlass.xcodeproj` or run `make build` from the checkout. The app is written to `dist/OwlGlass.app`. Use `make run` to build and launch it.

[Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [GPL-3.0-only](LICENSE)

© 2026 [Nadim Kobeissi](https://github.com/nadimkobeissi) · Inspired by [uBar](https://ubarapp.com/) and [Taskbar](https://lawand.io/taskbar/).
