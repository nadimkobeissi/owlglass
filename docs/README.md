# OwlGlass website

Open `index.html` in a browser or serve this directory as a static site. All scripts and artwork are local, fonts come from the system, and there is no build step.

**Get OwlGlass** shows the [Homebrew installation instructions](../README.md#install). The copy button copies `brew install --cask nadimkobeissi/owlglass/owlglass` as one line. If the browser blocks clipboard access, the demo selects the command instead.

## Search and link previews

GitHub Pages serves [OwlGlass](https://nadimkobeissi.github.io/owlglass/) under `/owlglass/`. If the site moves, update the absolute URLs in `index.html` and `sitemap.xml` together. Crawlers read `robots.txt` at the host root, so the page sets its preview policy in the HTML.

Open Graph, X and the app’s JSON-LD share [a 1200 × 630 PNG](assets/owlglass-taskbar.png) rendered from the light desktop demo. If you replace it, check the image dimensions and alt text in `index.html`. The demo panels use `data-nosnippet` to keep sample content out of search snippets.

## Desktop demo

Choose **Try it live** or click a floating window to open the desktop. Use the taskbar or a numbered shortcut to switch windows. For example, ⌥1 and ⌥4 take you to different Finder windows.

| Shortcut | Window | Example |
| --- | --- | --- |
| ⌥1 | Finder | Posters shows three concert posters in icon view |
| ⌥2 | Safari | Orbit Studio displays an interactive trefoil knot |
| ⌥3 | Messages | Maya has tickets for tonight’s concert |
| ⌥4 | Finder | Downloads shows the tickets and a copy of the Orbit poster in list view |
| ⌥5 | Blender | `Knot.blend` shows the mesh |
| ⌥6 | Zed | `knot.ts` defines the curve |

Drag a title bar to the top to fill the desktop. On wider screens, use the sides for halves or corners for quarters. The toolbar and ⌃⌥←, ⌃⌥→ and ⌃⌥↑ also arrange the active window. Click an active task to minimize it and click again to restore it. **Show desktop** hides and restores the windows together.

Drag either 3D model to rotate it. With the model focused, use the arrow keys to rotate and Home to reset. Escape closes an open panel, then exits the demo. Browser and system shortcuts can take precedence.

## Launcher and dashboard

Click the owl or press ⌥Space. Try `Finder` to see one app and two windows. Try `Orbit` to find the website and compare two copies of `Orbit.pdf`. **Folder Access…** filters only the sample files. Try `84 ÷ 3` and press Return to copy the answer, or `2048×2048` to see a calculation alongside a matching image.

The clock and the in-page dashboard share the same sample calendar, reminders and timer. On narrow screens the dashboard is available below the launcher. Playback and timer alerts are silent. All changes stay in this tab until reload. The demos never open local files, run the illustrated commands, connect to a player or request macOS permissions.

## Artwork and implementation

- Taskbar buttons and entries in `#thumbnails` share a unique `data-window` key. The launcher groups application results by `data-app`. Keep window keys distinct when adding multiple windows for an app.
- `windows.css` sizes each illustration for its desktop window and hover preview. `trefoil.js` sweeps a tube along the curve shown in Zed and shades it with WebGL 2. It draws on demand when a model opens, rotates or resizes.
- `assets/trefoil.webp` and `assets/mesh.webp` are static renders of the same model for previews and browsers without WebGL 2. The page respects reduced motion.
- `assets/waves-light.webp` and `assets/waves-dark.webp` are matching 2400 × 1500 wallpapers drawn with layered cubic Bézier curves. The player artwork uses CSS gradients.
- `assets/echo.svg`, `assets/orbit.svg` and `assets/fold.svg` are original vector illustrations for the posters in Finder.
- `assets/owlglass.webp`, `assets/favicon.png` and `assets/apple-touch-icon.png` come from the project’s app icon set. `assets/apps/` contains small WebP versions of the Mac app icons for Finder, Safari, Messages, Blender and Zed.
