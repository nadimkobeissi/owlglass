# OwlGlass QA report

Tested on macOS 27.3.1 with Xcode 27.1, Swift 6.4 and one 2560 × 1440 display. The installed release used the compact 46-point bar. The project targets macOS 26.

## Findings and changes

- **Reversing a restore**. A double click during Restore Windows could leave both test apps visible. The second click tried to hide apps from a catalog that was still empty. OwlGlass now reuses the running instances from the completed restore. Both directions of the double click have regression checks.
- **Repeated moves**. When an app overwrote a placement between the Accessibility write and read-back, OwlGlass could shorten a 240-point window to 202 points. The fallback now checks whether the window position is locked before shrinking it in place. A window that still overlaps the bar gets one delayed verification.
- **Minimize controls**. The hit target now follows the window after an automatic placement correction. Disabling minimize interception skips the separate button bounds query. When two windows in one app share the same button bounds, AppKit handles the click.
- **Playback**. Missing titles clear stale controls. A malformed or oversized line is discarded through the next newline so later updates still reach the dashboard. Unusable artwork and invalid durations no longer prevent ordinary transport controls from working.
- **Launcher and website**. Keyboard navigation reuses the current search until its inputs change. The demo clock stops when hidden and refreshes the calendar at midnight. A headless Chromium check exercised seven widths from 320 to 1440 pixels, keyboard search, window activation, the setup dialog and appearance switching. A simulated clock crossed New Year's Eve and checked timer cancellation on narrow and hidden pages.
- **Restore Desktop**. Two separate test apps both disappeared even though [hide()](https://developer.apple.com/documentation/appkit/nsrunningapplication/hide%28%29) returned false. Filtering by that result discarded both restore targets. The replacement records visible running instances first, checks the observed state after each change, queues a second click during the transition, and retries an incomplete [unhide()](https://developer.apple.com/documentation/appkit/nsrunningapplication/unhide%28%29). Quitting normally restores the session. Previously hidden apps remain hidden.
- **Recovery**. The previous build discarded the affected list. Use **Hidden Apps** in the owl menu to recover individual apps or show every hidden app. The latter includes apps you hid yourself.
- **Reordering and pinning**. The old implementation restricted reordering to separate rows on macOS 27. The taskbar now accepts internal drags on macOS 26 and later. The same window keeps its pin through a title, focus or Space change. Only app pin URLs persist across launches. A pin overflow menu keeps additional pins reachable.
- **Refresh cost**. AX notifications narrow reads to affected windows. Unknown identities fall back to a full read. WindowServer scans filter by process. The UI can reuse task buttons when only geometry changes on one display. The launcher reuses its application index for 30 seconds.
- **Memory**. The baseline `leaks` sample reported 215 allocations totaling 21,584 bytes, mostly in a SwiftUI context-menu reference cycle. Main row menus are now created on demand with AppKit. Post-change process scans reported zero leaked bytes. These samples cover the exercised paths.

## Verification

OwlGlass 1.0.0 build 1 uses `com.nadimkobeissi.owlglass`. Upgrade checks verified that pinned app order, the compact layout, appearance and custom half-window shortcuts survived the change. The new helper reused the original Dock preferences and restored them on quit. The Accessibility placement check passed after relaunch. The login item points to the new app.

The source build was also tested in a clean directory with spaces in its path. With `DEVELOPMENT_TEAM` empty, the app built with an ad hoc signature and passed strict signature verification. The bundle contained the expected identifier, compiled app icon and an exact copy of the repository license. Regenerating the project with XcodeGen 2.49.1 yielded no changes.

The [About tab](About.png) was checked in light and dark appearances. All ten app icon representations have the expected dimensions and transparency. A separate local AppKit host checked global registration, recording, dispatch, clearing and resetting Fill Screen. The controls check exercised filling a focused window without an explicit window or display ID.

The clock dashboard was checked with sample events, reminders and playback in light and dark appearances. The AppKit host exercised the clock button, Focus 25, month expansion, settings, Escape and switching to the launcher. A local Apple event responder verified Music property reads, artwork, play/pause, previous, next and seeking. Live system playback checks were read-only. Three dashboard openings started one helper each. Closing the dashboard or switching to the launcher stopped it each time. Calendar and Reminders writes, real player commands and system permission dialogs still need end-to-end testing.

| Check | Result |
| --- | --- |
| Release build, strict signature verification, Swift 6 type-check with warnings as errors, Xcode Analyze | Passed |
| `make lint` | Passed |
| `make test` | 61 passed across 12 suites |
| Thread Sanitizer and Address Sanitizer | 61 passed in each separate run |
| `make check-desktop` | 13 passed with two isolated AppKit processes. Includes quick double-click in both directions, empty catalog on restore, already hidden app, and quit. |
| `make check-drag` | 12 passed. Direct AppKit events exercise pin menus, mixed reordering, cancellation and unpinning. Popup checks cover rounded clipping, immediate resize reversal and moving the panel during a resize. |
| `make check-controls` | 17 passed. Includes button bounds before and after placement, disabling hit testing, targeted AX reads, discovery of new windows, seven snap destinations, single and multi-window minimize and restore. |
| `make check-placement` | 11 passed. A separate process measured its actual final frames against the running release. Includes bottom-left resize, fill, elevated window levels and three bursts of rapid moves. |

The controls and drag checks run production components in isolated test hosts. The placement check runs against the signed OwlGlass process in `dist`. The sanitizer runs cover the automated suites.

The original ad hoc build and a signed copy in a temporary directory lacked Accessibility access. The signed release at its usual path retained access and passed all 11 placement checks. Each switch closed the previous Dock session and preserved its recovery settings. An additional stress test moved one window every 3 to 6 ms in short bursts. It reproduced the height loss in 7 of 24 trials before the fix. Both runs of 24 trials passed afterward.

A separate layout sweep checked 2,314,368 combinations of width, density, title visibility, clock visibility, permission state, pin count and window count. At widths from 320 to 7680 points, the measured controls fit, overflow indicators agreed with the hidden counts and visible tasks retained at least one button's width.

## Performance

Window tracking now relies on Accessibility notifications, a check after drags and a five-second reconciliation for apps that miss notifications. A silent programmatic move may wait until that reconciliation. Ordinary clicks and an idle pointer no longer trigger repeated WindowServer queries. Known move, resize and title notifications reuse existing window references. A change to window membership or focus still triggers a full read.

An instrumented AppKit host restricted the catalog to its own 12 windows. It counted calls to WindowServer with external mouse and workspace events excluded. During 15.8 seconds idle, scans fell from 25 to 3. The host still completed three full Accessibility reads. During two six-second runs with 360 synthetic movement notifications each, scans fell from 11 and 10 to one per run. These counters measure work performed. They do not measure battery life.

Title-only changes wait up to 200 ms for other updates. A move, resize or focus change promotes the batch to the normal 32 ms window. In the isolated host, 120 title changes over two seconds produced ten reads and delivered the final title. A subsequent move during a pending title change reached the window list in 54 ms, including the publication delay.

Both live benchmarks created 12 ordinary AppKit windows. After a placement check, one window received 360 updates over six seconds. The driver read CPU time for the signed OwlGlass process alone. All measurements below are CPU seconds.

| Workload | Before | Final release |
| --- | --- | --- |
| `make benchmark` moves | 0.93, 1.00, 0.28, 0.34, 0.25 | 0.23, 0.22, 0.59 |
| `make benchmark-titles` title changes | 2.09, 2.18, 2.06 | 0.41, 0.40, 0.44 |

Movement was measured against the release at the start of this pass. The title test was introduced during profiling and compares against the build immediately before title batching. Median CPU time for that workload fell from 2.09 to 0.41 seconds. Movement results varied with other desktop activity, so they do not establish a hardware-independent speedup.

With the benchmark driver closed, the running app used 1.83 CPU seconds across eight five-second samples on the live desktop. Two application activations occurred during that interval. The readings include other apps' window notifications and taskbar redraws. Direct power measurements would require a separate hardware test.

## Remaining coverage

Hardware testing used one display on macOS 27. Multiple and offset displays have geometry tests. Physical multi-monitor transitions, a macOS 26 machine, actual Finder file drags, opted-in ScreenCaptureKit thumbnails, login after reboot, and third-party apps with custom nonstandard minimize controls were not exercised end to end. Panel gestures and shortcut dispatch used synthetic events inside their test hosts.
