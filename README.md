# Fusion Tools by vizion1y

Fuses, scripts and node defaults for Fusion in DaVinci Resolve.

Copy the files into the matching folder in
`%APPDATA%\Blackmagic Design\DaVinci Resolve\Support\Fusion\` and restart Resolve.

## Fuses

### Text Jitter
Randomizes the characters, words or lines of a text: offset, rotation, pivot, shear and size, each with its own jitter amount.
Apply it with right-click on the Text field → **Modify With → Text Jitter**.

### Text Scramble Range
Scrambles the characters inside a range of a text, or everything outside it. Choose the character set, how many characters get scrambled, and whether spaces, punctuation and letter case stay as they are. Can re-roll over time.

### Retime Modifier
Keyframable speed control for TimeStretcher's Source Time (1 = normal, 2 = double, −1 = reverse, 0 = freeze), so you keep TimeStretcher's optical flow.
Apply it with right-click on Source Time → **Modify With → TimeSpeedModifier**.

### Time Streche Subframe
Retimes with subframe (fractional) source times.

## Scripts (Comp)

### Polyline Morph
Select two or more Polygons or sPolygons and run it. Creates a new shape that morphs through all of them in node order, even when they have different point counts.

### Recenter Polygon
Moves a polygon's center to the middle of the shape without moving the shape. Works on animated shapes too.

### Normalize Splines
Toggles the selected tools' animation curves to 0–1 in the Spline Editor, so curves with different ranges can be compared. Run it again to restore them before rendering.

## Defaults

### PolylineMask_Polygon / sPolygon_sPolygon
Adds a **Recenter** button to every new Polygon and sPolygon node. Needs Recenter Polygon.

MIT license.
