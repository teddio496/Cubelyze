import Foundation

/// Physical sticker colors. Faces are identified by their center, never by a fixed color.
enum CubeColor: Int, CaseIterable, Codable {
    case white, yellow, green, blue, red, orange

    var letter: Character { Array("wygbro")[rawValue] }
    var name: String { ["white", "yellow", "green", "blue", "red", "orange"][rawValue] }
    var opposite: CubeColor { [.yellow, .white, .blue, .green, .orange, .red][rawValue] }
    /// Direction of this color's face on a cube held white up, green front (WCA scrambling orientation).
    fileprivate var referenceNormal: SIMD3<Int> {
        [SIMD3(0, 1, 0), SIMD3(0, -1, 0), SIMD3(0, 0, 1), SIMD3(0, 0, -1), SIMD3(1, 0, 0), SIMD3(-1, 0, 0)][rawValue]
    }

    init?(name: String) {
        let value = name.trimmingCharacters(in: .whitespaces).lowercased()
        guard let first = value.first,
              let index = Array("wygbro").firstIndex(of: first),
              value.count == 1 || Self.allCases[index].name == value else { return nil }
        self = Self.allCases[index]
    }
}

/// How the solver holds the cube: the colors of the up and front centers.
struct CubeOrientation: Codable, Equatable {
    var up: CubeColor
    var front: CubeColor
    static let wca = CubeOrientation(up: .white, front: .green)
    var isValid: Bool { up != front && up.opposite != front }
}

/// One quarter-turn-metric token in the solver's current grip: faces, slices, wide moves and rotations.
struct CubeMove: Hashable {
    let base: Character
    /// 1, 2 or -1 (prime).
    let amount: Int
    let axis: Int
    let layers: ClosedRange<Int>
    /// Signed number of -90° steps about +axis.
    let steps: Int

    var isRotation: Bool { "xyz".contains(base) }
    var notation: String {
        let face = base.isLowercase && !isRotation ? base.uppercased() + "w" : String(base)
        return face + (amount == 2 ? "2" : amount == -1 ? "'" : "")
    }
    /// Visual angle of the whole turn, radians about +axis.
    var angle: Double { -Double(steps) * .pi / 2 }
    var inverse: CubeMove { CubeMove(base: base, amount: amount == 2 ? 2 : -amount)! }
    /// Two moves of the same layers and axis merge visually and in counts.
    func affects(_ position: SIMD3<Int>) -> Bool { layers.contains(position[axis]) }

    private static let table: [Character: (axis: Int, layers: ClosedRange<Int>, clockwise: Int)] = [
        "R": (0, 1...1, 1), "L": (0, -1...(-1), -1), "M": (0, 0...0, -1), "r": (0, 0...1, 1), "l": (0, -1...0, -1), "x": (0, -1...1, 1),
        "U": (1, 1...1, 1), "D": (1, -1...(-1), -1), "E": (1, 0...0, -1), "u": (1, 0...1, 1), "d": (1, -1...0, -1), "y": (1, -1...1, 1),
        "F": (2, 1...1, 1), "B": (2, -1...(-1), -1), "S": (2, 0...0, 1), "f": (2, 0...1, 1), "b": (2, -1...0, -1), "z": (2, -1...1, 1),
    ]

    init?(base: Character, amount: Int) {
        guard let entry = Self.table[base], [1, 2, -1].contains(amount) else { return nil }
        self.base = base; self.amount = amount
        axis = entry.axis; layers = entry.layers
        steps = entry.clockwise * amount
    }

