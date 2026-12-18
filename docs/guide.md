# Cubelyze guide

Everything the app does, section by section. Start with the [README](../README.md) to install it.

## Import

Click **Import…** (⌘O), choose one or more `.mov` or `.mp4`
files, or drop video files onto the library. A single import opens it for review;
multiple imports stay in the library, grouped by recording day. Cubelyze uses
video creation metadata when available, then the file creation date, then the
import date. Importing the same file path again opens its existing solve. Choose
a video with a macOS-supported codec. A solve opens paused at its saved playhead.

## Library

One toolbar row holds search (name, scramble, or method), status filters
(All / Unreviewed / In progress / Complete / Missing), library totals (count,
completed, best, mean), **Split Recording…** and **Import…**. Each row shows a thumbnail, recording
time and method, a phase-split bar drawn to a shared time scale so solves can be
compared at a glance, tagged-case progress (e.g. `4/6`), event count, status
and final time. Right-click a row to open it, show its video in Finder, relink
a moved video, or **Remove from Library…** (deletes only the analysis; the video
file is kept).

Switch the toolbar from **Solves** to **Cases** to see your tagged cases, one
case set at a time: **F2L**, **OLL**, **2-Look OLL** (EO and CO), **PLL** and
**2-Look PLL** (CP and EP). Each step gets its own scale and median, and skips
are counted apart instead of ranked as 0.00 s.

- **Ranked** draws one bar per case: recognition (time before the first turn,
  from reconstructed moves) then execution, with the best–worst range and the
  step's median. Sort by slowest, time lost, most seen, least consistent or most paused. Paused is the mean time spent in marked pauses each time you met the case.
- **Board** shows every case in the set as a diagram tinted by speed; cases
  you have not met are dimmed.
- Click a case for its details: an interactive diagram, times over time, F2L
  slots, and every occurrence to open. Double-click opens the slowest one.

**Stats** shows Ao5 (with change), Ao12, best and mean, then turns, TPS and
time paused per solve. The chart plots solves with rolling Ao5 and Ao12 on a fitted
scale, or stacks each solve by phase; click a solve to open it. **Where the
time goes** splits the mean solve by phase and draws a bar per phase (Cross,
each F2L pair, OLL and PLL, plus EO/CO and CP/EP for two-look solves) with
recognition, execution and best. Skipped phases are left out of mean and best.
Click a phase to see its cases.

## Split a long recording

If you record a whole practice session as one video, choose **Split Recording…**
(⇧⌘O), or right-click an imported video and choose **Split into Solves…**. The
split workspace shows the whole recording on one timeline. Mark each solve
there and it is added to the library at once. Nothing is copied or re-encoded:
each solve stores only its range of the recording, and the recording file is
never changed.

| Key | Action |
| --- | --- |
| I / O | Mark a solve's start / end at the playhead (the strip button does the same) |
| Esc | Cancel an open start, then deselect |
| Space, ← / →, ⇧← / ⇧→, ⌥← / ⌥→ | Play / pause, frame, 1 s, 5 s |
| [ / ] | Select previous / next solve |
| P | Preview: play only the selected solve |
| ↩ | Analyze the selected solve |
| ⌫ | Delete the selected solve (⌘Z restores it) |

Speeds go up to 8× to skip idle time. Click or drag the ruler or the empty lane
to scrub, and drag a solve's edges to adjust it. Solves cannot overlap. Once a
solve has phases or events, its start is locked, because its analysis is timed
from there. Its end can still move, but not before the last analyzed moment.
The list on the right (⌥⌘I) shows each solve's start, length, final time and
review status. Double-click to analyze, or right-click to preview or delete.

A split solve is an ordinary solve with its own phases, events, cases, scramble
and statistics; review shows it as a standalone video starting at 0. Its
library name is the recording name plus where it starts (`session · 12:34`).
The scissors button in its header returns to the recording. **Recordings** in
the library toolbar lists each recording with its solve count. Relinking a
moved recording relinks all of its solves. Removing a recording keeps the
solves already split from it. Trimming does not apply to split solves.

## Review

