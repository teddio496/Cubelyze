# Changelog

All notable changes to Cubelyze will be documented here.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and the project uses [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [1.0.0] - 2026-12-18

### Added

- Move reconstruction from video with `gpt-6.3-astra` through `codex app-server`, checked against the scramble on a cube simulator and retried when it does not solve.
- 3D replay beside a cube-framed video crop, with a move ribbon, face buttons and zoom.
- Phases, cases, pauses and rotations derived from reconstructed moves; suggested regrips and tags.
- Cases view with one tab per case set (F2L, OLL, 2-Look OLL, PLL, 2-Look PLL), Ranked and Board views, and a details pane.
- Stats page: Ao5/Ao12, best, turns, TPS, time paused, trend chart and per-phase breakdown with recognition and execution.
- `cube` command-line simulator.

### Fixed

- Skipped phases no longer count as 0.00 s bests in Stats.

## [0.1.0] - 2026-09-23

- Local video review with frame stepping, variable playback speed, and scrubbing.
- Timestamped Pause, Rotation, Regrip, and Other events.
- Continuous Cross, F2L, OLL, and PLL solve segmentation.
- Local analysis autosave, event notes, and solve statistics.
- Case tagging, recording splitting and video trimming.

[Unreleased]: https://github.com/teddio496/Cubelyze/compare/v1.0.0...main
[1.0.0]: https://github.com/teddio496/Cubelyze/compare/v0.1.0...v1.0.0
[0.1.0]: https://github.com/teddio496/Cubelyze/releases/tag/v0.1.0