    /// Accepts R, R', R2, R2', Rw, r, M, x … and typographic apostrophes.
    init?(_ token: String) {
        var text = token.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "′", with: "'")
        guard var base = text.first else { return nil }
        text.removeFirst()
        if text.first == "w", "RLUDFB".contains(base) { base = Character(base.lowercased()); text.removeFirst() }
        let amount: Int
        switch text {
        case "": amount = 1
        case "'": amount = -1
        case "2", "2'", "'2": amount = 2
        case "3": amount = -1
        default: return nil
        }
        self.init(base: base, amount: amount)
    }

    static func sequence(_ text: String) throws -> [CubeMove] {
        try text.split(whereSeparator: { $0.isWhitespace || $0 == "," || $0 == "(" || $0 == ")" }).map { token in
            guard let move = CubeMove(String(token)) else { throw CubeError.badMove(String(token)) }
            return move
        }
    }

    static func notation(_ moves: [CubeMove]) -> String { moves.map(\.notation).joined(separator: " ") }
    static func inverse(_ moves: [CubeMove]) -> [CubeMove] { moves.reversed().map(\.inverse) }
}

enum CubeError: LocalizedError, Equatable {
    case badMove(String)
    case badFacelets(String)
    var errorDescription: String? {
        switch self {
        case .badMove(let token): return "“\(token)” is not a cube move."
        case .badFacelets(let reason): return "Invalid facelets: \(reason)"
        }
    }
}

/// Sticker state in the solver's grip. Slots follow the URFDLB facelet order, each face read
/// row by row as viewed head-on (U top edge toward B, D top edge toward F, sides top edge toward U).
struct CubeState: Equatable {
    var stickers: [CubeColor]

    struct Slot { let position: SIMD3<Int>; let normal: SIMD3<Int> }

    static let faceNormals = [SIMD3(0, 1, 0), SIMD3(1, 0, 0), SIMD3(0, 0, 1), SIMD3(0, -1, 0), SIMD3(-1, 0, 0), SIMD3(0, 0, -1)]
    static let faceLetters = Array("URFDLB")

    static let slots: [Slot] = (0..<54).map { index in
        let face = index / 9, row = index % 9 / 3, col = index % 3
        let position: SIMD3<Int>
        switch face {
        case 0: position = SIMD3(col - 1, 1, row - 1)
        case 1: position = SIMD3(1, 1 - row, 1 - col)
        case 2: position = SIMD3(col - 1, 1 - row, 1)
        case 3: position = SIMD3(col - 1, -1, 1 - row)
        case 4: position = SIMD3(-1, 1 - row, col - 1)
        default: position = SIMD3(1 - col, 1 - row, -1)
        }
        return Slot(position: position, normal: faceNormals[face])
    }
    private static let slotIndex: [SIMD3<Int>: [SIMD3<Int>: Int]] = {
        var result: [SIMD3<Int>: [SIMD3<Int>: Int]] = [:]
        for (index, slot) in slots.enumerated() { result[slot.position, default: [:]][slot.normal] = index }
        return result
    }()

    static func rotate(_ v: SIMD3<Int>, axis: Int) -> SIMD3<Int> {
        switch axis {
        case 0: return SIMD3(v.x, v.z, -v.y)
        case 1: return SIMD3(-v.z, v.y, v.x)
        default: return SIMD3(v.y, -v.x, v.z)
        }
    }

    private struct PermutationKey: Hashable { let axis: Int; let low: Int; let high: Int; let quarters: Int }
    private static let permutationLock = NSLock()
    nonisolated(unsafe) private static var permutations: [PermutationKey: [Int]] = [:]

    /// destination[i] is where the sticker in slot i moves.
    private static func permutation(for move: CubeMove) -> [Int] {
        let quarters = ((move.steps % 4) + 4) % 4
        let key = PermutationKey(axis: move.axis, low: move.layers.lowerBound, high: move.layers.upperBound, quarters: quarters)
        permutationLock.lock(); defer { permutationLock.unlock() }
        if let cached = permutations[key] { return cached }
        let result = slots.enumerated().map { index, slot -> Int in
            guard move.affects(slot.position) else { return index }
            var position = slot.position, normal = slot.normal
            for _ in 0..<quarters {
                position = rotate(position, axis: move.axis)
                normal = rotate(normal, axis: move.axis)
            }
            return slotIndex[position]![normal]!
        }
        permutations[key] = result
        return result
    }

