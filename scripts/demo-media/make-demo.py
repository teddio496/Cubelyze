#!/usr/bin/env python3
"""Build a synthetic demo library for README media: rendered cube solves plus their analysis.

Nothing here comes from a real person or recording. Each solve is written forward as
cross + four F2L inserts + an OLL + a PLL; the video starts from the inverse of that solution,
so every phase really happens on screen. Case tags are not hand-written: they are read from the
cube state before each phase with the simulator and descriptor rules of generate-ll-names.py and
generate-f2l-numbering.py, and the script asserts that each phase leaves the cube where it should.

Usage: python3 scripts/demo-media/make-demo.py <demo-home>
Writes videos to build/demo-media/ and solve JSON to <demo-home>/Library/Application Support/Cubelyze/Solves.
Run the app with HOME=<demo-home> CFFIXED_USER_HOME=<demo-home> to browse it without touching your library.
"""
import datetime
import importlib.util
import json
import subprocess
import sys
import uuid
from pathlib import Path

sys.dont_write_bytecode = True  # importing the sibling generator scripts must not litter scripts/

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location('ll', ROOT / 'scripts/generate-ll-names.py')
ll = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ll)

OUT = ROOT / 'build/demo-media'
RENDERER = OUT / 'render-cube'
FPS = 30

# --- cube state checks, relative to the centers so whole-cube rotations are harmless ---


def center(cube, normal):
    return ll.color_at(cube, normal, normal)


def piece_solved(cube, pos):
    return all(c == center(cube, n) for p, st in cube if p == pos for n, c in st)


SIDES = [(0, 0, 1), (1, 0, 0), (0, 0, -1), (-1, 0, 0)]
SLOT_NAMES = {(1, 0, 1): 'FR', (-1, 0, 1): 'FL', (-1, 0, -1): 'BL', (1, 0, -1): 'BR'}


def cross_solved(cube):
    return all(piece_solved(cube, (s[0], -1, s[2])) for s in SIDES)


def solved_slots(cube):
    return {name for (x, y, z), name in SLOT_NAMES.items()
            if piece_solved(cube, (x, 0, z)) and piece_solved(cube, (x, -1, z))}


def apply(cube, moves):
    for token in moves.split():
        cube = ll.turn(cube, token)
    return cube


def is_solved(cube):
    return all(piece_solved(cube, p) for p, _ in cube)


def f2l_descriptor(cube, slot):
    """(corner, twist, edge, flip) of the slot's pair, as generate-f2l-numbering.py reads it."""
    sx, _, sz = next(p for p, n in SLOT_NAMES.items() if n == slot)
    k = next(k for k in range(4) if rot((sx, 0, sz), k) == (1, 0, 1))
    side_a, side_b = (sx, 0, 0), (0, 0, sz)
    colors = {center(cube, (0, -1, 0)), center(cube, side_a), center(cube, side_b)}
    front = side_a if rot(side_a, k) == (0, 0, 1) else side_b
    corner = next(st for p, st in cube if {c for _, c in st} == colors)
    edge = next(st for p, st in cube if len(st) == 2 and {c for _, c in st} == colors - {center(cube, (0, -1, 0))})
    corner_pos = next(p for p, st in cube if st is corner)
    edge_pos = next(p for p, st in cube if st is edge)
    corners = [tuple(ll.pos_of(f)) for f in [('U', 'R', 'F'), ('U', 'F', 'L'), ('U', 'L', 'B'), ('U', 'B', 'R'), ('D', 'F', 'R')]]
    edges = [tuple(ll.pos_of(f)) for f in [('U', 'F'), ('U', 'L'), ('U', 'B'), ('U', 'R'), ('F', 'R')]]
    corner_faces = [('U', 'R', 'F'), ('U', 'F', 'L'), ('U', 'L', 'B'), ('U', 'B', 'R'), ('D', 'F', 'R')]
    edge_faces = [('U', 'F'), ('U', 'L'), ('U', 'B'), ('U', 'R'), ('F', 'R')]
    c = corners.index(rot(corner_pos, k))
    d_normal = rot(next(n for n, col in corner if col == center(cube, (0, -1, 0))), k)
    t = [ll.N[f] for f in corner_faces[c]].index(d_normal)
    e = edges.index(rot(edge_pos, k))
    f_normal = rot(next(n for n, col in edge if col == center(cube, front)), k)
    f = [ll.N[x] for x in edge_faces[e]].index(f_normal)
    return c, t, e, f


