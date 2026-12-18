# Cubelyze

Review your Rubik's Cube solves frame by frame on macOS.

[![A solve replayed beside its 3D reconstruction (2× speed)](docs/media/replay.gif)](docs/media/replay.mp4)

- Mark phases (cross, F2L, OLL, PLL, 2-look steps) while the video plays.
- Log pauses, rotations and regrips, and tag the case of each phase.
- See where your time goes: Ao5/Ao12, per-phase splits and your slowest cases.
- Split a long practice recording into separate solves.
- Optional: recover every move from the video and replay it on a 3D cube.

Your solves stay on your Mac, and your videos are never changed.

## Install

1. Download the latest `.dmg` from [Releases](https://github.com/teddio496/Cubelyze/releases).
2. Drag Cubelyze to Applications.
3. First launch: if macOS blocks it, open **System Settings → Privacy & Security → Open Anyway**. The app is not notarized.

Requires macOS 14 or later.

## Use

1. **Import…** (⌘O) a `.mov` or `.mp4` of your solve.
2. Press **Space** to play and **M** at each phase change.
3. Press **1–4** to log a pause, rotation, regrip or other event.
4. Press **C** to tag a phase's case.

See **Cases** and **Stats** in the library once you have a few solves. Every
feature and shortcut is in the [guide](docs/guide.md).

## Move reconstruction (optional)

The app works fully as a solve annotator without this.

**Reconstruct Moves** sends frames of your video to `gpt-6.3-astra` and gets back
every turn, checked against your scramble on a cube simulator. It needs:

- The [Codex CLI](https://github.com/openai/codex) installed, with `codex` on
  your PATH. Cubelyze runs it locally as `codex app-server`.
- Codex signed in to a ChatGPT plan with access to `gpt-6.3-astra`.

Enter the scramble first: without it the moves cannot be checked. Expect about 4
minutes and a few percent of your plan's 5-hour limit per solve.

## Build from source

Needs the Xcode Command Line Tools (`xcode-select --install`). No other dependencies.

```sh
git clone https://github.com/teddio496/Cubelyze.git
cd Cubelyze
sh scripts/build.sh
open build/Cubelyze.app
```

## Contributing

Pull requests are welcome. Read [CONTRIBUTING.md](CONTRIBUTING.md) first; it is short.
Report security issues as described in [SECURITY.md](SECURITY.md).

MIT License.
