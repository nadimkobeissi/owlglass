# OwlGlass QA report

Tested on macOS 27.3.1 with Xcode 27.1, Swift 6.4 and one 2560 × 1440 display. The installed release used the compact 46-point bar. The project targets macOS 26.

## Findings and changes

- **Restore Desktop**. Two separate test apps both disappeared even though [hide()](https://developer.apple.com/documentation/appkit/nsrunningapplication/hide%28%29) returned false. Filtering by that result discarded both restore targets. The replacement records visible running instances first, checks the observed state after each change, queues a second click during the transition, and retries an incomplete [unhide()](https://developer.apple.com/documentation/appkit/nsrunningapplication/unhide%28%29). Quitting normally restores the session. Previously hidden apps remain hidden.
- **Recovery**. The previous build discarded the affected list. Use **Hidden Apps** in the owl menu to recover individual apps or show every hidden app. The latter includes apps you hid yourself.
- **Reordering and pinning**. The old implementation restricted reordering to separate rows on macOS 27. The taskbar now accepts internal drags on macOS 26 and later. The same window keeps its pin through a title, focus or Space change. Only app pin URLs persist across launches. A pin overflow menu keeps additional pins reachable.
- **Refresh cost**. AX notifications narrow reads to affected windows. Unknown identities fall back to a full read. WindowServer scans filter by process. The UI can reuse task buttons when only geometry changes on one display. The launcher reuses its application index for 30 seconds.
- **Memory**. The baseline `leaks` sample reported 215 allocations totaling 21,584 bytes, mostly in a SwiftUI context-menu reference cycle. Main row menus are now created on demand with AppKit. Post-change process scans reported zero leaked bytes. These samples cover the exercised paths.

## Verification

OwlGlass 1.0.0 build 1 uses `com.nadimkobeissi.owlglass`. Upgrade checks verified that pinned app order, the compact layout, appearance and custom half-window shortcuts survived the change. The new helper reused the original Dock preferences and restored them on quit. The Accessibility placement check passed after relaunch. The login item points to the new app.

The source build was also tested in a clean directory with spaces in its path. With `DEVELOPMENT_TEAM` empty, the app built with an ad hoc signature and passed strict signature verification. The bundle contained the expected identifier, compiled app icon and an exact copy of the repository license. Regenerating the project with XcodeGen 2.49.1 yielded no changes.

The [About tab](About.png) was checked in light and dark appearances. All ten app icon representations have the expected dimensions and transparency. A separate local AppKit host checked global registration, recording, dispatch, clearing and resetting Fill Screen. The controls check exercised filling a focused window without an explicit window or display ID.

| Check | Result |
| --- | --- |
| Release build, strict signature verification, Swift 6 type-check with warnings as errors, Xcode Analyze | Passed |
| `make lint` | Passed |
| `make test` | 43 passed across nine suites |
| Thread Sanitizer and Address Sanitizer | 43 passed in each separate run |
| `make check-desktop` | 10 passed with two isolated AppKit processes. Includes quick double-click, empty catalog on restore, already hidden app, and quit. |
| `make check-drag` | 9 passed. Direct AppKit events sent to a test taskbar with sample windows and the production catalog. Includes cancellation, pin menus, mixed reordering, and unpinning. |
| `make check-controls` | 13 passed. Standard yellow button bounds, seven snap destinations, single and multi-window minimize and restore. |
| `make check-placement` | 8 passed. A separate process measured its actual final frames against the running release. Includes bottom-left resize, fill, repeated moves and elevated window levels. |

The controls and drag checks run production components in isolated test hosts. The placement check runs against the installed OwlGlass process. The sanitizer runs cover the automated suites.

## Performance

The workload created 12 ordinary AppKit windows and moved one of them 360 times over six seconds. Measurements cover the OwlGlass process alone. A local driver measured 1.90 CPU seconds before the refresh changes and 0.84, 0.75 and 0.66 afterward. The repeatable `make benchmark` check added a placement preflight. It measured 0.79 CPU seconds in the earlier QA pass and 1.36 seconds in the first run after the rename. These are local observations. Other desktop activity and hardware affect the result.

## Remaining coverage

Hardware testing used one display on macOS 27. Multiple and offset displays have geometry tests. Physical multi-monitor transitions, a macOS 26 machine, actual Finder file drags, opted-in ScreenCaptureKit thumbnails, login after reboot, and third-party apps with custom nonstandard minimize controls were not exercised end to end. Panel gestures and shortcut dispatch used synthetic events inside their test hosts.
