# Fusion Tools by vizion1y

Fuses, scripts and node defaults for Fusion in DaVinci Resolve.

The folders in this repo mirror Fusion's own folder structure, so installing is just copying files into the matching folder.

**Fusion folder**
- Windows: `%APPDATA%\Blackmagic Design\DaVinci Resolve\Support\Fusion\`
- macOS: `~/Library/Application Support/Blackmagic Design/DaVinci Resolve/Fusion/`

Restart Resolve after copying.

---

## Fuses → `Fuses/`

### Text Jitter
Text modifier that jitters characters, words or lines (offset, rotation, pivot, shear, size) and bakes the result into Character Level Styling.
Setup: `Text+` → `Character Level Styling` → put Text Jitter on the CLS **Text** field. With Auto Bake on (default), every change is baked right away. Turn it off to bake manually with **Bake Changes**.

### Text Scramble Range
Text modifier that scrambles the characters inside a selectable range (or outside it with **Invert Range**). Options: amount, character sets (incl. custom), keep spaces/punctuation, match case, animate with hold frames, seed.

### Retime Modifier
Number modifier (`TimeSpeedModifier`) that turns a **Speed** value into a running frame number: it adds up the speed of every frame since the comp start. Put it on a Time Stretcher's Source Time to animate playback speed instead of the source frame.

### Time Streche Subframe
Shows up as **Subframe Time Stretcher**. Works like Time Stretcher but requests fractional (subframe) source times instead of rounding them.

## Scripts → `Scripts/Comp/`
Run from **Workspace → Scripts → Comp** in the Fusion page.

### Polyline Morph
Select any number of Polygon masks or sPolygons (all the same type). Creates `<FirstShape>_Morph`, which morphs through all of them in node order, even when they have different point counts. Settings at the top of the script: seconds per shape, ease, `exact`/`resample` mode, auto align.

### Recenter Polygon
Select Polygon masks or sPolygons and run. Moves each shape's Center to the middle of the shape and shifts the points the other way, so nothing moves on screen. Works with animated shapes and animated Center. Settings: `bbox` or `centroid` as the middle.

### Normalize Splines
Toggles the animation curves of the selected tools to 0–1 in the Spline Editor (like *Normalize* in After Effects). Run again to restore; with nothing selected, it restores all. While normalized, the comp renders wrong values, so always restore before rendering.

## Defaults → `Defaults/`
`PolylineMask_Polygon.setting` and `sPolygon_sPolygon.setting` add a **Recenter** button to the controls of every new Polygon and sPolygon node.

⚠️ These need **Recenter Polygon.lua** in `Scripts/Comp/`, so install them together.
⚠️ If you already have your own defaults for these nodes, this replaces them.

---

Coded with Claude. MIT license: use, change and share freely, credit appreciated.
