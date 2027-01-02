# OwlGlass user guide

[Install OwlGlass](../README.md#install) · [Launcher](#launcher) · [Shortcuts](#keyboard-shortcuts) · [Permissions](#permissions-and-privacy) · [Dock recovery](#dock-and-recovery)

OwlGlass sits flush with the bottom of each enabled display. Each window gets a button with its app icon and title. An underline marks the active window. A short dash marks a minimized window or hidden app. When space runs out, OwlGlass groups windows from the same app.

## Using the taskbar

Full-screen apps and videos cover the taskbar on their display. The bar returns when you exit full screen. You can still press **⌥Space** to open the launcher. To keep the bar visible, use **Fill Screen** (⌃⌥↑).

Pinned apps keep their order on the left. When you open a pinned app, its icon becomes a window button. Additional windows appear beside it. When you close the last window, the icon returns. Windows from unpinned apps appear to the right of the divider.

| To | Do this |
| --- | --- |
| Switch or minimize | Click a window to bring it forward. Click the active window again to minimize it. Right-click for window controls. |
| Preview windows | Hover over a window button until its card appears. Move along the bar to preview other windows without waiting again. |
| Reorder | Drag a window or group left or right. Dragging a pinned app among the pins moves its windows together. Release outside the bar to cancel. |
| Pin one window | Drag it onto the owl or choose **Pin Window** from the launcher’s **…** menu. Its window badge stays until you unpin it, close the window, or quit OwlGlass. |
| Pin an app | Hold Option while dragging it into the pin area, drag a whole group there, or choose **Pin App** from a launcher result’s **…** menu. App pins persist across launches. |
| Unpin | Drag the pin or its window button to the right of the divider, or right-click it and choose **Unpin App** or **Unpin Window**. |
| Find a grouped window | Click the numbered button to pick a window. Extra items are in the overflow menu. You can turn grouping off in Settings. |
| Drop a file into a window | Hold the file over a button for about half a second. Move into the raised window before releasing. For groups, hover over the desired window in the list. |
| Show or restore the desktop | Click the narrow strip at the far right. Click again to restore the apps OwlGlass hid. Apps you had already hidden stay hidden. |
| Open the dashboard | Click the clock. Click it again or press Escape to close. |

## Window switcher

Press **⌘Tab** to return to the last window you used, even in the same app. Hold **⌘** to see windows in recent-use order on the display under the pointer. Tap **Tab** or use the arrow keys to move. **⇧Tab** goes back.

Hover over a window to select it and see its title and status below the icons. If the title doesn’t fit, a card shows more of it. Click, release **⌘** or press Return to switch. Escape cancels and leaves the original window in front.

The switcher includes minimized and hidden windows, windows OwlGlass knows about on other Spaces, and running apps with no open windows. Turn on **Show window thumbnails** in **Settings → Windows** to see larger previews on hover. Windows without a thumbnail show their app icon.

To use the macOS app switcher, turn off **Use ⌘Tab to switch between windows** in **Settings → Windows** or quit OwlGlass. **⌥Tab** stays available.

## Launcher

Click the owl on the left of the taskbar or press **⌥Space**. If you’ve switched windows since opening OwlGlass, **Switch back** selects the previous window when it’s available. Press Return to go straight back.

The launcher lists pinned apps and windows in taskbar order, then other windows by recent use and any favorite folders. A pinned window under Switch back appears only once. **Active**, **Minimized** and **Hidden** tell you what will happen when you select a window. Returning to a minimized or hidden window restores it.

[Try the launcher in your browser](https://nadimkobeissi.github.io/owlglass/#launcher) with sample windows and files. Changes to the demo last until you reload the page.

### Search by name or path

Start typing to search everything. An exact window title beats a partial app name. If an app and window have the same exact name, the app comes first. You can combine an app name with part of a window title, such as `Finder Posters`, or abbreviate names with at least three letters, such as `sfr` for Safari and `vsc` for Visual Studio Code.

Choose a scope from the **All** menu to narrow the results.

| Scope | What you can find |
| --- | --- |
| Windows | Open, minimized and hidden windows. |
| Apps | Installed apps. Leave the search empty to browse them. |
| Files | Files and folders by name or full path. Leave the search empty to see your favorite folders. |
| Commands | Show Desktop or Restore Windows, OwlGlass Settings, Keyboard Shortcuts and Folder Access. |

OwlGlass uses Spotlight to find up to 100 folders and 100 files by name. Check the parent folder under each result to distinguish duplicate names. If a file is missing, narrow the search or check **Settings → Search**. **Folder Access…** also appears when a file search returns no matches.

For a known location, type a path such as `~/Downloads` or `/Applications` in All or Files. OwlGlass checks that item directly, so an accessible path can work even if Spotlight excludes it.

### Actions

Right-click a result, click **…** or press **⌘K**. The available actions depend on the result. With a file, folder or app selected, hold **⌘** to see **Show in Finder** in the footer and press Return to reveal it.

| Result | Available actions |
| --- | --- |
| Window | Choose **Pin Window** for this window or **Pin App** to keep the app across launches. Restore, minimize or close a window. Use **Move & Resize** to tile it or **Move to This Display** to bring an open window over from another screen. |
| App | Open it, pin or unpin it, show it in Finder, or quit a running app other than Finder. |
| File | Open it, preview it with **Quick Look**, choose **Open With**, reveal it in Finder or copy its path. |
| Folder | Open it in Finder or Terminal, copy its path, reveal it in Finder, or add it to or remove it from favorites. |
| Calculation | Copy the result or the original expression. |

### Calculate and convert

Use **All** for calculations. Return copies the answer. A number on its own still searches names.

| Try | Result |
| --- | --- |
| `(18 + 7) * 4` | `100` |
| `15% of 80` | `12` |
| `12 as % of 80` | `15%` |
| `10 km to mi` | About 6.21 miles |
| `32 F in C` | `0 °C` |
| `today + 2 weeks` | The date 14 days from today |
| `2026-03-30 - 2026-03-28` | `2 days` |

Conversions cover length, mass, volume, temperature, duration, speed and data storage. For dates, use `today` or `YYYY-MM-DD` and add or subtract days, weeks, months or years.

## Clock dashboard

Click the gear to open **Settings → Dashboard**. You can show or hide the clock, change your greeting, choose a player and select which cards to display.

- **System activity** shows CPU usage and memory pressure while visible.
- **Now Playing** follows the system player or controls Music or Spotify directly. Drag the slider to seek.
- **Timers** accept minutes or durations like `1h 30m`, up to 24 hours. **Focus 25** offers a five-minute break after each session and 15 minutes after the fourth. A ring beside the clock shows the time remaining, even with the dashboard closed. It changes to a pause symbol when paused and a bell when the timer finishes. Quitting OwlGlass clears the timer.
- **Reminders** lists incomplete items. Click a circle to complete one. Add to your default list from **Today** (includes overdue items), **Upcoming** (due tomorrow) or **All** (undated unless you enter a time).
- **Calendar** switches between week and month when you click the month name. Select a day, then click an event for details or to open it in Calendar. Enter `Lunch 13:00` for a one-hour event in your default calendar, or just a title for an all-day event.

## Keyboard shortcuts

| Default | Action |
| --- | --- |
| ⌘Tab or ⇧⌘Tab | Cycle through windows forward or backward. Release ⌘ to switch. |
| ⌥Space | Open or close the launcher. |
| ↑ or ↓ in the launcher | Select the previous or next result. |
| Return in the launcher | Switch, restore, open, run or copy as shown in the footer. |
| ⌘K in the launcher | Show actions for the selected result. |
| ⌘Return in the launcher | Reveal the selected file, folder or app in Finder. |
| Escape in the launcher | Clear the search and return to All. When the search is empty in All, close the launcher. |
| ⌃⌥← | Left Half |
| ⌃⌥→ | Right Half |
| ⌃⌥↑ | Fill Screen |
| ⌥1 through ⌥9 | Activate the corresponding taskbar item on the display under the pointer, counting pinned apps first. Repeat to cycle through a group. |
| ⌘M | Minimize the focused window in supported apps. |

In **Settings → Shortcuts**, click the binding for the launcher or a window position to record a new combination. Escape cancels and Delete clears it. You can disable the numbered shortcuts separately.

You can assign common Mac shortcuts if macOS makes them available. Your binding takes priority over an app’s usual command while OwlGlass is running. Assigning ⌘M also overrides OwlGlass’s default minimize shortcut.

**Fill Screen** uses the available area above the taskbar on the window’s own display and stays in the current Space. You can also drag a window to either side for a half, to a corner for a quarter, or to the top to fill. Release when the preview appears. The same layouts are in the window’s **Move & Resize** menu.

## Updating OwlGlass

OwlGlass checks GitHub for a new stable release every time it opens and once a day while it stays open. Click the notice above the taskbar to see how to update. The notice appears once per release. You can also find the update in the menu bar owl or check manually in **Settings → About**.

Choose **Quit OwlGlass** from the menu bar owl to restore the Dock before updating.

- If you installed with Homebrew, run `brew upgrade --cask owlglass` in Terminal.
- If you downloaded OwlGlass, [download the latest ZIP from GitHub](https://github.com/nadimkobeissi/owlglass/releases/latest), unzip it and replace **OwlGlass.app** in Applications.

## Permissions and privacy

OwlGlass requires permission to control all apps so it can track, switch and resize windows. This grants [broad control of your Mac](https://support.apple.com/en-us/149699). OwlGlass runs outside the App Sandbox.

In **System Settings → Privacy & Security**, open **System & App Protection Override**. Select OwlGlass or add it with **+**, choose **Override System Protections** and allow access to all apps. On macOS versions before 27.3, enable OwlGlass under **Accessibility**. Reopen OwlGlass after granting access. Without it, OwlGlass exits before hiding the Dock or taking over shortcuts. If OwlGlass detects that access has been revoked, it quits and restores the Dock.

### Optional access and data handling

- **Screen Recording** is optional. Thumbnails are off by default. When enabled, OwlGlass uses ScreenCaptureKit on demand for the hovered window or the visible page of the switcher. A quick ⌘Tab skips capture. Previews stay in memory.
- **Files and Folders** permissions are requested individually when you choose a folder in Search settings. Name searches use the local Spotlight index. A typed path checks the item directly. OwlGlass does not store search history or read document contents to match names.
- **Calendar and Reminders** use EventKit and ask for full access separately. Click **Connect Calendar** or **Connect Reminders** in the dashboard, or go to **Settings → Dashboard**. The dashboard gear also opens these controls, even for hidden cards. If you previously denied access, click **System Settings…** beside the service and enable full access for OwlGlass. You can use the date grid without granting access.
- **Playback** in Automatic mode uses a separate helper while the dashboard player is visible. It uses system Perl and the private MediaRemote framework, which can change with macOS updates. If system metadata is unavailable, OwlGlass tries already authorized players, then uses media keys with Accessibility. Selecting Music or Spotify directly can request **Automation** permission for the running player. Select **Off** to disable playback integration.
- **Update checks** request the latest public release from GitHub. OwlGlass compares versions on your Mac. To stop automatic requests, turn off **Check automatically** in **Settings → About**.
- **Local data** includes preferences, keyboard shortcuts, pinned application paths, favorite folder paths and the Dock recovery file. Window titles, focus order and preview images stay in memory. OwlGlass has no analytics.
- **Input handling** uses registered shortcuts and a session event tap for the optional ⌘Tab switcher. The tap checks shortcut keys, Command release and outside clicks. OwlGlass does not record typed text. The shortcut recorder listens locally while recording. A mouse event tap checks left-button clicks on standard minimize buttons when that feature is enabled. Drop targets let you raise a window without handing the file to OwlGlass.

## Dock and recovery

OwlGlass saves the Dock’s auto-hide, reveal delay and minimize-to-application preferences in `~/Library/Application Support/OwlGlass/Dock.plist`. A helper enables auto-hide, sets a long reveal delay and prevents separate minimized window tiles. The delay setting is undocumented. The Dock service keeps running so Spaces and Mission Control remain available.

The helper restores the settings on quit or if the app crashes. After a power loss or a forced stop of both processes, launch OwlGlass and quit it normally to finish recovery. Window positions you changed remain in place. If an app is still hidden, use **Hidden Apps** in the menu bar owl. **Show All Hidden Apps** also reveals apps you hid yourself.

## Limits

- macOS exposes a [read-only work area](https://developer.apple.com/documentation/appkit/nsscreen/visibleframe). OwlGlass adjusts window frames using Accessibility. Brief overlap during a drag is possible. Oversized windows, protected overlays and apps that refuse adjustments can still cover the bar.
- Space matching uses window geometry. Windows with identical bounds on different Spaces can be ambiguous. Hiding an app affects its windows across displays and Spaces.
- To avoid the Dock animation, OwlGlass hides an app’s last visible window by hiding the app. For an app with several windows, the others can briefly flicker during minimization. Custom controls, app menus and programmatic minimization may still use the system animation. Turn off **Use OwlGlass for minimize buttons and ⌘M** to leave those actions to the app.
