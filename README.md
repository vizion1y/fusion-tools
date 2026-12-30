# Fusion Tools

<sub>by vizion1y - coded with Claude</sub>

Fuses, scripts, menus and node defaults for Fusion.

## Download

| Tool | What it does | Download |
|---|---|---|
| [Text Jitter](#text-jitter) | Randomizes characters, words or lines of a text | [Text-Jitter.zip](https://github.com/vizion1y/fusion-tools/releases/download/downloads/Text-Jitter.zip) |
| [Text Scramble Range](#text-scramble-range) | Scrambles the characters in a range of a text | [Text-Scramble-Range.zip](https://github.com/vizion1y/fusion-tools/releases/download/downloads/Text-Scramble-Range.zip) |
| [Retime Modifier](#retime-modifier) | Keyframable speed for TimeStretcher | [Retime-Modifier.zip](https://github.com/vizion1y/fusion-tools/releases/download/downloads/Retime-Modifier.zip) |
| [Time Stretcher Subframe](#time-stretcher-subframe) | Retimes with fractional source times | [Time-Stretcher-Subframe.zip](https://github.com/vizion1y/fusion-tools/releases/download/downloads/Time-Stretcher-Subframe.zip) |
| [Overshoot Bounce](#overshoot-bounce) | Overshoot, bounce and anticipation on top of your keyframes | [Overshoot-Bounce.zip](https://github.com/vizion1y/fusion-tools/releases/download/downloads/Overshoot-Bounce.zip) |
| [Polyline Morph](#polyline-morph) | Morphs through several polygons | [Polyline-Morph.zip](https://github.com/vizion1y/fusion-tools/releases/download/downloads/Polyline-Morph.zip) |
| [Recenter Polygon](#recenter-polygon) | Centers a polygon without moving its shape | [Recenter-Polygon.zip](https://github.com/vizion1y/fusion-tools/releases/download/downloads/Recenter-Polygon.zip) |
| [Recenter button](#polylinemask_polygon--spolygon_spolygon) | Recenter Polygon as a button on every new polygon | [Recenter-Button.zip](https://github.com/vizion1y/fusion-tools/releases/download/downloads/Recenter-Button.zip) |
| [Normalize Splines](#normalize-splines) | Shows curves with different ranges on the same scale | [Normalize-Splines.zip](https://github.com/vizion1y/fusion-tools/releases/download/downloads/Normalize-Splines.zip) |
| [Text to Shape](#text-to-shape) | Turns Text+ and sText into editable shapes | [Text-to-Shape.zip](https://github.com/vizion1y/fusion-tools/releases/download/downloads/Text-to-Shape.zip) |
| [Tether](#tether) | Links nodes so you can select and animate them together | [Tether.zip](https://github.com/vizion1y/fusion-tools/releases/download/downloads/Tether.zip) |
| [Spline Presets](#spline-presets) | Easing presets in Fusion's Spline panel and on the Edit page (Windows, Resolve Studio, beta) | [Spline-Presets.zip](https://github.com/vizion1y/fusion-tools/releases/download/downloads/Spline-Presets.zip) |
| [Proxy Divider](#proxy-divider) | Pick how much Proxy and Auto Proxy lower the viewer resolution | [Proxy-Divider.zip](https://github.com/vizion1y/fusion-tools/releases/download/downloads/Proxy-Divider.zip) |
| [Fusion Live Save](#fusion-live-save) | Saves your Fusion changes by itself (Windows, Resolve Studio) | [Fusion-Live-Save.zip](https://github.com/vizion1y/fusion-tools/releases/download/downloads/Fusion-Live-Save.zip) |

Want everything? [Download all tools](https://github.com/vizion1y/fusion-tools/archive/refs/heads/main.zip).

## Install

1. Unzip the download.
2. Copy the folders inside it (such as `Scripts`, `Fuses` or `Config`) into your Fusion folder. If asked, merge them with the ones already there.
3. Restart Resolve.

Your Fusion folder:
- Windows: `%APPDATA%\Blackmagic Design\DaVinci Resolve\Support\Fusion\`
- Mac: `~/Library/Application Support/Blackmagic Design/DaVinci Resolve/Fusion/`
- Linux: `~/.local/share/DaVinciResolve/Fusion/`

## Fuses

### Text Jitter
Randomizes the characters, words or lines of a text: offset, rotation, pivot, shear and size, each with its own jitter amount.
Apply it with right-click on the Text field → **Text Jitter**.

### Text Scramble Range
Scrambles the characters inside a range of a text, or everything outside it. Choose the character set, how many characters get scrambled, and whether spaces, punctuation and letter case stay as they are. Can re-roll over time.

### Retime Modifier
Keyframable speed control for TimeStretcher's Source Time (1 = normal, 2 = double, −1 = reverse, 0 = freeze), so you keep TimeStretcher's optical flow.
Apply it with right-click on Source Time → **Modify With → TimeSpeedModifier**.

### Time Stretcher Subframe
Retimes with subframe (fractional) source times.

### Overshoot Bounce
A modifier that adds overshoot, bounce or anticipation (a small pull back before the move) on top of the keyframes a control already has. Your keyframes and their easing stay as they are, and you can keep editing them. When you remove the modifier, your own spline goes back on the control.
Apply it with right-click on a keyframed control → **Insert → Overshoot Bounce**. It works on number controls such as Size or Angle, and on positions such as Center, where the motion follows the path.

- **Add Effect** combines up to four effects in one modifier. You can also stack modifiers.
- **Finish on the Keyframe** is on by default, so the effect ends on your keyframe. Switch it off to let it swing on after the keyframe.
- **Invert** mirrors the effect in time, so it builds up at the first keyframe and the move then arrives normally at the second.
- With more than one move, checkboxes let you choose which moves get the effect.
- **Randomness** makes the moves differ from each other.
- The Inspector shows a picture of the finished curve, and so does the Spline editor.

It needs both files, `OvershootBounce.fuse` (numbers) and `OvershootBouncePoint.fuse` (positions). Before you delete them, remove the modifier from your comps. Otherwise Resolve can't find it when it opens those comps.

Tested in DaVinci Resolve Studio 21.1.1 on one Windows PC. Not tested yet:
- The free version of Resolve. It's written to work there too.
- Mac and Linux.
- Rendering from the Deliver page. Compare a short render with your preview first.
- Dragging a spline handle with the mouse and then removing the modifier. This was only checked with handles changed by a script, so look at your curve after removing it.

Known limits:
- On a control with an XY Path, the finished curve doesn't show in the Spline editor.
- On a path, the Modifiers tab also lists a helper with a name ending in Curve. It belongs to the modifier, so leave it there.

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

[Tether.zip](https://github.com/vizion1y/fusion-tools/releases/download/downloads/Tether.zip) has all of its files in the right folders. If you copy them by hand instead, it needs every one of these:
- `Config/Tether.fu`
- `Scripts/tether.scriptlib` and `Scripts/tether-click.scriptlib`
- `Scripts/Comp/Tether - *.lua` (5 files) and `Scripts/Tool/Tether - Select Linked.lua`
- `Tether/TetherClick.ps1` and `Tether/TetherClick.cs`

On Windows, Alt+click works through a small PowerShell helper that starts and closes together with Resolve.

Tested in DaVinci Resolve Studio 21.1.1 on Windows. It's also written for Mac (Option instead of Alt) and Linux, but hasn't been run on either yet.

## Spline Presets

Puts easing presets as buttons into Fusion's Spline panel and into the Keyframes panel of the Edit page. Both show the same presets.

**In Fusion:** open the Spline panel, check a curve in its list and click a preset. It eases the selected keyframes, or the part at the playhead when none are selected.

**On the Edit page:**
1. Open the Keyframes panel and click the curve view icon at its top left.
2. Click the icon with the four small curves in the panel's toolbar. The presets appear as a bar, and the same icon hides them again.
3. Click a preset. It changes the selected keyframes, or with none selected every visible curve at the playhead. One undo takes it all back.

For speed changes, turn on Retime Frame at the end of the panel's list, select its keyframes and click a preset. If it isn't in the list, choose Display All Parameters in the menu with the three dots.

**In both places:**

- **Shift+click** applies the inverse easing, so Ease in becomes Ease out.
- **Plus** saves the curve of the selected keyframes as your own preset. Right-click your own presets to rename or remove them.
- **Drag** a preset to another place to rearrange them.
- **Swap or add preset files:** your presets are saved in `%APPDATA%\vizion1y-curvepresets\presets.json`. Replace that file, or put more preset files next to it (any name ending in `.json`). The buttons show the presets from all of them right away and leave out duplicates. Only `presets.json` is ever changed.
- `presetsoff()` in the Console (Lua) turns the buttons off until Resolve starts again, and `presetson()` brings them back right away.

[Spline-Presets.zip](https://github.com/vizion1y/fusion-tools/releases/download/downloads/Spline-Presets.zip) has the two files it needs, `spline_presets.py` and `spline-presets.scriptlib`. Both go into `Scripts`. In Resolve, set **Preferences → System → General → External scripting using** to **Local**, then restart.

This was called Preset Buttons before. If you have that version, close Resolve and delete `preset_buttons.py` and `preset-buttons.scriptlib` from `Scripts`. Your saved presets stay.

In Fusion, the buttons sit [in the panel's list](https://github.com/user-attachments/assets/2ad5e261-42dc-4d5d-af56-c5aa4edeaea4). To put them [in the row below the curves](https://github.com/user-attachments/assets/f3081a2c-338e-4934-b996-866f2179310b) instead of Fusion's own buttons, type `presetsrow()` in the Console (Lua). Time and Value stay where they are. It switches right away and stays that way for the next starts; type it again to switch back. It changes `REPLACE_FUSION_ROW` at the top of `spline_presets.py`, which you can also set by hand.

The icon with the four small curves at the left end of that row hides the presets and brings them back, wherever they sit.

This is a beta for Windows and Resolve Studio. It relies on undocumented parts of Resolve and has only been run on one PC: the Fusion buttons in 21.1.1 and 21.2.2, the Edit page part in 21.2.2. In other versions, the first click on the Edit page only tells you that it isn't tested there, and the next one tries it. Save your work and try it in an empty project first.

Known limits on the Edit page:
- Position or Center values that Resolve doesn't show as a curve can't be set.
- If you clicked a title's curve in Fusion's own Spline panel, it can keep an old handle. The bar then undoes its change and tells you. Reopening the project helps.

## Proxy Divider

Lets you pick how much Proxy and Auto Proxy lower the viewer resolution, like the Prx and APrx buttons in Fusion Studio. Right-click the playback bar on the Fusion page: **Proxy** and **Auto Proxy** become submenus with **On** and the dividers from 1 to 30.

- Picking a divider switches that proxy on. A divider of 1 switches it off.
- Proxy works all the time, Auto Proxy only while you're changing something. Each has its own divider.
- The dividers belong to the open comp, so pick them again in other comps.

It's one file, `Proxy Divider.fu`, and it goes into `Config`. When you delete it and restart Resolve, Fusion's own entries are back.

Tested in DaVinci Resolve Studio 21.1.1 on Windows, with Resolve in English. Not tested yet:
- The free version of Resolve, Mac and Linux.
- Resolve in other languages. It finds the two entries by their English names, so the submenus may not show up there.

## Fusion Live Save

Saves your Fusion changes by itself. Resolve's own Live Save stores what you do on the timeline right away, but doesn't notice changes on the Fusion page. This wakes it up about 3 seconds after you stop working in Fusion, and Live Save then stores your comp too, without a window.

- It doesn't start a save while you hold a mouse button, during playback or renders, or while a dialog is open.
- After each save it checks that Resolve really stored the comp. If not, it quietly tries again. Only when that keeps failing for 5 minutes does a line at the top of Resolve ask you to press Ctrl+S.
- `livesaveoff()` in the Console (Lua) turns it off until Resolve starts again, and `livesaveon()` brings it back right away.
- To wake up Live Save it writes a small hidden label into the timeline's third-party metadata. It's always the same one, and it doesn't show up in your undo list or markers.
- It only notices that you clicked or pressed a key in Resolve, not which key. What it saved is listed in `%TEMP%\fusion-live-save.log`.

[Fusion-Live-Save.zip](https://github.com/vizion1y/fusion-tools/releases/download/downloads/Fusion-Live-Save.zip) has the two files it needs, `fusion_live_save.py` and `fusion-live-save.scriptlib`. Both go into `Scripts`. In Resolve, set **Preferences → System → General → External scripting using** to **Local** and leave Live Save on (**Preferences → User → Project Save and Load**), then restart.

It needs Windows and Resolve Studio: it relies on Windows to see when you pause, and the free version doesn't let outside programs connect. A new project has to be saved once by hand first, so it has a name.

Tested in DaVinci Resolve Studio 21.1.1 on one PC. Keep Resolve's project backups on, and try it in an empty project first.

## Defaults

### PolylineMask_Polygon / sPolygon_sPolygon
Adds a **Recenter** button to every new Polygon and sPolygon node. [Recenter-Button.zip](https://github.com/vizion1y/fusion-tools/releases/download/downloads/Recenter-Button.zip) includes the Recenter Polygon script it needs. It replaces your own default for these two nodes, if you saved one.

MIT license.
