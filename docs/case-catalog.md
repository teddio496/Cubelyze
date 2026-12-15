# Visual case tagging: v1 conventions

## Scope and taxonomy

Cubelyze records the case **at the start of a phase**. Catalog membership is
selected by exact phase identity, never by a title or prefix. Standard CFOP,
XCross, and all combinations of 2-look OLL/PLL share the applicable catalogs.
Cross and XCross do not represent one F2L pair and have no picker. Unknown/custom
phases receive no inferred CFOP catalog; a future method can register its own
phase-to-family mapping without changing saved selections.

| Family | Nontrivial cases | Normalization / ignored information |
| --- | ---: | --- |
| Basic F2L | 41 | One target pair, each piece on U or in its own FR slot; ignore other pieces and U alignment |
| Full OLL | 57 | Orientations only; ignore permutation and U alignment |
| Full PLL | 21 | Permutations only, all pieces oriented; ignore starting and final U alignment |
| 2-look OLL, edges | 3 | Dot, adjacent/L, opposite/line; ignore corners |
| 2-look OLL, corners | 7 | Edges oriented; ignore all permutation |
| 2-look PLL, corners | 2 | Adjacent or diagonal corner swap; ignore edges and U alignment |
| 2-look PLL, edges | 4 | Ua, Ub, H, Z with corners permuted |

Each family additionally includes an explicit solved/skip entry. Missing selection
means **unknown**, not skipped. Cases with an F2L piece trapped in another slot
are advanced F2L and intentionally outside the basic 41-case taxonomy.