The header holds back-to-library (⌘L), newer/older solve (⌘[ / ⌘]), the solve
name and method, a save-status dot, the video overlay toggle (⌘⇧H), the
inspector toggle (⌥⌘I) and a menu with import and trimming. One strip under the
video holds transport, speed (0.1×–2×), loop, time, the phase action, event
buttons and timeline zoom. The timeline has three lanes and no labels: a ruler
(click or drag to scrub), phases (with each phase's case), and events. When
zoomed in, the timeline follows playback. Hover the video for its zoom control,
or pinch; drag a zoomed picture to pan.

| Key | Action |
| --- | --- |
| Space | Play / pause |
| ← / → | Step one frame |
| ⇧← / ⇧→ | Seek one second |
| M or ⇧N | Mark the next phase boundary |
| S | Skip the running phase (it was not needed, e.g. an OLL or PLL skip) |
| 1 / 2 / 3 / 4 | Pause (press again to end) / Rotation / Regrip / Other |
| C | Tag the case of the selected phase (or the phase at the playhead) |
| [ / ] | Select previous / next phase |
| L | Loop the selected phase or event (or the phase at the playhead) |
| ⌫ | Delete the selected event |
| Esc | Deselect, then stop looping, then cancel an open pause |
| ⌘Z | Undo event, tag, note, boundary and case edits |
| V | Side-by-side video and 3D replay |
| , / . | Previous / next move (needs a reconstruction) |
| - / = | Zoom the 3D replay out / in |

The inspector follows the selection; it has no tabs:

- **Nothing selected:** the solve time, a phase-split bar, every phase in method
  order with its case, share of the solve and duration, and event totals (click a
  total to step through those events). An unreviewed solve shows the keyboard
  workflow instead. The method picker and scramble sit underneath.
- **Phase selected:** start/end fields with playhead placement and ±1 frame,
  a note, and the case picker. Previous/next and delete are in its header.
- **Event selected:** playhead placement for pause edges, a note, applied tags as
  removable chips, and tag suggestions ranked for the event type and phase.
  Type to search; Return adds the first match.

Each solve autosaves as human-readable JSON in
`~/Library/Application Support/Cubelyze/Solves`, including a pause that is still
open. The JSON stores a security-scoped bookmark for persistent video access.
Cubelyze never modifies or deletes imported videos on its own. If a video
moves, use **Relink Video…** in the header or on the library row.

## Phases

Choose the method in the inspector before marking boundaries. Standard CFOP is
the default; presets also support XCross, 2-look OLL, 2-look PLL, and all
combinations. 2-look steps appear on the timeline as EO / CO / CP / EP.
Changing a method after marking boundaries asks for confirmation and clears
phase timings and cases; events and the scramble are kept.

Press **M** at the start of the first phase, then at each phase change; the
strip's button names the next step. There are no transition segments or gaps.
Hover the line between two phases and drag its grip to move their shared
boundary. Deleting a phase removes it and all later phases.

If a phase was not needed (an OLL skip, a pre-solved F2L pair, a PLL skip),
press **S** or **Skip** while it runs. It is recorded with zero length, tagged
with the step's skip case, and the next phase starts at the same moment. A
skipped phase shows as a thin "skip" marker and moves with its boundary. To
time it after all, delete it and mark it again.

Pause events appear as spans in the event lane; the others are symbols
(rotation, regrip, other). Drag a span to move it or its edges to resize it.
Nearby point events group into a count menu.

## Reconstruction and 3D replay

**Reconstruct Moves** (inspector, under the solve time) asks
`gpt-6.3-astra` at low effort to recover the moves from the video. Cubelyze
starts `codex app-server` locally and talks to it over stdio. It extracts
frames into `~/Library/Application Support/Cubelyze/Reconstructions/`, finds
the cube from where the footage moves, and attaches every frame (10 fps,
cropped around the cube, 16 to a sheet) plus one-per-second overview sheets.
The model works in a read-only sandbox with a `cube` simulator. Cubelyze then
checks the answer against the scramble; if it does not solve, it tells the
model where it breaks (the last phase that completes, and the cube states on
both sides of any gap) and asks again, up to twice. Expect about 4 minutes and
a few percent of your ChatGPT plan's 5-hour limit per solve. A known scramble helps a
lot: without it nothing can be checked.

- **Verified** means the scramble plus the moves solves the cube. **Partial**
  means only the ending could be recovered; the replay starts after the last
  unresolved span. Unseen moves are marked inferred.
- Phases, cases, pauses (gaps of 0.6 s or more between turns) and rotations
  come from simulating the moves. Regrips and issue tags are the model's
  suggestions and are labelled as such. **Apply Phases & Cases** replaces the
  solve's generated phases and events (undoable). A solve with no phases yet
  gets them automatically.
- The inspector shows turns, TPS and the verification badge under the solve
  time, and each phase's turn count. Select a phase to see its moves. Running
  again, import, export and the model used are in the ⋯ menu; method and
  scramble sit under **Method & scramble**.
- The timeline gains a moves lane. Inferred moves are faint, rotations purple
  and unresolved spans orange.
- Press **V** for side by side: a square crop of the video, framed on the cube
  (pinch, drag or ± to reframe; double-click restores the detected framing),
  next to a 3D replay. The 3D cube follows the camera angle the model read
  from the footage; **U F R L B D** show one face head-on and the camera
  button goes back to following the video. Drag to adjust, pinch, ± or -/= to
  zoom, double-click to reset. A move ribbon runs under both panes with the
  current move held in the center, each move underlined in its phase color.
- Import or export reconstructions as JSON from the section's menu (also
  reads Cube Solve Replay v1 files).