def rot(v, k):
    for _ in range(k % 4):
        v = ll.rotate(v, 1)
    return tuple(v)


def f2l_case_id(state):
    def turned(s, n):
        c, t, e, f = s
        return ((c + n) % 4 if c < 4 else 4, t, (e + n) % 4 if e < 4 else 4, f)
    key = min((f'c{c}t{t}e{e}f{f}' for c, t, e, f in (turned(state, n) for n in range(4))))
    return 'cfop.f2l.v1.' + key


OLL_NUMBERS = ll.oll_numbers()
PLL_NAMES = {}
for name, alg in ll.PLL.items():
    c, _, e, _ = ll.last_layer(ll.run(alg))
    PLL_NAMES[ll.normalized('p', c, e)] = name


def ll_case(cube, kind):
    c, ct, e, et = ll.last_layer(ll.reorient(cube))
    if kind == 'o':
        key = ll.normalized('o', ct, et)
        return 'cfop.oll.v1.' + key, f'OLL {OLL_NUMBERS[key]}'
    assert not any(ct) and not any(et), 'PLL phase must start oriented'
    key = ll.normalized('p', c, e)
    return 'cfop.pll.v1.' + key, f'{PLL_NAMES[key]} perm'


def invert(moves):
    return ' '.join(ll.invert(moves))


# --- solves: (look seconds, moves, tps) per pair; tags are derived, never typed ---

# Front-right pair algorithms; at() maps one onto another slot (same case, mirrored by grip).
FR_ALGS = ["U R U' R'", "R U R'", "U' F' U F", "F' U' F", "U' R U R' U2 R U' R'", "U' R U' R' U R U R'",
           "U R U2 R' U R U' R'", "R U2 R' U' R U R'", "U' R U2 R' U F' U' F", "U F' U' F U' F' U' F",
           "R U R' U' R U R' U' R U R'", "U' R U R' U R U R'", "U F' U F U' F' U' F", "R U' R' U R U' R'"]
SLOT_FACES = {'FR': {'R': 'R', 'F': 'F'}, 'FL': {'R': 'F', 'F': 'L'}, 'BL': {'R': 'L', 'F': 'B'}, 'BR': {'R': 'B', 'F': 'R'}}


def at(slot, alg):
    return ' '.join(SLOT_FACES[slot].get(t[0], t[0]) + t[1:] for t in alg.split())


