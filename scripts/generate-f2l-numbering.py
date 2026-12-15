#!/usr/bin/env python3
"""Derive numbering metadata from setup moves, never from third-party images.
Usage: python3 scripts/generate-f2l-numbering.py > /tmp/f2l-numbering.txt
Source: https://speedcubedb.com/a/3x3/F2L (2026-10-04).
The simulator follows only the target DFR corner and FR edge.
"""
import json
from pathlib import Path

NORMALS = {'U': (0, 1, 0), 'D': (0, -1, 0), 'F': (0, 0, 1),
           'B': (0, 0, -1), 'R': (1, 0, 0), 'L': (-1, 0, 0)}
CORNERS = [('U', 'R', 'F'), ('U', 'F', 'L'), ('U', 'L', 'B'), ('U', 'B', 'R'), ('D', 'F', 'R')]
EDGES = [('U', 'F'), ('U', 'L'), ('U', 'B'), ('U', 'R'), ('F', 'R')]


def position(faces):
    return tuple(sum(NORMALS[f][axis] for f in faces) for axis in range(3))


def rotate(v, axis):
    x, y, z = v
    return [(x, z, -y), (-z, y, x), (y, -x, z)][axis]


def apply(piece, token):
    face = token[0]
    axis, layer, clockwise = {'R': (0, 1, 1), 'L': (0, -1, 3),
        'U': (1, 1, 1), 'D': (1, -1, 3), 'F': (2, 1, 1),
        'B': (2, -1, 3), 'r': (0, 1, 1), 'M': (0, 0, 3)}[face]
    pos, normals = piece
    affected = pos[axis] >= 0 if face == 'r' else pos[axis] == layer
    if not affected:
        return piece
    turns = 2 if '2' in token else 3 if "'" in token else 1
    for _ in range((clockwise * turns) % 4):
        pos = rotate(pos, axis)
        normals = [rotate(n, axis) for n in normals]
    return pos, normals


def descriptor(setup):
    corner = (position(CORNERS[4]), [NORMALS[f] for f in CORNERS[4]])
    edge = (position(EDGES[4]), [NORMALS[f] for f in EDGES[4]])
    for token in setup.split():
        corner, edge = apply(corner, token), apply(edge, token)
    c = [position(f) for f in CORNERS].index(corner[0])
    e = [position(f) for f in EDGES].index(edge[0])
    t = [NORMALS[f] for f in CORNERS[c]].index(corner[1][0])
    f = [NORMALS[n] for n in EDGES[e]].index(edge[1][0])
    return c, t, e, f


def turned(state, turns):
    c, t, e, f = state
    return ((c + turns) % 4 if c < 4 else 4, t, (e + turns) % 4 if e < 4 else 4, f)


def key(state):
    c, t, e, f = state
    return f'c{c}t{t}e{e}f{f}'


if __name__ == '__main__':
    source = Path(__file__).resolve().parent.parent / 'Tests/Fixtures/f2l-speedcubedb-setups.json'
    for row in json.loads(source.read_text()):
        original = descriptor(row['setup'])
        canonical = min((turned(original, n) for n in range(4)), key=key)
        view = next(n for n in range(4) if turned(canonical, n) == original)
        print(f'        "{key(canonical)}": Entry(number: {row["number"]}, turns: {view}, group: "{row["group"]}"),')