The same simulator runs from the command line:

```sh
build/Cubelyze.app/Contents/MacOS/Cubelyze cube help
build/Cubelyze.app/Contents/MacOS/Cubelyze cube check --scramble "R U R' U'" "U R U' R'"
```

## Cases

Select a completed F2L, OLL or PLL phase (or press **C**) to tag its case.
Type a case number or name and press Return, or click a diagram. Tagging an
untagged phase moves on to the next untagged phase, so a whole solve can be tagged
from the keyboard. F2L has a slot selector (FL / FR / BL / BR, relative to your
grip at the start of that phase); a cyan outline marks the target slot.
The selected case has a larger diagram with **Turn U** (records the angle you
saw, without changing the case) and clear. Last-layer cases are drawn
top-down with side stickers; drag the preview to inspect them in 3D.
Diagrams use one reference color scheme; match shape and sticker relationships
to your own colors.

The catalog covers 41 basic F2L, 57 OLL and 21 PLL cases, their two-look
families, and explicit skip states. F2L numbers and groups match
[SpeedCubeDB](https://speedcubedb.com/a/3x3/F2L). All 21 PLLs use their
conventional names (Aa … Z). OLLs use the standard numbers 1–57 (type **45**
for OLL 45), and the seven corner-orientation cases keep their names (Sune 27,
Anti-Sune 26, H, Pi, U, T, L). Diagrams are generated locally from
cubie descriptors, and saved selections use stable IDs. See the
[case catalog conventions and validation guide](case-catalog.md).

Once all phases in the selected method are segmented, **Trim Video to Solve…** makes a
smaller, app-managed copy without the footage before the first phase and after the last
one, and shifts the timestamps to match. Trimming never deletes or changes your original:
**Undo Trim** works across launches. It shifts your later edits back and restores
annotations the trim removed or clipped. To free the space, choose **Delete Original
Video…**, which moves the original to the Trash after confirmation. Cubelyze refuses if
another solve uses that file. Removing a trimmed solve from the library deletes only the
app-managed copy. If the copy would not be smaller than the original, it is discarded.

## Current limitations

- macOS 14 or later is required.
- Video support is limited to codecs supported by AVFoundation on the user's Mac.
- Analyses autosave locally, but there is no in-app export or sharing workflow yet
  (reconstructions can be exported as JSON).
- Reconstruction quality depends on the footage: fast or occluded turns are
  often unresolved. Camera angles are rough estimates.
- Duplicate detection currently uses the resolved file path. Copies at a new path
  can be imported as separate solves.
- Phase progression, annotation tags, and persistence have automated checks; playback and affected
  UI workflows still require manual verification.
- Development archives produced by `package-release.sh` are not notarized.