Taxonomy references (naming/counts only; no images or structured catalogs imported):
[SpeedCubeDB's family index](https://www.speedcubedb.com/a/3x3) lists 41 F2L,
57 OLL, and 21 PLL. [CubeSkills' 4-look last-layer tutorial](https://www.cubeskills.com/tutorials/4-look-last-layer)
and [its two-page reference](https://www.cubeskills.com/uploads/pdf/tutorials/4-look-last-layer.pdf)
describe the edge/corner split and skip states.

**Naming:** F2L numbers 1–41, ordering, and groups follow
[SpeedCubeDB](https://speedcubedb.com/a/3x3/F2L). The correspondence is derived by
applying each reference setup to the target corner and edge in a small local
geometric simulator, then normalizing the resulting descriptor. The reference
setups are in `Tests/Fixtures/f2l-speedcubedb-setups.json`; run
`python3 scripts/generate-f2l-numbering.py` to regenerate the metadata entries.
These moves are identification inputs, not user-facing algorithm recommendations.
No third-party images or sticker arrays are copied. The generated mapping also
specifies the reference U alignment, including the corner-in-slot cases.

Saved v1 descriptor IDs are unchanged. Previous Cubelyze F2L pattern labels remain
search aliases; numbers never determine persistence identity.

**Last-layer names:** all 21 PLLs (Aa … Z) carry conventional names. All 57 OLL
cases carry their standard numbers ("OLL 45"), and the seven corner-orientation
(OCLL) cases keep their names (H 21, Pi 22, U 23, T 24, L 25, Anti-Sune 26,
Sune 27) with "OLL n" as an alias. `scripts/generate-ll-names.py` derives them: each name's widely published
solving algorithm is inverted and applied to a solved cube in a local sticker
simulator, and the resulting state is normalized with the same rules as
`CaseCatalog.swift`. Self-checks: every algorithm must leave F2L solved (and,
for PLL, the last layer oriented), the names must give 21 distinct PLL orbits,
and Ua/Ub, Ja/Jb, Ra and Aa were cross-checked with a second, independent
algorithm. Wide-move and slice algorithms are re-oriented by their centers
before the last layer is read. OLL numbers must cover all 57 cases. They must
also match structural facts that do not depend on any one algorithm: the dot
cases are 1–4 and 17–20, OCLL is 21–27, and all corners are oriented in 20, 28
and 57. The count of oriented corners must also match per number. Thirty-one
numbers, including at least one side of every mirror pair, are confirmed by a
second, differently built algorithm, because an F2L check alone cannot catch
two swapped numbers. The algorithms are identification inputs, not recommendations.
This derivation corrected two earlier hand labels, which had **Sune/Anti-Sune**
and **Ua/Ub** swapped. Only display names changed; IDs did not. Earlier local
labels (`OLL pattern N`, `PLL pattern N`) remain search aliases; they are local
enumeration order, not standard numbers. OLL lists sort by standard number.
PLLs are grouped as Edges only / Corners only / Adjacent swap / Diagonal swap.
Search matches names, group labels, aliases, and stable IDs. A bare number
searches for that exact case number first.

**Diagrams:** F2L uses a draggable 3D view with the target slot outlined.
Last-layer families are drawn top-down (U face plus the top row of each side) and
switch to 3D only while the preview is dragged.

## Representation and deterministic enumeration

`CaseCatalog.swift` constructs compact **partial cubie descriptors** from first
principles. These are recognition patterns, not complete scrambled cubes. Gray
stickers are unspecified, not an additional cube color. No website images, third-party sticker arrays, or recommended solutions are bundled.
Reference setup moves are retained only as reproducible F2L numbering fixtures.

Corner positions are `[URF, UFL, ULB, UBR]`; edge positions are
`[UF, UL, UB, UR]`. Corner face orders are `[U,R,F]`, `[U,F,L]`, `[U,L,B]`,
`[U,B,R]`. A twist moves each sticker one index along that ordered triple.
Edge orders are `[U,F]`, `[U,L]`, `[U,B]`, `[U,R]`, with flip swapping the two.
F2L adds position 4: corner `[D,F,R]` in DFR and edge `[F,R]` in FR.
The target pair's corner colors are `[D,F,R]`, edge colors `[F,R]`.

- OLL enumerates all `3^3 * 2^3 = 216` legal orientation patterns. Corner
  twists sum to 0 modulo 3; edge flips sum to 0 modulo 2. Quotient by the four
  simultaneous cyclic position shifts to get 58 patterns including solved.
- PLL enumerates the 288 pairs of four-piece permutations with matching parity.
  Quotient by cyclic position shifts (starting U alignment) and cyclic piece/color
  relabeling (final U alignment) to get 22 patterns including solved/AUF-only.
- F2L enumerates `5 * 3 * 5 * 2 = 150` target-pair descriptors. U shifts move
  only pieces on top, leaving the slot fixed. The 42 resulting patterns include
  the solved pair. Upper positions and twists/flips are not guessed from images.
- 2-look families use the relevant OLL subset or explicit small partial
  descriptors. Irrelevant corners/edges are hidden rather than suggesting they
  must have a specific configuration. Corner PLL includes parity-compatible edge
  fillers internally, but never renders those edges.

The lexicographically smallest descriptor key among equivalent orientations is
the canonical representative. IDs contain the family, schema version, and this
key (e.g. `cfop.f2l.v1.c4t0e4f0`), never the current label or enumeration index.
Do not alter v1 coordinate/normalization conventions after release. Introduce a
new version and explicit migration if a descriptor's meaning needs to change.

## Orientation, slot, AUF, and mirrors

Normalize the cross to D and identify the target pair relative to FR for case
identity. The sidebar offers all four target slots relative to the solver's grip
at the start of the phase. Applying a slot rotates the reference cube geometry around U, including its
centers. The reference pair keeps its white/green/red colors across all slots;
spatial face labels rotate independently. Green is not tied to the front. This is a rotation, never a mirror.
The chosen FR/FL/BR/BL slot is saved separately. Cyan outlines mark the target
edge and corner facelets, including when those positions are empty of the target
pair. The initial camera looks toward the chosen slot; labeled centers identify
the front/back frame even when viewing a rear slot.

Older selections with a nil slot remain unrecorded until the user selects one.
Their preview defaults to FR with an explicit explanation. New F2L selections
always record the chosen slot. Mirror patterns remain distinct unless related by
an allowed U rotation; no reflection is used by canonicalization.

The preview rotates the U layer in quarter turns (clockwise viewed from above,
URF → UFL). This never changes identity. `recognitionTurns` optionally records
that offset from the catalog drawing; nil means unrecorded. **Turn U** saves the offset immediately; **Reset U orientation** clears it.
When unrecorded, F2L displays the reference setup alignment and other families
display their canonical alignment. Existing recorded offsets retain their meaning
relative to the canonical descriptor.

Solving pre/post AUF is not inferred or recorded: it depends on the chosen
solution, which is outside this feature. Recognition-view offset must not be
interpreted as an algorithm's AUF. PLL normalization intentionally collapses
final alignment too. A future algorithm trainer can add separate solving-AUF
fields without changing case identity.

Diagrams use one reference color scheme: yellow U, red R, green F, white D,
orange L, blue B in the canonical front-right view. F2L always shows a
white/green/red corner and green/red edge. Changing target slots rotates this
same reference cube without recoloring its pair or centers, so green can appear
at any side relative to the solver's grip. Face labels describe spatial positions
in that grip, not fixed physical colors. Unspecified stickers remain gray.

Users match the shape and relative sticker relationships to their own cross/pair
colors; there is no color-scheme or cube-orientation input. Full and two-look
last-layer diagrams likewise use a yellow reference last layer. Case IDs and slot
fields encode relative case geometry rather than physical colors. Cyan remains
only the insertion-slot highlight.

All diagrams use a shaded 3D cube, initially showing U and the two target-slot
faces (U/F/R for non-F2L cases). Drag the larger
preview to inspect hidden faces; double-click it to restore the initial view.
Camera rotation changes only the view, independently of the U-layer recognition
offset. Gray means irrelevant; labeled centers establish the frame. All drawing
uses project-owned SwiftUI Canvas code with a 3D orthographic projection.

## Interaction and persistence

Select a completed phase to open the inspector's **Cases** tab automatically.
Cases are inline in the sidebar; no modal or Choose Case button is needed. Filter
by recognition group or search and click a diagram to save the case immediately.
The selected case has a larger interactive preview. Clear, slot changes, and U
orientation changes use the existing persistence path and undo stack. Timing and
notes remain in **Overview**. Two-look phases show only the applicable step.

The inspector has one native scroll view. Grid cells display 2x raster thumbnails
from a bounded actor-owned cache keyed by case ID and target slot. Cache misses
render using Core Graphics on the cache actor, away from the main actor. Canceled
cell tasks cannot publish stale images after slot changes. Grid thumbnails have
no drag/double-click recognizers. Only the selected preview uses live rendering.
An equatable case-control boundary prevents unrelated playback time updates from
invalidating the case browser; catalog families are indexed once.

`SolveSegment.caseSelection` is optional and contains only `caseID`, optional
`recognitionTurns`, and optional `slot`. Existing files without this property
still decode. Legacy `caseLabel` text stays a separate note; it is never silently
matched to a possibly ambiguous case. Unknown future IDs round-trip and display
as unavailable, with an option to clear or replace. Boundary edits preserve the
selection. Renaming a catalog label cannot change saved IDs.

Existing template changes reset phase segmentation (and therefore its case tags)
after the app's existing confirmation. A case remains intact while its segment
exists, including when its saved phase title changes. No attempt is made to
transfer tags onto newly created segments with different temporal meaning.

Future analytics can group segment duration and interval annotations by `caseID`,
using optional slot/view fields as additional dimensions. Analytics are not added
here.

## Validation strategy and handoff

The app is built when needed to launch it for the maintainer. Automated tests and
visual/performance verification are left to the maintainer as requested. The following checks are provided
for the maintainer to execute:

```sh
sh scripts/test-case-catalog.sh
sh scripts/test-phase-templates.sh
sh scripts/test-issue-tags.sh
sh scripts/build.sh
```

The catalog checks cover independent expected family counts, duplicate rotation
orbits, legal orientation sums/permutation parity, stable ID fixtures, mirror
separation, exact phase filtering, legacy decoding, unknown IDs, and clearing.
The checks also pin the derived last-layer names (every PLL named, Sune/Ua
fixtures, all OCLL keys present). They cannot prove that the drawings are correct.

Manual review should cover:

1. Compare last-layer symbol placement for dot/line/L, Sune/Anti-Sune, and all seven
   corner patterns against a physical cube with any cross color. Compare Ua/Ub/H/Z with solved corners.
2. Enumerate basic pair positions with a physical target corner/edge, especially
   flipped slot edges and twisted slot corners; confirm all 41 nontrivial cases.
3. Inspect full PLL patterns under starting/final U turns; confirm all 21 orbits.
4. Check every 3D face against the documented facelet coordinates. Exercise all
   four target slots, camera dragging, and recorded/unrecorded U views. Compare
   F2L 1–41 with the reference numbering, especially cases 25–30.
5. Select/change/clear in every template; check undo/redo, restart persistence,
   timing edits, notes, template reset, skip versus untagged, and unavailable IDs.
6. Repeat recognition with a different front color and cross color; no orientation
   entry should be needed. Sidebar search/group browsing, no-result state, keyboard focus, contrast, and
   layout at the minimum supported window size. Scroll during playback and after
   switching slots, and compare initial versus cached thumbnail scrolling.

To change an OLL number or PLL name, edit the algorithm tables in
`scripts/generate-ll-names.py`, run it, and paste the printed tables into
`LastLayerNames`. Its assertions must pass first.
