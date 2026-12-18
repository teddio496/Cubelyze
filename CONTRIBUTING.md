# Contributing

Thanks for helping. Small, focused pull requests get merged fastest.

## Set up

Needs macOS 14+ and the Xcode Command Line Tools. No other dependencies.

```sh
git clone https://github.com/teddio496/Cubelyze.git
cd Cubelyze
sh scripts/build.sh && open build/Cubelyze.app
```

Xcode works too: open `Cubelyze.xcodeproj` and run the Cubelyze scheme. If you
add a Swift file, add it to the Xcode project as well; `scripts/build.sh` picks
it up on its own.

## Rules

1. One change per pull request. Say what the user sees and why.
2. `sh scripts/build.sh` must pass.
3. Run the checks for the area you touched (table below).
4. UI changes: try them in the app and attach a before/after screenshot.
5. Update the [README](README.md) or [guide](docs/guide.md) if controls,
   requirements or limitations change.
6. Never commit videos, your own solve data, build products or keys.

| You changed | Run |
| --- | --- |
| Cube model, case recognition, reconstruction | `sh scripts/test-cube-model.sh` |
| Case catalog or case diagrams | `sh scripts/test-case-catalog.sh`, plus the checklist in [docs/case-catalog.md](docs/case-catalog.md) |
| Phases, methods, saved files | `sh scripts/test-phase-templates.sh` |
| Event tags | `sh scripts/test-issue-tags.sh` |
| Splitting recordings | `sh scripts/test-recording.sh` and `sh scripts/test-recording-playback.sh` |

Not sure where to start? Pick an open issue, or open one describing what you
want to change before writing a lot of code.

By contributing, you agree your work is licensed under the [MIT License](LICENSE).

## Releases (maintainers)

Push a `vMAJOR.MINOR.PATCH` tag. The **Release** workflow builds an ad-hoc
signed DMG and ZIP and attaches them to a GitHub Release. They are not
notarized, so macOS warns on first launch. Run the workflow manually with a
test version to check packaging without publishing. Never reuse or move a
published tag.