    static func solved(_ orientation: CubeOrientation = .wca) -> CubeState {
        let right = orientation.up.referenceNormal.cross(orientation.front.referenceNormal)
        let rightColor = CubeColor.allCases.first { $0.referenceNormal == right } ?? .red
        let faces: [CubeColor] = [orientation.up, rightColor, orientation.front,
                                  orientation.up.opposite, rightColor.opposite, orientation.front.opposite]
        return CubeState(stickers: (0..<54).map { faces[$0 / 9] })
    }

    /// 54 color letters (w y g b r o) in URFDLB order; face letters URFDLB are read in the WCA scheme.
    init(facelets: String) throws {
        let text = facelets.filter { !$0.isWhitespace }
        guard text.count == 54 else { throw CubeError.badFacelets("expected 54 stickers, found \(text.count)") }
        let wca = CubeState.solved()
        stickers = try text.map { character in
            if let face = Self.faceLetters.firstIndex(of: character) { return wca.stickers[face * 9 + 4] }
            guard let color = CubeColor(name: String(character)) else { throw CubeError.badFacelets("unknown color “\(character)”") }
            return color
        }
        for color in CubeColor.allCases where stickers.filter({ $0 == color }).count != 9 {
            throw CubeError.badFacelets("\(color.name) appears \(stickers.filter { $0 == color }.count) times")
        }
    }

    init(stickers: [CubeColor]) { self.stickers = stickers }

    var facelets: String { String(stickers.map(\.letter)) }

    func applying(_ move: CubeMove) -> CubeState {
        let destination = Self.permutation(for: move)
        var result = stickers
        for index in 0..<54 { result[destination[index]] = stickers[index] }
        return CubeState(stickers: result)
    }

    func applying(_ moves: [CubeMove]) -> CubeState { moves.reduce(self) { $0.applying($1) } }

    // MARK: Reading

    func color(at position: SIMD3<Int>, normal: SIMD3<Int>) -> CubeColor {
        stickers[Self.slotIndex[position]![normal]!]
    }
    func center(_ normal: SIMD3<Int>) -> CubeColor { color(at: normal, normal: normal) }
    func normal(of color: CubeColor) -> SIMD3<Int> { Self.faceNormals.first { center($0) == color }! }
    var orientation: CubeOrientation { CubeOrientation(up: center(SIMD3(0, 1, 0)), front: center(SIMD3(0, 0, 1))) }

    static func normals(of position: SIMD3<Int>) -> [SIMD3<Int>] {
        (0..<3).compactMap { axis in
            guard position[axis] != 0 else { return nil }
            var normal = SIMD3(0, 0, 0); normal[axis] = position[axis]; return normal
        }
    }

    func isSolved(_ position: SIMD3<Int>) -> Bool {
        Self.normals(of: position).allSatisfy { color(at: position, normal: $0) == center($0) }
    }
    var isSolved: Bool {
        for index in 0..<54 where stickers[index] != stickers[index / 9 * 9 + 4] { return false }
        return true
    }

    private static func tangents(_ normal: SIMD3<Int>) -> [SIMD3<Int>] {
        faceNormals.filter { $0 != normal && $0 != SIMD3(0, 0, 0) &- normal }
    }

    func crossSolved(_ color: CubeColor) -> Bool {
        let bottom = normal(of: color)
        return Self.tangents(bottom).allSatisfy { isSolved(bottom &+ $0) }
    }

    /// Solved F2L slots for a cross color, as horizontal slot vectors (e.g. right+front).
    func solvedPairs(_ color: CubeColor) -> [SIMD3<Int>] {
        let bottom = normal(of: color)
        return Self.slotVectors(bottom).filter { isSolved(bottom &+ $0) && isSolved($0) }
    }

