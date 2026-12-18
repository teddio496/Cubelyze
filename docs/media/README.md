# README media

Everything here shows synthetic data, except `replay.gif` / `replay.mp4`: a real solve by the maintainer, screen-recorded in the app and played at 2×.

- `render-cube.swift` draws a 3D cube turning layer by layer. Its output goes to ffmpeg.
- `make-demo.py` writes each solve forward as cross, four F2L pairs, OLL and PLL. Each video starts from the inverse of that solution, so every phase really happens on screen.
- Case tags are not typed by hand. The script reads them from the cube state at each phase with the same descriptors as `generate-ll-names.py` and `generate-f2l-numbering.py`, and it asserts that each phase leaves the cube where it should.

Requires ffmpeg. To regenerate:

```sh
python3 scripts/demo-media/make-demo.py /tmp/cubelyze-demo      # videos in build/demo-media/
HOME=/tmp/cubelyze-demo CFFIXED_USER_HOME=/tmp/cubelyze-demo build/Cubelyze.app/Contents/MacOS/Cubelyze
```

The second command runs the app against that demo library and leaves your own library untouched.

Capture rules:

- Window: 1440×900 at the default layout.
- Screenshots: `screencapture -o -l <window>`, downscaled to 1440 px wide.
- Demo: `screencapture -v -R0,40,1440,900`, encoded to H.264 at CRF 27 with no audio.

| File | Shows |
| --- | --- |
| `review.png` | `solve-0412` with its OLL phase selected |
| `library.png` | Solves tab |
| `cases.png` | Cases tab |
| `split.png` | `practice-session`, with a third solve's start marked |
| `demo.mp4` | `solve-0417`, marked live, then tagged |
| `replay.gif`, `replay.mp4` | A real solve beside its 3D reconstruction, 2× speed |
