#!/usr/bin/env python3
"""Derive conventional PLL / OCLL names for Cubelyze's locally enumerated last-layer descriptors.

Each name comes from a widely published solving algorithm. The inverse algorithm is applied
to a solved cube in a small local sticker simulator, and the resulting last-layer state is normalized
with the same rules as CaseCatalog.swift. The algorithms are identification inputs only, never
user-facing recommendations. No third-party images or sticker data are used.

Self-checks: every algorithm must keep F2L solved (and, for PLL, the last layer oriented). Each
name must map to a distinct descriptor. All 21 nontrivial PLL patterns must be covered.

Usage: python3 scripts/generate-ll-names.py   (prints Swift dictionary entries)
"""
import sys

# --- geometry: pieces are (position, [(normal, color)]) with color = home face letter ---
N = {'U': (0, 1, 0), 'D': (0, -1, 0), 'F': (0, 0, 1), 'B': (0, 0, -1), 'R': (1, 0, 0), 'L': (-1, 0, 0)}
FACE_OF = {v: k for k, v in N.items()}


def rotate(v, axis):
    x, y, z = v
    return [(x, z, -y), (-z, y, x), (y, -x, z)][axis]


# Same conventions as scripts/generate-f2l-numbering.py, extended with slices, wide moves and rotations.
# axis, layer predicate, quarter turns for a clockwise move
MOVES = {
    'R': (0, lambda p: p[0] == 1, 1), 'L': (0, lambda p: p[0] == -1, 3), 'M': (0, lambda p: p[0] == 0, 3),
    'U': (1, lambda p: p[1] == 1, 1), 'D': (1, lambda p: p[1] == -1, 3), 'E': (1, lambda p: p[1] == 0, 3),
    'F': (2, lambda p: p[2] == 1, 1), 'B': (2, lambda p: p[2] == -1, 3), 'S': (2, lambda p: p[2] == 0, 1),
    'r': (0, lambda p: p[0] >= 0, 1), 'l': (0, lambda p: p[0] <= 0, 3),
    'u': (1, lambda p: p[1] >= 0, 1), 'd': (1, lambda p: p[1] <= 0, 3),
    'f': (2, lambda p: p[2] >= 0, 1), 'b': (2, lambda p: p[2] <= 0, 3),
    'x': (0, lambda p: True, 1), 'y': (1, lambda p: True, 1), 'z': (2, lambda p: True, 1),
}


def solved():
    pieces = []
    for x in (-1, 0, 1):
        for y in (-1, 0, 1):
            for z in (-1, 0, 1):
                p = (x, y, z)
                stickers = []
                for axis in range(3):
                    if p[axis]:
                        n = tuple(p[axis] if a == axis else 0 for a in range(3))
                        stickers.append((n, FACE_OF[n]))
                if stickers:
                    pieces.append((p, stickers))
    return pieces


def turn(pieces, token):
    axis, affected, cw = MOVES[token[0]]
    amount = 2 if '2' in token else 3 if "'" in token else 1
    out = []
    for pos, stickers in pieces:
        if affected(pos):
            for _ in range((cw * amount) % 4):
                pos = rotate(pos, axis)
                stickers = [(rotate(n, axis), c) for n, c in stickers]
        out.append((pos, stickers))
    return out


def invert(alg):
    def inv(t):
        return t if '2' in t else t[:-1] if t.endswith("'") else t + "'"
    return [inv(t) for t in reversed(alg.split())]


def run(alg):
    cube = solved()
    for t in invert(alg):
        cube = turn(cube, t)
    return cube


def color_at(cube, pos, normal):
    for p, stickers in cube:
        if p == pos:
            for n, c in stickers:
                if n == normal:
                    return c
    raise KeyError((pos, normal))


def centers_home(cube):
    return all(color_at(cube, n, n) == f for f, n in N.items())


def f2l_solved(cube):
    return all(c == FACE_OF[n] for p, st in cube if p[1] <= 0 for n, c in st)


def pos_of(faces):
    return tuple(sum(N[f][a] for f in faces) for a in range(3))


CORNERS = [('U', 'R', 'F'), ('U', 'F', 'L'), ('U', 'L', 'B'), ('U', 'B', 'R')]
EDGES = [('U', 'F'), ('U', 'L'), ('U', 'B'), ('U', 'R')]