    static func slotVectors(_ bottom: SIMD3<Int>) -> [SIMD3<Int>] {
        let sides = tangents(bottom)
        var result: [SIMD3<Int>] = []
        for a in sides { for b in sides where a.dot(b) == 0 && a.x * 4 + a.y * 2 + a.z < b.x * 4 + b.y * 2 + b.z {
            result.append(a &+ b)
        } }
        return result
    }

    func f2lSolved(_ color: CubeColor) -> Bool { crossSolved(color) && solvedPairs(color).count == 4 }

    func lastLayerEdgesOriented(_ color: CubeColor) -> Bool {
        let top = SIMD3(0, 0, 0) &- normal(of: color)
        return Self.tangents(top).allSatisfy { self.color(at: top &+ $0, normal: top) == center(top) }
    }

    func lastLayerOriented(_ color: CubeColor) -> Bool {
        let top = SIMD3(0, 0, 0) &- normal(of: color)
        let face = Self.faceNormals.firstIndex(of: top)!
        for index in face * 9..<face * 9 + 9 where stickers[index] != stickers[face * 9 + 4] { return false }
        return true
    }

    /// Last-layer corners permuted relative to each other (solved after some AUF).
    func lastLayerCornersPermuted(_ color: CubeColor) -> Bool {
        let top = SIMD3(0, 0, 0) &- normal(of: color)
        guard let move = CubeState.faceMove(normal: top) else { return false }
        let corners = Self.slotVectors(top).map { top &+ $0 }
        var state = self
        for _ in 0..<4 {
            if corners.allSatisfy({ state.isSolved($0) }) { return true }
            state = state.applying(move)
        }
        return false
    }

    static func faceMove(normal: SIMD3<Int>) -> CubeMove? {
        guard let index = faceNormals.firstIndex(of: normal) else { return nil }
        return CubeMove(String(faceLetters[index]))
    }

    /// Whole-cube rotations that bring `color` to D; the y-component is left to the caller.
    func rotatedToBottom(_ color: CubeColor) -> (state: CubeState, rotation: [CubeMove]) {
        for first in ["", "x", "x2", "x'", "z", "z'"] {
            let moves = (try? CubeMove.sequence(first)) ?? []
            let candidate = applying(moves)
            if candidate.center(SIMD3(0, -1, 0)) == color { return (candidate, moves) }
        }
        return (self, [])
    }

    /// Text net for the reconstruction tool: each face row by row as viewed head-on.
    var net: String {
        let names = ["U (top edge toward B)", "R", "F", "D (top edge toward F)", "L", "B"]
        return (0..<6).map { face in
            let rows = (0..<3).map { row in String((0..<3).map { stickers[face * 9 + row * 3 + $0].letter }) }
            return "\(Self.faceLetters[face]): \(rows.joined(separator: " "))   \(names[face])"
        }.joined(separator: "\n")
    }
}

extension SIMD3 where Scalar == Int {
    func cross(_ o: SIMD3<Int>) -> SIMD3<Int> { SIMD3(y * o.z - z * o.y, z * o.x - x * o.z, x * o.y - y * o.x) }
    func dot(_ o: SIMD3<Int>) -> Int { x * o.x + y * o.y + z * o.z }
}

// MARK: - CFOP phase detection

/// A detected phase: `endIndex` counts turns applied when the phase completes.
struct DetectedPhase: Equatable {
    let phaseID: String
    let startIndex: Int
    let endIndex: Int
    let caseID: String?
    let slot: String?
}

enum CFOPAnalyzer {
    /// The cross color: the color whose first two layers finish first; ties go to the final bottom color.
    static func crossColor(states: [CubeState]) -> CubeColor? {
        guard let last = states.last else { return nil }
        let preferred = last.center(SIMD3(0, -1, 0))
        var best: (index: Int, color: CubeColor)?
        for color in [preferred] + CubeColor.allCases.filter({ $0 != preferred }) {
            guard let index = states.firstIndex(where: { $0.f2lSolved(color) }) else { continue }
            if best == nil || index < best!.index { best = (index, color) }
        }
        return best?.color
    }

