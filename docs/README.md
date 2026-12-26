# OwlGlass website

Open `index.html` in a browser or serve this directory as a static site. All fonts are system fonts and all images are local. No build step is required.

The **Get OwlGlass** button opens build instructions. The fallback link, installation sheet, and FAQ point to the GitHub project listed in the app’s README.

## Interactive examples

The taskbar shows fictional windows and the visitor’s local time. Choose Large, Regular, Compact or Mini to compare sizes. The website scales the preview to fit the viewport. The FAQ lists the Mac app’s actual heights in points.

Click the clock or scroll to **Your day in the taskbar** to try the dashboard. Both views share one panel so a timer keeps running when the popup closes. On narrow screens the dashboard is available in the page even when the clock is hidden.

`dashboard.js` uses fictional tracks, events and reminders. Playback and timer alerts are silent. Changes stay in memory until the page reloads. The demo never connects to a player, requests macOS permissions or writes to Calendar or Reminders.

## Artwork

- `assets/owlglass.webp` and `assets/favicon.png` come from the app’s icon set.
- `assets/apps/` contains small versions of the macOS app icons shown in the taskbar demo.
- `assets/dawn.webp` and `assets/night.webp` are 1672 × 941 wallpapers created with the built-in image generation tool and encoded as WebP. The night image uses the dawn image as its reference.

<details>
<summary>Dawn wallpaper prompt</summary>

Create a stunning original 16:9 widescreen 4K macOS-style desktop wallpaper. Landscape art ONLY. A vast still glacial alpine lake in the blue hour just before sunrise, looking down the lake through layers of monumental Sierra Nevada mountain peaks. The composition is very graphic, beautifully restrained, very spacious. Sky fills the upper 60 percent of the image, an almost perfectly clean smooth gradient from luminous powder sky blue at the top to very pale icy blue and pearl, a delicate band of soft blush pink and warm apricot light at the horizon. Only a few tiny soft streaks of wispy pink clouds at the far sides. Keep the entire upper middle very bright, airy and empty. There are striking jagged mountain peaks rising from the lower left and right edges, sweeping diagonally down towards a low, wide open vista and luminous misty distant peaks in the middle. Highest point of the mountains starts about halfway down the frame at the sides, all middle peaks are below the lower third line. Pale coral-pink alpenglow grazing the craggy snow-flecked granite high points, gorgeous blue-violet shadows. Layers of closer overlapping ridges descend into the water with dark ultramarine and deep midnight blue silhouettes and subtle texture of pine forests on the lower slopes. The bottom quarter is calm rich blue water with soft rippled reflections of the mountains and a hint of peach light down the middle. Art directed high-end nature photography with the color grading, bold iconic shapes, clarity and quiet magic of an Apple retina wallpaper, amazingly crisp natural detail, luminous, serene, a little dreamlike. Asymmetric and elegant. No text, no graphics, no interface, no logos, no people, no boats, no buildings, no visible sun, no framing trees, no foreground rocks, no stars. Edge-to-edge landscape wallpaper.

</details>

<details>
<summary>Night wallpaper prompt</summary>

Create the matching NIGHT version of this original 16:9 Mac desktop wallpaper, at the same aspect ratio and crop. Change ONLY time of day and lighting from dawn to a magical clear moonless alpine night. Keep the exact mountain ridgelines, peak positions, lake, and framing IDENTICAL for a seamless crossfade. Sky is deep, dark midnight navy blue at the top smoothly becoming saturated rich cobalt and luminous periwinkle towards the horizon, with just a slim trace of dusty violet and rosy afterglow behind the most distant peaks. Many delicate tiny pinprick scattered realistic stars, mostly at the top and off to the sides. Keep central sky dark and very simple and uncluttered for contrast. Silver-blue moonlight on the granite and snow, layers of shadowy blue ridges, deep midnight blue forests. Gorgeous dark sapphire lake at bottom with shimmering indigo reflections. Like the night version of a premium macOS dynamic desktop, crisp, restrained and natural. No moon, no milky way band, no shooting stars or star trails, no text, no graphics, no interface, no people, no lights or buildings. Full bleed landscape only.

</details>
