# OwlGlass user guide

[Install OwlGlass](../README.md#install) · [Shortcuts](#keyboard-shortcuts) · [Permissions](#permissions-and-privacy) · [Dock recovery](#dock-and-recovery)

OwlGlass sits flush with the bottom of each enabled display. Each window gets a button with its app icon and title. An underline marks the active window. A short dash marks a minimized window or hidden app. When space runs out, OwlGlass groups windows from the same app.

## Using the taskbar

| To | Do this |
| --- | --- |
| Switch or minimize | Click a window to bring it forward. Click the active window again to minimize it. Right-click for window controls. |
| Reorder | Drag a window or group left or right. Release outside the bar to cancel. |
| Pin one window | Drag it onto the owl or into the pin area. Its window badge stays until you unpin it, close the window, or quit OwlGlass. |
| Pin an app | Hold Option while dragging it into the pin area, drag a whole group there, or click the pin beside a search result. App pins persist across launches. |
| Unpin | Drag the pin back to the window row or use its context menu. |
| Find a grouped window | Click the numbered button to pick a window. Extra items are in the overflow menu. You can turn grouping off in Settings. |
| Drop a file into a window | Hold the file over a button for about half a second. Move into the raised window before releasing. For groups, hover over the desired window in the list. |
| Show or restore the desktop | Click the narrow strip at the far right. Click again to restore the apps OwlGlass hid. Apps you had already hidden stay hidden. |
| Open the dashboard | Click the clock. Click it again or press Escape to close. |

## Launcher

Matching apps appear first, followed by open windows, folders and files. OwlGlass uses Spotlight to find folders and files by name. Each result shows its parent folder so you can distinguish items with the same name. Return opens a folder in Finder or a file in its default app. Broad searches show up to 100 folders and 100 files. Add more of the name to narrow the results.

If files are missing, click **Folder Access…** in the launcher or open **Settings → Search**. Click **Allow Access…** beside Documents, Desktop or Downloads and approve the macOS prompt if it appears. Search again to see matches from that folder. If you already declined, use **Open Files & Folders Settings…** to change your choice for OwlGlass. Locations excluded from Spotlight are unavailable.

Enter an expression like `(18 + 7) * 4` or `15% * 80` for an instant answer. Press Return or click the result to copy it. A number on its own still works as a search.

To change or clear **⌥Space**, go to **Settings → Shortcuts → Open Launcher**. If another app already uses that combination, you can still open the launcher with the owl.

## Clock dashboard

The greeting uses the first name on your Mac account. Click the gear to change it, select a player or hide individual sections.

- **CPU usage and memory pressure** shows how busy your Mac’s CPU cores are overall and whether macOS reports Normal, Warning or Critical memory pressure. The readings update only while the section is visible, about every two seconds or every four seconds in Low Power Mode.
- **Now Playing** follows the system player in Automatic mode. Use the player menu to select Music or Spotify directly. Drag the progress slider to seek when the player reports a duration.
- **Timers** accept minutes or a duration like `1h 30m`, up to 24 hours. **Focus 25** offers a five-minute break after each focus session and a 15-minute break after the fourth. Start each next session when you’re ready. Timers keep running with the dashboard closed. A chime and a bell on the clock signal the end. Quitting OwlGlass clears the timer.
- **Reminders** shows incomplete items. Today includes overdue reminders. Click a circle to complete an item. New reminders go to your default list. Today sets the due date to today and Upcoming sets it to tomorrow. All leaves the date blank unless you include a time, which sets it for today.
- **Calendar** opens on today. Click the month name to switch between week and month views. OwlGlass remembers your choice. Dots show up to three calendars on each day, using their colors from Apple Calendar. Pick a day, then click an event for its full time, location, notes and link. Choose **Open in Calendar** to view the event in Apple Calendar. The schedule updates while the dashboard is open. Click the circular arrow to refresh it manually.

To add an event on the selected day, enter `Lunch 13:00` and press Return. OwlGlass creates a one-hour event in your default calendar. Enter just a title for an all-day event.

## Keyboard shortcuts

| Default | Action |
| --- | --- |
| ⌥Space | Open or close the launcher. |
| ⌃⌥← | Left Half |
| ⌃⌥→ | Right Half |
| ⌃⌥↑ | Fill Screen |
| ⌥1 through ⌥9 | Activate the corresponding taskbar item on the display under the pointer, counting pinned apps first. Repeat to cycle through a group. |
| ⌘M | Minimize the focused window in supported apps. |

In **Settings → Shortcuts**, click the binding for the launcher or a window position to record a new combination. Escape cancels and Delete clears it. You can disable the numbered shortcuts separately.

You can assign common Mac shortcuts if macOS makes them available. Your binding takes priority over an app’s usual command while OwlGlass is running. Assigning ⌘M also overrides OwlGlass’s default minimize shortcut.

**Fill Screen** uses the available area above the taskbar on the window’s own display and stays in the current Space. You can also drag a window to either side for a half, to a corner for a quarter, or to the top to fill. Release when the preview appears. The same layouts are in the window’s **Move & Resize** menu.

## Permissions and privacy

- **Accessibility** lets OwlGlass track, move, resize and control individual windows. Without it, you get one button per running app and windows can extend behind the bar. OwlGlass runs outside the App Sandbox.
- **Screen Recording** is optional. Hover thumbnails are off by default. When enabled, OwlGlass uses ScreenCaptureKit for a single preview and falls back to text if it can’t identify the window.
- **Files and Folders** permissions are requested individually when you choose a folder in Search settings. Launcher searches use the local Spotlight index. OwlGlass does not store search history or read document contents to match names.
- **Calendar and Reminders** use EventKit and ask for full access separately. Click **Connect Calendar** or **Connect Reminders** in the dashboard, or go to **Settings → General → Dashboard access**. The dashboard gear also opens these controls, even for hidden sections. If you previously denied access, click **System Settings…** beside the service and enable full access for OwlGlass. You can use the date grid without granting access.
- **Playback** in Automatic mode uses a separate helper while the dashboard player is visible. It uses system Perl and the private MediaRemote framework, which can change with macOS updates. If system metadata is unavailable, OwlGlass tries already authorized players, then uses media keys with Accessibility. Selecting Music or Spotify directly can request **Automation** permission for the running player. Select **Off** to disable playback integration.
- **Local data** includes preferences, keyboard shortcuts, pinned application paths and the Dock recovery file. Window titles and preview images stay in memory. OwlGlass has no analytics or network service.
- **Input handling** uses registered shortcuts. The shortcut recorder listens locally while recording. A mouse event tap checks left-button clicks on standard minimize buttons when that feature is enabled. Drop targets let you raise a window without handing the file to OwlGlass.

## Dock and recovery

OwlGlass saves the Dock’s auto-hide, reveal delay and minimize-to-application preferences in `~/Library/Application Support/OwlGlass/Dock.plist`. A helper enables auto-hide, sets a long reveal delay and prevents separate minimized window tiles. The delay setting is undocumented. The Dock service keeps running so Spaces and Mission Control remain available.

The helper restores the settings on quit or if the app crashes. After a power loss or a forced stop of both processes, launch OwlGlass and quit it normally to finish recovery. Window positions you changed remain in place. If an app is still hidden, use **Hidden Apps** in the menu bar owl. **Show All Hidden Apps** also reveals apps you hid yourself.

## Limits

- macOS exposes a [read-only work area](https://developer.apple.com/documentation/appkit/nsscreen/visibleframe). OwlGlass adjusts window frames using Accessibility. Brief overlap during a drag is possible. Full-screen windows, oversized windows, protected overlays and apps that refuse adjustments can still cover the bar.
- Space matching uses window geometry. Windows with identical bounds on different Spaces can be ambiguous. Hiding an app affects its windows across displays and Spaces.
- To avoid the Dock animation, OwlGlass hides an app’s last visible window by hiding the app. For an app with several windows, the others can briefly flicker during minimization. Custom controls, app menus and programmatic minimization may still use the system animation. Turn off **Use OwlGlass for minimize buttons and ⌘M** to leave those actions to the app.