    static func isComplete(_ phaseID: String, _ state: CubeState, _ color: CubeColor) -> Bool {
        switch phaseID {
        case "cross": return state.crossSolved(color)
        case "xcross": return state.crossSolved(color) && !state.solvedPairs(color).isEmpty
        case "f2l.1", "f2l.2", "f2l.3", "f2l.4":
            return state.crossSolved(color) && state.solvedPairs(color).count >= Int(phaseID.suffix(1))!
        case "oll.1": return state.f2lSolved(color) && state.lastLayerEdgesOriented(color)
        case "oll", "oll.2": return state.f2lSolved(color) && state.lastLayerOriented(color)
        case "pll.1": return state.f2lSolved(color) && state.lastLayerOriented(color) && state.lastLayerCornersPermuted(color)
        case "pll", "pll.2": return state.isSolved
        default: return false
        }
    }

    /// Detects as many phases of the template as `states` prove, in order. States are S0…Sn,
    /// with Sk the cube after k turns. Each phase ends the first time its goal holds; F2L inserts
    /// may break the cross briefly, which does not reopen an earlier phase.
    static func detect(states: [CubeState], phases: [String], crossColor: CubeColor? = nil) -> [DetectedPhase] {
        guard let color = crossColor ?? self.crossColor(states: states) else { return [] }
        var result: [DetectedPhase] = []
        var previous = 0
        for phaseID in phases {
            guard let end = states.indices.first(where: { $0 >= previous && isComplete(phaseID, states[$0], color) }) else { break }
            let (caseID, slot) = recognize(phaseID, start: states[previous], end: states[end], color: color)
            result.append(DetectedPhase(phaseID: phaseID, startIndex: previous, endIndex: end, caseID: caseID, slot: slot))
            previous = end
        }
        return result
    }

    // MARK: Case recognition (same descriptors as CaseCatalog and scripts/generate-*.py)

    static func recognize(_ phaseID: String, start: CubeState, end: CubeState, color: CubeColor) -> (String?, String?) {
        let family = CaseCatalog.phaseFamilies[phaseID]
        guard let family else { return (nil, nil) }
        let oriented = start.rotatedToBottom(color).state
        switch family {
        case "oll", "oll.corners":
            let (_, ct, _, et) = lastLayer(oriented)
            return (find(family, .orientation(corners: ct, edges: et).normalized), nil)
        case "oll.edges":
            let (_, _, _, et) = lastLayer(oriented)
            return (find(family, .orientation(corners: [0, 0, 0, 0], edges: et).normalized), nil)
        case "pll", "pll.edges":
            let (c, _, e, _) = lastLayer(oriented)
            return (find(family, .permutation(corners: c, edges: e).normalized), nil)
        case "pll.corners":
            let (c, _, _, _) = lastLayer(oriented)
            let key = cornerClass(c)
            let match = CaseCatalog.byFamily["pll.corners"]?.first { candidate in
                if case let .permutation(corners, _) = candidate.state { return cornerClass(corners) == key }
                return false
            }
            return (match?.id, nil)
        case "f2l":
            return recognizePair(start: start, end: end, color: color)
        default:
            return (nil, nil)
        }
    }

    private static func find(_ family: String, _ state: CaseState) -> String? {
        CaseCatalog.byFamily[family]?.first { $0.state == state }?.id
    }

    private static func cornerClass(_ corners: [Int]) -> String {
        var keys: [String] = []
        for shift in 0..<4 {
            let shifted = (0..<4).map { corners[($0 + 4 - shift) % 4] }
            for offset in 0..<4 { keys.append(shifted.map { String(($0 + offset) % 4) }.joined()) }
        }
        return keys.min()!
    }

    private static let up = SIMD3(0, 1, 0), right = SIMD3(1, 0, 0), front = SIMD3(0, 0, 1)
    private static let down = SIMD3(0, -1, 0), left = SIMD3(-1, 0, 0), back = SIMD3(0, 0, -1)