SOLVES = [
    dict(name='solve-0412', at='2026-12-14T19:20', cross="D R' F2 L D'", cross_tps=4.2,
         f2l=[(1.4, at('FL', FR_ALGS[6]), 5.5), (0.5, "y U' L' U L", 5), (0.6, at('BR', FR_ALGS[5]), 5.5), (0.4, "R U R' U' R U R'", 6)],
         oll=(0.7, 33), pll=(0.6, 'T')),
    dict(name='solve-0413', at='2026-12-14T19:24', cross="F' D2 R B' D", cross_tps=4.6,
         f2l=[(0.6, "R U R'", 5), (0.9, at('FL', FR_ALGS[8]), 5), (0.5, "U L U' L'", 6), (0.5, at('BR', FR_ALGS[7]), 6)],
         oll=(0.5, 45), pll=(0.5, 'Jb')),
    dict(name='solve-0414', at='2026-12-14T19:27', cross="L2 D' B R' D2", cross_tps=4.4,
         f2l=[(0.7, "U' L' U L", 5.5), (1.6, "y' U L' U2 L", 4.5), (0.6, "U2 L U' L'", 5.5), (0.5, "R' U2 R", 6)],
         oll=(0.8, 27), pll=(0.6, 'Ua')),
    dict(name='solve-0415', at='2026-12-14T19:31', cross="B D R2 F' L' D'", cross_tps=4.8,
         f2l=[(0.5, at('FR', FR_ALGS[4]), 6), (0.6, "L' U2 L", 5.5), (0.6, at('BL', FR_ALGS[11]), 6), (0.7, "U R' U R", 6)],
         oll=(0.6, 37), pll=(0.5, 'Y')),
    dict(name='solve-0416', at='2026-12-14T19:35', cross="R D' F L2 D", cross_tps=4.5,
         f2l=[(0.8, "U2 R U' R'", 5.5), (0.5, "U' L' U' L", 6), (0.5, "R' U' R", 6), (1.1, "U L U L'", 5)],
         oll=(0.5, 44), pll=(0.5, 'Ga')),
    # Left unanalyzed: the demo video marks it live.
    dict(name='solve-0417', at='2026-12-14T19:40', cross="F D' R2 B D", cross_tps=4.4,
         f2l=[(1.5, at('FR', FR_ALGS[7]), 5.5), (0.5, "y U R U' R'", 5), (0.6, at('BL', FR_ALGS[5]), 5.5), (0.5, at('BR', FR_ALGS[0]), 6)],
         oll=(0.6, 27), pll=(0.6, 'T'), analyzed=False),
]


def generated(count, seed=7):
    """More solves for a lived-in library: random but reproducible, checked like the rest."""
    import random
    rng = random.Random(seed)
    solves = []
    for n in range(count):
        faces, cross = 'DFRLB', []
        while len(cross) < rng.choice((5, 6)):
            face = rng.choice(faces)
            if not cross or cross[-1][0] != face:
                cross.append(face + rng.choice(('', "'", '2')))
        slots = rng.sample(sorted(SLOT_FACES), 4)
        day, minute = divmod(n, 5)
        solves.append(dict(name=f'solve-{300 + n:04d}', at=f'2026-12-{11 + day}T{18 + minute // 3}:{(minute * 7 + 5) % 60:02d}',
                           cross=' '.join(cross), cross_tps=rng.uniform(3.8, 5),
                           f2l=[(rng.choice((0.4, 0.5, 0.6, 0.9, 1.3)), at(slot, rng.choice(FR_ALGS)), rng.uniform(4.5, 6.5)) for slot in slots],
                           oll=(rng.uniform(0.4, 0.9), rng.choice([21, 22, 24, 25, 26, 27, 33, 37, 43, 44, 45, 57])),
                           pll=(rng.uniform(0.4, 0.8), rng.choice(['T', 'Jb', 'Ua', 'Ub', 'Y', 'Ra', 'Aa', 'Ga', 'H', 'Z', 'F', 'V']))))
    return solves


SOLVES += generated(10)
RECORDING = dict(name='practice-session', at='2026-12-13T20:40', solves=[
    dict(cross="D' F R2 B D", cross_tps=4, f2l=[(0.8, "U R U' R'", 5), (0.7, "L' U' L", 5), (0.6, "U L U' L'", 5), (0.6, "R' U R", 5)],
         oll=(0.7, 26), pll=(0.6, 'H')),
    dict(cross="F2 D R' L D'", cross_tps=4.3, f2l=[(0.6, "R U R'", 5), (0.9, "U' L' U L", 5), (0.6, "U2 R' U' R", 5), (0.5, "L U L'", 5)],
         oll=(0.6, 21), pll=(0.5, 'Z')),
    dict(cross="B' D2 F R D", cross_tps=4.5, f2l=[(0.7, "U' R U R'", 5.5), (0.6, "L' U L", 5), (0.7, "U R' U2 R", 5), (0.6, "U' L U' L'", 5.5)],
         oll=(0.6, 24), pll=(0.5, 'F')),
])


