# Homebrew tap for OwlGlass

[OwlGlass](https://nadimkobeissi.github.io/owlglass/) is a per-window taskbar for macOS 26 and later.

```sh
brew install --cask nadimkobeissi/owlglass/owlglass
open -a OwlGlass
```

OwlGlass requires access to all apps. In **System Settings → Privacy & Security**, enable **System & App Protection Override** for OwlGlass (**Accessibility** before macOS 27.3), then reopen it. OwlGlass hides the Dock while running. Choose **Quit OwlGlass** from the menu bar owl to restore it.

Use `brew upgrade --cask owlglass` to update or `brew uninstall --cask owlglass` to remove it.

The [OwlGlass release script](https://github.com/nadimkobeissi/owlglass/blob/main/Tools/release.py) maintains this cask. Please [report issues in the app repository](https://github.com/nadimkobeissi/owlglass/issues).
