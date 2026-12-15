#!/usr/bin/env python3
"""Derive conventional PLL names and OLL numbers for Cubelyze's locally enumerated last-layer descriptors.

Each name comes from a widely published solving algorithm. The inverse algorithm is applied
to a solved cube in a small local sticker simulator, and the resulting last-layer state is normalized
with the same rules as CaseCatalog.swift. The algorithms are identification inputs only, never
user-facing recommendations. No third-party images or sticker data are used.

Algorithms with wide moves or slices leave the cube rotated; the result is re-oriented by its
centers before reading the last layer, exactly as a solver would hold it.

Self-checks: every algorithm must keep F2L solved (and, for PLL, the last layer oriented). Each
name must map to a distinct descriptor. All 21 nontrivial PLL patterns and all 57 OLL patterns
must be covered. OLL numbers are also checked against structural facts that do not depend on
any single algorithm: which numbers are dot cases, which have all edges oriented (OCLL), which
have all corners oriented, and how many corners each case has oriented.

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


def reorient(cube):
    """Whole-cube rotation that puts every center home (undoes net x/y/z from wide moves)."""
    for first in ('', 'x', 'x2', "x'", 'z', "z'"):
        for second in ('', 'y', 'y2', "y'"):
            turned = cube
            for token in (first, second):
                if token:
                    turned = turn(turned, token)
            if centers_home(turned):
                return turned
    raise AssertionError('centers cannot be re-oriented')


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


# One common algorithm per OLL number; only used to construct the case.
OLL = {
    1: "R U2 R2 F R F' U2 R' F R F'", 2: "F R U R' U' F' f R U R' U' f'",
    3: "f R U R' U' f' U' F R U R' U' F'", 4: "f R U R' U' f' U F R U R' U' F'",
    5: "r' U2 R U R' U r", 6: "r U2 R' U' R U' r'", 7: "r U R' U R U2 r'", 8: "l' U' L U' L' U2 l",
    9: "R U R' U' R' F R2 U R' U' F'", 10: "R U R' U R' F R F' R U2 R'",
    11: "r U R' U R' F R F' R U2 r'", 12: "M' R' U' R U' R' U2 R U' R r'",
    13: "F U R U' R2 F' R U R U' R'", 14: "R' F R U R' F' R F U' F'",
    15: "r' U' r R' U' R U r' U r", 16: "r U r' R U R' U' r U' r'",
    17: "R U R' U R' F R F' U2 R' F R F'", 18: "r U R' U R U2 r2 U' R U' R' U2 r",
    19: "r' R U R U R' U' M' R' F R F'", 20: "r U R' U' M2 U R U' R' U' M'",
    21: "R U2 R' U' R U R' U' R U' R'", 22: "R U2 R2 U' R2 U' R2 U2 R",
    23: "R2 D R' U2 R D' R' U2 R'", 24: "r U R' U' r' F R F'", 25: "F' r U R' U' r' F R",
    26: "R U2 R' U' R U' R'", 27: "R U R' U R U2 R'", 28: "r U R' U' r' R U R U' R'",
    29: "R U R' U' R U' R' F' U' F R U R'", 30: "F R' F R2 U' R' U' R U R' F2",
    31: "R' U' F U R U' R' F' R", 32: "L U F' U' L' U L F L'", 33: "R U R' U' R' F R F'",
    34: "R U R2 U' R' F R U R U' F'", 35: "R U2 R2 F R F' R U2 R'",
    36: "L' U' L U' L' U L U L F' L' F", 37: "F R' F' R U R U' R'",
    38: "R U R' U R U' R' U' R' F R F'", 39: "L F' L' U' L U F U' L'", 40: "R' F R U R' U' F' U R",
    41: "R U R' U R U2 R' F R U R' U' F'", 42: "R' U' R U' R' U2 R F R U R' U' F'",
    43: "F' U' L' U L F", 44: "F U R U' R' F'", 45: "F R U R' U' F'", 46: "R' U' R' F R F' U R",
    47: "R' U' R' F R F' R' F R F' U R", 48: "F R U R' U' R U R' U' F'",
    49: "r U' r2 U r2 U r2 U' r", 50: "r' U r2 U' r2 U' r2 U r'",
    51: "F U R U' R' U R U' R' F'", 52: "R U R' U R U' B U' B' R'",
    53: "l' U2 L U L' U' L U L' U l", 54: "r U2 R' U' R U R' U' R U' r'",
    55: "R' F R U R U' R2 F' R2 U' R' U R U R'", 56: "r' U' r U' R' U R U' R' U R r' U r",
    57: "R U R' U' M' U R U' r'",
}

# A second, differently built algorithm for most cases (including every mirror pair).
# Each must land on the same number as the primary algorithm.
OLL_CROSS_CHECK = {
    2: "F R U R' U' S R U R' U' f'",
    3: "r' R2 U R' U r U2 r' U M'",
    4: "M U' r U2 r' U' R U' R2 r",
    6: "l U2 L' U' L U' l'",
    7: "l U L' U L U2 l'",
    8: "R U2 R' U2 R' F R F'",
    9: "R' U' R U' R' U R' F R F' U R",
    10: "R U R' y R' F R U' R' F' R",
    11: "M R U R' U R U2 R' U M'",
    13: "r U' r' U' r U r' F' U F",
    15: "l' U' l L' U' L U l' U l",
    17: "F R' F' R2 r' U R U' R' U' M'",
    18: "R U2 R2 F R F' U2 M' U R U' r'",
    19: "M U R U R' U' M' R' F R F'",
    29: "r2 D' r U r' D r2 U' r' U' r",
    30: "r' D' r U' r' D r2 U' r' U r U r'",
    32: "S R U R' U' R' F R f'",
    34: "R U R' U' B' R' F R F' B",
    37: "F R U' R' U' R U R' F'",
    39: "R U R' F' U' F U R U2 R'",
    43: "R' U' F' U F R",
    44: "f R U R' U' f'",
    47: "F' L' U' L U L' U' L U F",
    49: "R B' R2 F R2 B R2 F' R",
    50: "R' F R2 B' R2 F' R2 B R'",
    51: "f R U R' U' R U R' U' f'",
    52: "R' F' U' F U' R U R' U R",
    53: "r' U' R U' R' U R U' R' U2 r",
    54: "r U R' U R U' R' U R U2 r'",
    55: "R U2 R2 U' R U' R' U2 F R F'",
    56: "F R U R' U' R F' r U R' U' r'",
}

# Structural facts about the standard numbering (independent of the algorithms above).
OLL_DOTS = {1, 2, 3, 4, 17, 18, 19, 20}
OLL_CROSS = set(range(21, 28))
OLL_CORNERS_ORIENTED = {20, 28, 57}
OLL_ONE_CORNER = {3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 26, 27}
OLL_NO_CORNER = {1, 2, 21, 22} | set(range(47, 57))


def oll_numbers():
    numbers = {}
    for number, alg in OLL.items():
        cube = reorient(run(alg))
        assert f2l_solved(cube), f"OLL {number}: F2L disturbed (algorithm transcription error)"
        c, ct, e, et = last_layer(cube)
        oriented_edges, oriented_corners = et.count(0), ct.count(0)
        assert (oriented_edges == 0) == (number in OLL_DOTS), f"OLL {number}: dot mismatch"
        assert (oriented_edges == 4) == (number in OLL_CROSS), f"OLL {number}: cross mismatch"
        assert (oriented_corners == 4) == (number in OLL_CORNERS_ORIENTED), f"OLL {number}: corners"
        assert (oriented_corners == 1) == (number in OLL_ONE_CORNER), f"OLL {number}: one corner"
        assert (oriented_corners == 0) == (number in OLL_NO_CORNER), f"OLL {number}: no corner"
        k = normalized('o', ct, et)
        assert k != 'o0000-0000' and k not in numbers, f"OLL {number} duplicates OLL {numbers.get(k)}"
        numbers[k] = number
    assert len(numbers) == 57
    for number, alg in OLL_CROSS_CHECK.items():
        cube = reorient(run(alg))
        assert f2l_solved(cube), f"OLL {number} cross-check: F2L disturbed"
        c, ct, e, et = last_layer(cube)
        assert numbers.get(normalized('o', ct, et)) == number, f"OLL {number}: cross-check disagrees"
    return numbers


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
    numbers = oll_numbers()
    for (name, number), alg in OCLL.items():
        cube = run(alg)
        assert numbers[normalized('o', *last_layer(cube)[1::2])] == number, name
    print('    // OLL: orientation key → standard number')
    entries = sorted(numbers.items(), key=lambda item: item[1])
    for row in range(0, len(entries), 4):
        print('        ' + ' '.join(f'"{k[1:]}": {n},' for k, n in entries[row:row + 4]))


if __name__ == '__main__':
    sys.exit(main())