def plan(solve):
    """Verify the solve phase by phase; return render steps, the scramble setup and case tags."""
    oll_alg = ll.OLL[solve['oll'][1]]
    pll_alg = ll.PLL[solve['pll'][1]]
    forward = [solve['cross']] + [m for _, m, _ in solve['f2l']] + [oll_alg, pll_alg]
    setup = invert(' '.join(forward))
    cube = apply(ll.solved(), setup)
    assert not cross_solved(cube), solve
    steps = [dict(label='inspection', hold=1.2)]
    cube = apply(cube, solve['cross'])
    assert cross_solved(cube) and not solved_slots(cube), 'cross phase'
    steps.append(dict(label='cross', moves=solve['cross'], tps=solve['cross_tps']))
    cases = {}
    for i, (look, moves, tps) in enumerate(solve['f2l'], 1):
        rotation = moves.split()[0] if moves.split()[0][0] == 'y' else None
        body = ' '.join(moves.split()[1:]) if rotation else moves
        steps.append(dict(label=f'f2l{i}-look', hold=look))
        if rotation:
            steps.append(dict(label=f'f2l{i}-rotation', moves=rotation, tps=3))
            cube = apply(cube, rotation)
        before = solved_slots(cube)
        after_cube = apply(cube, body)
        gained = solved_slots(after_cube) - before
        assert len(gained) == 1 and before <= solved_slots(after_cube) and cross_solved(after_cube), f'F2L {i}: {moves}'
        slot = gained.pop()
        cases[f'f2l.{i}'] = dict(caseID=f2l_case_id(f2l_descriptor(cube, slot)), slot=slot)
        cube = after_cube
        steps.append(dict(label=f'f2l{i}', moves=body, tps=tps))
    assert len(solved_slots(cube)) == 4
    look, number = solve['oll']
    case_id, label = ll_case(cube, 'o')
    assert label == f'OLL {number}', (label, number)
    cases['oll'] = dict(caseID=case_id)
    steps += [dict(label='oll-look', hold=look), dict(label='oll', moves=oll_alg, tps=6.5)]
    cube = apply(cube, oll_alg)
    look, name = solve['pll']
    case_id, label = ll_case(cube, 'p')
    assert label == f'{name} perm', (label, name)
    cases['pll'] = dict(caseID=case_id)
    steps += [dict(label='pll-look', hold=look), dict(label='pll', moves=forward[-1], tps=7.5)]
    cube = apply(cube, forward[-1])
    assert is_solved(cube)
    return setup, steps, cases


def render(name, setup, steps):
    OUT.mkdir(parents=True, exist_ok=True)
    spec_path, timing_path = OUT / f'{name}.json', OUT / f'{name}.timing.json'
    spec_path.write_text(json.dumps(dict(width=1280, height=720, fps=FPS, setup=setup, steps=steps)))
    video = OUT / f'{name}.mp4'
    renderer = subprocess.Popen([RENDERER, spec_path, timing_path], stdout=subprocess.PIPE)
    subprocess.run(['ffmpeg', '-v', 'error', '-y', '-f', 'rawvideo', '-pix_fmt', 'bgra', '-s', '1280x720',
                    '-r', str(FPS), '-i', '-', '-c:v', 'libx264', '-preset', 'slow', '-crf', '24',
                    '-pix_fmt', 'yuv420p', '-movflags', '+faststart', video], stdin=renderer.stdout, check=True)
    assert renderer.wait() == 0
    return video, {t['label']: (t['start'], t['end']) for t in json.loads(timing_path.read_text())}


PHASES = [('cross', 'Cross')] + [(f'f2l.{i}', f'F2L #{i}') for i in range(1, 5)] + [('oll', 'OLL'), ('pll', 'PLL')]


