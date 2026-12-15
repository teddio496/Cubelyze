# Cubelyze

A local macOS application for reviewing Rubik's Cube solve videos.

Import a local video into the solve library and review it with AVFoundation.
Includes a click-and-drag review timeline, frame stepping, playback speeds,
elapsed/total time in milliseconds, and timestamped annotations.
Requires macOS 14 or later. Built with Swift and SwiftUI; no third-party dependencies.

## Requirements

- macOS 14 or later
- Xcode Command Line Tools, including the Swift compiler and macOS SDK
- A macOS-supported `.mov` or `.mp4` video codec for testing

## Download and install

Download the latest `Cubelyze-*-macOS.dmg` from [GitHub Releases](https://github.com/teddio496/Cubelyze/releases). Open the DMG and drag Cubelyze to Applications. The ZIP is an alternative portable download. Cubelyze requires macOS 14 or later. Replace an older version by dragging the new app over it; uninstall by deleting Cubelyze from Applications. Your local solve data remains in `~/Library/Application Support/Cubelyze`.

GitHub downloads are ad-hoc signed and not Apple notarized. macOS may block the first launch; if you trust the download, use **System Settings → Privacy & Security → Open Anyway** after the blocked launch. Building from source is also supported below.

Xcode is optional. Install it if you want to open the project in Xcode, use the
Xcode debugger, or build with `xcodebuild`. The command-line build script works
with the standalone Xcode Command Line Tools:

```sh
xcode-select --install
```

There are no Swift Package Manager, CocoaPods, Homebrew, or other third-party
dependencies to install. The build commands below check the app; `sh scripts/test-phase-templates.sh`
checks phase progression and persistence compatibility. Run
`sh scripts/test-issue-tags.sh` for annotation tag checks.

## Run

Open `Cubelyze.xcodeproj` in Xcode, select the Cubelyze scheme and My Mac,
then press Run. Click **Import…** (⌘O), choose one or more `.mov` or `.mp4`
files, or drop video files onto the library. A single import opens it for review;
multiple imports stay in the library, grouped by recording day. Cubelyze uses
video creation metadata when available, then the file creation date, then the
import date. Importing the same file path again opens its existing solve. Choose
a video with a macOS-supported codec. A solve opens paused at its saved playhead.

## Library

One toolbar row holds search (name, scramble, or method), status filters
(All / Unreviewed / In progress / Complete / Missing), library totals (count,
completed, best, mean) and **Import…**. Each row shows a thumbnail, recording
time and method, a phase-split bar drawn to a shared time scale so solves can be
compared at a glance, tagged-case progress (e.g. `4/6`), event count, status
and final time. Right-click a row to open it, show its video in Finder, relink
a moved video, or **Remove from Library…** (deletes only the analysis; the video
file is kept).

Switch the toolbar from **Solves** to **Cases** for a sortable table of every
tagged case across the library: count, mean, best and worst phase time, and
pauses that started inside those phases. It opens sorted slowest first.
Double-click a case to open its slowest occurrence with that phase selected.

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
| 1 / 2 / 3 / 4 | Pause (press again to end) / Rotation / Regrip / Other |
| C | Tag the case of the selected phase (or the phase at the playhead) |
| [ / ] | Select previous / next phase |
| L | Loop the selected phase or event (or the phase at the playhead) |
| ⌫ | Delete the selected event |
| Esc | Deselect, then stop looping, then cancel an open pause |
| ⌘Z | Undo event, tag, note, boundary and case edits |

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
Imported videos are not modified unless you explicitly trim them. If a video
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

Pause events appear as spans in the event lane; the others are symbols
(rotation, regrip, other). Drag a span to move it or its edges to resize it.
Nearby point events group into a count menu.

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
conventional names (Aa … Z), and the seven corner-orientation cases are named
(Sune, Anti-Sune, H, Pi, U, T, L). The remaining OLL cases still use local
pattern numbers, not standard OLL numbers. Diagrams are generated locally from
cubie descriptors, and saved selections use stable IDs. See the
[case catalog conventions and validation guide](docs/case-catalog.md).

Once all phases in the selected method are segmented, **Trim Video to Solve…** can remove
footage before the first phase and after the final phase. It creates a smaller, app-managed copy and
shifts the analysis timestamps to match. Annotations outside the retained range
are removed; overlapping Pause annotations are clipped. The original remains on
disk for **Undo Trim** during the current app session. On normal quit (or on the
next launch after an interrupted session), Cubelyze deletes the original only
after checking that the saved solve uses the trimmed copy and no other solve
uses the original. Trimming temporarily requires space for both files; if the
export cannot save disk space, it is discarded and the original stays active.

## Build

If Xcode is installed, build from the command line with:

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild \
  -project Cubelyze.xcodeproj -scheme Cubelyze -configuration Debug \
  -derivedDataPath build CODE_SIGNING_ALLOWED=NO build
open build/Build/Products/Debug/Cubelyze.app
```

Alternatively, build using only the installed Swift Command Line Tools:

```sh
sh scripts/build.sh
open build/Cubelyze.app
```

To create a versioned development ZIP:

```sh
sh scripts/package-release.sh 0.1.0
```

The resulting archive is ad-hoc signed. The tagged release workflow builds with Xcode and uploads an ad-hoc signed DMG and ZIP to GitHub Releases. These artifacts are not Apple notarized.

## Current limitations

- macOS 14 or later is required.
- Video support is limited to codecs supported by AVFoundation on the user's Mac.
- Analyses autosave locally, but there is no in-app export or sharing workflow yet.
- Duplicate detection currently uses the resolved file path. Copies at a new path
  can be imported as separate solves.
- Phase progression, annotation tags, and persistence have automated checks; playback and affected
  UI workflows still require manual verification.
- Development archives produced by `package-release.sh` are not notarized.

## App icon

Cubelyze includes a custom cube-and-timeline icon in both Xcode and command-line
builds. Source artwork and regeneration instructions are in
[docs/design/app-icon.md](docs/design/app-icon.md).

## Contributing

Issues and focused pull requests are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md)
for setup and verification guidance. Security issues should be reported according
to [SECURITY.md](SECURITY.md).

Licensed under the MIT License.