def last_layer(cube):
    def read(slots):
        ids, twists = [], []
        for faces in slots:
            colors = [color_at(cube, pos_of(faces), N[f]) for f in faces]
            twists.append(colors.index('U'))
            home = next(i for i, s in enumerate(slots) if set(s) == set(colors))
            ids.append(home)
        return ids, twists
    c, ct = read(CORNERS)
    e, et = read(EDGES)
    return c, ct, e, et


def shift(values, n):
    return [values[(i + 4 - n) % 4] for i in range(4)]


def key(kind, c, e):
    return kind + ''.join(map(str, c)) + '-' + ''.join(map(str, e))


def normalized(kind, c, e):
    variants = [(shift(c, n), shift(e, n)) for n in range(4)]
    if kind == 'p':
        variants = [([(v + o) % 4 for v in vc], [(v + o) % 4 for v in ve]) for vc, ve in variants for o in range(4)]
    return min(key(kind, vc, ve) for vc, ve in variants)


# Widely published 2-gen / standard solutions; only used to construct the case.
PLL = {
    'Aa': "x R' U R' D2 R U' R' D2 R2 x'",
    'Ab': "x R2 D2 R U R' D2 R U' R x'",
    'E': "x' R U' R' D R U R' D' R U R' D R U' R' D' x",
    'F': "R' U' F' R U R' U' R' F R2 U' R' U' R U R' U R",
    'Ga': "R2 U R' U R' U' R U' R2 U' D R' U R D'",
    'Gb': "R' U' R U D' R2 U R' U R U' R U' R2 D",
    'Gc': "R2 U' R U' R U R' U R2 U D' R U' R' D",
    'Gd': "R U R' U' D R2 U' R U' R' U R' U R2 D'",
    'H': "M2 U M2 U2 M2 U M2",
    'Ja': "x R2 F R F' R U2 r' U r U2 x'",
    'Jb': "R U R' F' R U R' U' R' F R2 U' R'",
    'Na': "R U R' U R U R' F' R U R' U' R' F R2 U' R' U2 R U' R'",
    'Nb': "R' U R U' R' F' U' F R U R' F R' F' R U' R",
    'Ra': "R U' R' U' R U R D R' U' R D' R' U2 R'",
    'Rb': "R2 F R U R U' R' F' R U2 R' U2 R",
    'T': "R U R' U' R' F R2 U' R' U' R U R' F'",
    'Ua': "M2 U M U2 M' U M2",
    'Ub': "M2 U' M U2 M' U' M2",
    'V': "R' U R' U' y R' F' R2 U' R' U R' F R F y'",
    'Y': "F R U' R' U' R U R' F' R U R' U' R' F R F'",
    'Z': "M' U M2 U M2 U M' U2 M2",
}

# The seven OCLL cases (all edges oriented), with their conventional OLL numbers.
OCLL = {
    ('H', 21): "R U2 R' U' R U R' U' R U' R'",
    ('Pi', 22): "R U2 R2 U' R2 U' R2 U2 R",
    ('U', 23): "R2 D R' U2 R D' R' U2 R'",
    ('T', 24): "r U R' U' r' F R F'",
    ('L', 25): "F' r U R' U' r' F R",
    ('Anti-Sune', 26): "R U2 R' U' R U' R'",
    ('Sune', 27): "R U R' U R U2 R'",
}


def main():
    seen = {}
    lines = []
    for name, alg in PLL.items():
        cube = run(alg)
        assert centers_home(cube), name
        assert f2l_solved(cube), f"{name}: F2L disturbed (algorithm transcription error)"
        c, ct, e, et = last_layer(cube)
        assert not any(ct) and not any(et), f"{name}: last layer not oriented"
        k = normalized('p', c, e)
        assert k != 'p0123-0123', f"{name}: solved"
        assert k not in seen, f"{name} duplicates {seen.get(k)}"
        seen[k] = name
        lines.append(f'        "{k[1:]}": "{name}",')
    assert len(seen) == 21, len(seen)
    print('    // PLL: permutation key → name')
    print('\n'.join(sorted(lines)))
    lines = []
    for (name, number), alg in OCLL.items():
        cube = run(alg)
        assert f2l_solved(cube), name
        c, ct, e, et = last_layer(cube)
        assert not any(et), f"{name}: edges not oriented"
        k = normalized('o', ct, et)
        assert k not in seen, name
        seen[k] = name
        lines.append(f'        "{k[1:]}": ("{name}", {number}),')
    print('    // OCLL: orientation key → (name, OLL number)')
    print('\n'.join(sorted(lines)))


if __name__ == '__main__':
    sys.exit(main())