def analysis(times, cases, offset=0.0):
    """Segments and annotations in seconds from `offset` (a solve's start in its own video)."""
    def at(label, edge):
        return round(times[label][edge] - offset, 3)
    bounds = [at('cross', 0), at('cross', 1)] + [at(f'f2l{i}', 1) for i in range(1, 5)] + [at('oll', 1), at('pll', 1)]
    segments = []
    for i, (pid, title) in enumerate(PHASES):
        segment = dict(id=str(uuid.uuid4()).upper(), type=dict(id=pid, title=title),
                       start=bounds[i], end=bounds[i + 1], caseLabel='')
        if pid in cases:
            segment['caseSelection'] = cases[pid]
        segments.append(segment)
    notes = []

    def interval(category, label, tags, note=''):
        notes.append(dict(category=category, id=str(uuid.uuid4()).upper(), note=note, tagIDs=tags,
                          timing=dict(interval=dict(start=at(label, 0), end=at(label, 1)))))

    def point(category, t, tags):
        notes.append(dict(category=category, id=str(uuid.uuid4()).upper(), note='', tagIDs=tags,
                          timing=dict(point={'_0': round(t - offset, 3)})))
    for i in range(1, 5):
        look = times[f'f2l{i}-look']
        if look[1] - look[0] >= 0.85:
            interval(1, f'f2l{i}-look', ['pause.long_after_cross'] if i == 1 else ['lookahead.lost_piece'],
                     'looked for the first pair' if i == 1 else '')
        if f'f2l{i}-rotation' in times:
            point(2, times[f'f2l{i}-rotation'][0], ['rotation.unnecessary'] if i > 1 else [])
    oll = times['oll']
    point(3, oll[0] + (oll[1] - oll[0]) * 0.55, ['execution.regrip'])
    return segments, notes


def stamp(iso):
    return datetime.datetime.fromisoformat(iso).timestamp() - 978307200  # Foundation reference date


def record(path, solve_id, video, at, **fields):
    data = dict(id=solve_id, videoPath=str(video), recordedAt=stamp(at), importedAt=stamp(at) + 60,
                **{'segments': [], 'annotations': [], **fields})
    (path / f'{solve_id}.json').write_text(json.dumps(data, indent=1))


def main():
    home = Path(sys.argv[1]).resolve()
    library = home / 'Library/Application Support/Cubelyze/Solves'
    library.mkdir(parents=True, exist_ok=True)
    for old in library.glob('*.json'):
        old.unlink()
    OUT.mkdir(parents=True, exist_ok=True)
    subprocess.run(['xcrun', 'swiftc', '-O', ROOT / 'scripts/demo-media/render-cube.swift', '-o', RENDERER], check=True)

    for solve in SOLVES:
        setup, steps, cases = plan(solve)
        video, times = render(solve['name'], setup, steps + [dict(label='done', hold=1.5)])
        segments, notes = analysis(times, cases) if solve.get('analyzed', True) else ([], [])
        record(library, str(uuid.uuid4()).upper(), video, solve['at'], segments=segments, annotations=notes)
        print(solve['name'], {k: v.get('caseID') for k, v in cases.items()})

    # A long recording: idle, visible scramble, solve, repeat. The first two solves are split out.
    steps, plans = [], []
    for i, solve in enumerate(RECORDING['solves']):
        setup, solve_steps, cases = plan(solve)
        steps += [dict(label=f'r{i}-idle', hold=3.0), dict(label=f'r{i}-scramble', moves=setup, tps=11)]
        steps += [dict(label=f'r{i}-{s["label"]}', **{k: v for k, v in s.items() if k != 'label'}) for s in solve_steps]
        plans.append(cases)
    steps.append(dict(label='end', hold=3.0))
    video, times = render(RECORDING['name'], None, steps)
    recording_id = str(uuid.uuid4()).upper()
    record(library, recording_id, video, RECORDING['at'], isRecording=True)
    for i, cases in enumerate(plans[:2]):
        local = {k[len(f'r{i}-'):]: v for k, v in times.items() if k.startswith(f'r{i}-')}
        start, end = round(local['inspection'][0], 3), round(local['pll'][1] + 0.8, 3)
        segments, notes = analysis(local, cases, offset=start) if i == 0 else ([], [])
        record(library, str(uuid.uuid4()).upper(), video, RECORDING['at'], sourceRecordingID=recording_id,
               sourceRange=dict(start=start, end=end), segments=segments, annotations=notes)
    print(RECORDING['name'], round(times['end'][1], 1), 's')


if __name__ == '__main__':
    main()