    /// Corner ids/twists and edge ids/flips of the U layer, cross on D (Python `last_layer`).
    static func lastLayer(_ state: CubeState) -> ([Int], [Int], [Int], [Int]) {
        let cornerSlots = [[up, right, front], [up, front, left], [up, left, back], [up, back, right]]
        let edgeSlots = [[up, front], [up, left], [up, back], [up, right]]
        func read(_ slots: [[SIMD3<Int>]]) -> ([Int], [Int]) {
            var ids: [Int] = [], twists: [Int] = []
            for faces in slots {
                let position = faces.reduce(SIMD3(0, 0, 0), &+)
                let colors = faces.map { state.color(at: position, normal: $0) }
                twists.append(colors.firstIndex(of: state.center(up)) ?? 0)
                ids.append(slots.firstIndex { Set($0.map(state.center)) == Set(colors) } ?? 0)
            }
            return (ids, twists)
        }
        let (c, ct) = read(cornerSlots)
        let (e, et) = read(edgeSlots)
        return (c, ct, e, et)
    }

    /// F2L pair descriptor for the slot this phase solves, read with that slot at front-right.
    static func recognizePair(start: CubeState, end: CubeState, color: CubeColor) -> (String?, String?) {
        let before = Set(start.solvedPairs(color)), after = end.solvedPairs(color)
        guard let target = after.first(where: { !before.contains($0) }) else { return (nil, nil) }
        // Slot name relative to the grip at phase start, when the cross is already on the bottom.
        var slot: String?
        if start.normal(of: color) == down {
            slot = [SIMD3(1, 0, 1): "FR", SIMD3(-1, 0, 1): "FL", SIMD3(-1, 0, -1): "BL", SIMD3(1, 0, -1): "BR"][target]
        }
        // Put the cross on D, then turn y until the target slot is front-right.
        let (bottom, rotation) = start.rotatedToBottom(color)
        var slotVector = rotation.reduce(target) { vector, move in
            var v = vector
            for _ in 0..<(((move.steps % 4) + 4) % 4) { v = CubeState.rotate(v, axis: move.axis) }
            return v
        }
        var state = bottom
        let y = CubeMove("y")!
        for _ in 0..<4 where slotVector != SIMD3(1, 0, 1) {
            state = state.applying(y)
            slotVector = CubeState.rotate(slotVector, axis: 1)
        }
        let cornerSlots = [[up, right, front], [up, front, left], [up, left, back], [up, back, right], [down, front, right]]
        let edgeSlots = [[up, front], [up, left], [up, back], [up, right], [front, right]]
        let d = state.center(down), f = state.center(front), r = state.center(right)
        func locate(_ slots: [[SIMD3<Int>]], colors: Set<CubeColor>) -> (Int, [SIMD3<Int>])? {
            for (index, faces) in slots.enumerated() {
                let position = faces.reduce(SIMD3(0, 0, 0), &+)
                if Set(faces.map { state.color(at: position, normal: $0) }) == colors { return (index, faces) }
            }
            return nil
        }
        guard let (c, cornerFaces) = locate(cornerSlots, colors: [d, f, r]),
              let (e, edgeFaces) = locate(edgeSlots, colors: [f, r]) else { return (nil, slot) }
        let cornerPosition = cornerFaces.reduce(SIMD3(0, 0, 0), &+), edgePosition = edgeFaces.reduce(SIMD3(0, 0, 0), &+)
        guard let t = cornerFaces.firstIndex(where: { state.color(at: cornerPosition, normal: $0) == d }),
              let flip = edgeFaces.firstIndex(where: { state.color(at: edgePosition, normal: $0) == f }) else { return (nil, slot) }
        return (find("f2l", CaseState.pair(corner: c, twist: t, edge: e, flip: flip).normalized), slot)
    }
}
