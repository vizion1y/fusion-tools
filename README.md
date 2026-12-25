# Fusion Tools by vizion1y - coded with Claude

Fuses, scripts and node defaults for Fusion.

Copy the files into the matching folder in your Fusion folder and restart Resolve:
- Windows: `%APPDATA%\Blackmagic Design\DaVinci Resolve\Support\Fusion\`
- Mac: `~/Library/Application Support/Blackmagic Design/DaVinci Resolve/Fusion/`
- Linux: `~/.local/share/DaVinciResolve/Fusion/`

## Fuses

### Text Jitter
Randomizes the characters, words or lines of a text: offset, rotation, pivot, shear and size, each with its own jitter amount.
Apply it with right-click on the Text field → **Modify With → Text Jitter**.

### Text Scramble Range
Scrambles the characters inside a range of a text, or everything outside it. Choose the character set, how many characters get scrambled, and whether spaces, punctuation and letter case stay as they are. Can re-roll over time.

### Retime Modifier
Keyframable speed control for TimeStretcher's Source Time (1 = normal, 2 = double, −1 = reverse, 0 = freeze), so you keep TimeStretcher's optical flow.
Apply it with right-click on Source Time → **Modify With → TimeSpeedModifier**.

### Time Stretcher Subframe
Retimes with subframe (fractional) source times.

## Scripts (Comp)

### Polyline Morph
Select two or more Polygons or sPolygons and run it. Creates a new shape that morphs through all of them in node order, even when they have different point counts.

### Recenter Polygon
Moves a polygon's center to the middle of the shape without moving the shape. Works on animated shapes too.

### Normalize Splines
Toggles the selected tools' animation curves to 0–1 in the Spline Editor, so curves with different ranges can be compared. Run it again to restore them before rendering.

### Text to Shape
Turns the selected Text+ or sText into editable shapes, one set of nodes per letter. The curves come straight from the font file, so nothing is traced. Fills, outlines, borders, character styling, kerning and transforms are converted too. Your text node stays as it is, and the shapes are frozen at the current frame.
Select a Text+ or sText and run **Workspace → Scripts → Comp → Text to Shape**. Long texts create many nodes and can take a minute.

Tested in DaVinci Resolve Studio 21.1.1 on Windows. It's also written for Mac and Linux, but hasn't been run on either yet. Known limits:
- Softness isn't converted, so soft shadows and glows get hard edges.
- Gradient and image fills become a solid color.
- Outlines with sharp corners can get longer spikes than in Text+ on pointed letters such as M, W and A.
- Dashes on borders can sit about a pixel off.
- See-through letter boxes with a lowered Alpha can look different where they overlap other parts. Lowering Opacity instead matches.

## Tether

Links nodes into groups, so you can animate them together. Alt+click a linked node to select its whole group with Combine Selected Tools switched on. Combine switches off again when you select something else.

- **Alt+L** in the node view links the selected nodes, or unlinks them if they're already one group.
- **Workspace → Scripts → Comp** has the same actions as Tether scripts, plus Clear All Links.
- `tetherclear()` in the Console clears every link in the comp. `tetherclear("selected")` clears only the selected nodes, and `tetherclear("project")` clears every comp in the project.

Tether needs its files from `Config`, `Scripts` (with `Comp` and `Tool`) and `Tether`, each copied into the matching folder:
- `Config/Tether.fu`
- `Scripts/tether.scriptlib` and `Scripts/tether-click.scriptlib`
- `Scripts/Comp/Tether - *.lua` (5 files) and `Scripts/Tool/Tether - Select Linked.lua`
- `Tether/TetherClick.ps1` and `Tether/TetherClick.cs`

On Windows, Alt+click works through a small PowerShell helper that starts and closes together with Resolve.

Tested in DaVinci Resolve Studio 21.1.1 on Windows. It's also written for Mac (Option instead of Alt) and Linux, but hasn't been run on either yet.

## Preset Buttons

Puts easing presets as buttons into Fusion's Spline panel. Check a curve in the panel's list and click a preset: it eases the selected keyframes, or the part at the playhead when none are selected.

- **Shift+click** applies the inverse easing, so Ease in becomes Ease out.
- **Plus** saves the curve of the selected keyframes as your own preset. Right-click your own presets to rename or remove them.
- **Drag** a preset to another place to rearrange them.
- **Swap or add preset files:** your presets are saved in `%APPDATA%\vizion1y-curvepresets\presets.json`. Replace that file, or put more preset files next to it (any name ending in `.json`). The buttons show the presets from all of them right away and leave out duplicates. Only `presets.json` is ever changed.
- `presetsoff()` in the Console (Lua) turns the buttons off until Resolve starts again, and `presetson()` brings them back right away.

Copy both files into `Scripts`: `preset_buttons.py` and `preset-buttons.scriptlib`. In Resolve, set **Preferences → System → General → External scripting using** to **Local**, then restart.

The buttons sit in the panel's list. To put them in the row below the curves instead of Fusion's own buttons, type `presetsrow()` in the Console (Lua). It switches right away and stays that way for the next starts; type it again to switch back. It changes `REPLACE_FUSION_ROW` at the top of `preset_buttons.py`, which you can also set by hand.

Windows and Resolve Studio only. It relies on undocumented parts of Fusion and has only been run in DaVinci Resolve Studio 21.1.1 on one PC, so save your work and try it in an empty project first, also after a Resolve update.

## Defaults

### PolylineMask_Polygon / sPolygon_sPolygon
Adds a **Recenter** button to every new Polygon and sPolygon node. Needs Recenter Polygon.

MIT license.
