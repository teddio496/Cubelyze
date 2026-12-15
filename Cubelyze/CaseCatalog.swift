import Foundation

/// Partial cubie descriptors: omitted pieces are deliberately irrelevant to recognition.
enum CaseState: Hashable {
    case orientation(corners: [Int], edges: [Int])
    case permutation(corners: [Int], edges: [Int])
    case pair(corner: Int, twist: Int, edge: Int, flip: Int)

    var key: String {
        switch self {
        case let .orientation(c, e): return "o" + c.map(String.init).joined() + "-" + e.map(String.init).joined()
        case let .permutation(c, e): return "p" + c.map(String.init).joined() + "-" + e.map(String.init).joined()
        case let .pair(c, t, e, f): return "c\(c)t\(t)e\(e)f\(f)"
        }
    }

    func turned(_ turns: Int) -> Self {
        let n = ((turns % 4) + 4) % 4
        func shift(_ values: [Int]) -> [Int] { (0..<4).map { values[($0 + 4 - n) % 4] } }
        switch self {
        case let .orientation(c, e): return .orientation(corners: shift(c), edges: shift(e))
        case let .permutation(c, e): return .permutation(corners: shift(c), edges: shift(e))
        case let .pair(c, t, e, f): return .pair(corner: c == 4 ? 4 : (c + n) % 4,
                                             twist: t, edge: e == 4 ? 4 : (e + n) % 4, flip: f)
        }
    }

    // PLL also disregards the final AUF, expressed as cyclic color relabeling.
    var normalized: Self {
        var variants = (0..<4).map { turned($0) }
        if case .permutation = self {
            variants = variants.flatMap { state -> [Self] in
                guard case let .permutation(c, e) = state else { return [] }
                return (0..<4).map { offset in
                    .permutation(corners: c.map { ($0 + offset) % 4 }, edges: e.map { ($0 + offset) % 4 })
                }
            }
        }
        return variants.min { $0.key < $1.key }!
    }
}

struct CubeCase: Identifiable {
    let id: String
    let family: String
    let name: String
    let group: String
    let aliases: [String]
    let state: CaseState
    let mask: Mask
    enum Mask { case orientation, permutation, pair, edgesOnly, cornersOnly }

    var referenceTurns: Int { family == "f2l" ? F2LNumbering.entries[state.key]?.turns ?? 0 : 0 }

    func matches(_ query: String) -> Bool {
        query.isEmpty || ([name, id, group] + aliases).contains { $0.localizedStandardContains(query) }
    }
}

enum CaseCatalog {
    static let phaseFamilies: [String: String] = [
        "f2l.1": "f2l", "f2l.2": "f2l", "f2l.3": "f2l", "f2l.4": "f2l",
        "oll": "oll", "pll": "pll", "oll.1": "oll.edges", "oll.2": "oll.corners",
        "pll.1": "pll.corners", "pll.2": "pll.edges"
    ]

    static func cases(for phaseID: String) -> [CubeCase] {
        guard let family = phaseFamilies[phaseID] else { return [] }
        return byFamily[family] ?? []
    }
    static func find(_ id: String) -> CubeCase? { byID[id] }
    static let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
    static let byFamily = Dictionary(grouping: all, by: \.family).mapValues { cases in
        cases.sorted { left, right in
            if left.family == "f2l" {
                return (F2LNumbering.entries[left.state.key]?.number ?? 0)
                    < (F2LNumbering.entries[right.state.key]?.number ?? 0)
            }
            // Conventionally named cases (OCLL, PLL letters) come before locally numbered patterns.
            if (left.group == "Skip") != (right.group == "Skip") { return left.group == "Skip" }
            if left.family.hasPrefix("oll"),
               let leftOLL = LastLayerNames.oll[String(left.state.key.dropFirst())],
               let rightOLL = LastLayerNames.oll[String(right.state.key.dropFirst())] { return leftOLL < rightOLL }
            let leftLocal = left.name.contains(" pattern "), rightLocal = right.name.contains(" pattern ")
            if leftLocal != rightLocal { return rightLocal }
            return left.name.localizedStandardCompare(right.name) == .orderedAscending
        }
    }

    static func permutations(_ values: [Int]) -> [[Int]] {
        if values.isEmpty { return [[]] }
        return values.flatMap { value in permutations(values.filter { $0 != value }).map { [value] + $0 } }
    }
    static func parity(_ values: [Int]) -> Int {
        values.indices.reduce(0) { total, i in
            total + values.indices.filter { $0 > i && values[i] > values[$0] }.count
        } % 2
    }

    static let all: [CubeCase] = {
        var result: [CubeCase] = []
        func add(_ family: String, _ name: String, _ group: String, _ state: CaseState,
                 _ mask: CubeCase.Mask, aliases: [String] = []) {
            result.append(CubeCase(id: "cfop.\(family).v1.\(state.key)", family: family,
                                   name: name, group: group, aliases: aliases, state: state, mask: mask))
        }
        var orientations = Set<CaseState>()
        for a in 0..<3 { for b in 0..<3 { for c in 0..<3 {
            let corners = [a, b, c, (9 - a - b - c) % 3]
            for bits in 0..<16 {
                let edges = (0..<4).map { (bits >> $0) & 1 }
                if edges.reduce(0, +) % 2 == 0 {
                    orientations.insert(CaseState.orientation(corners: corners, edges: edges).normalized)
                }
            }
        } } }
        let solvedOLL = CaseState.orientation(corners: [0, 0, 0, 0], edges: [0, 0, 0, 0])
        let oll = orientations.sorted { $0.key < $1.key }
        var ollNumber = 0
        var cornerNumber = 0
        for state in oll {
            guard case let .orientation(c, e) = state else { continue }
            let solved = state == solvedOLL
            if !solved { ollNumber += 1 }
            let orientedEdges = e.filter { $0 == 0 }.count
            let group = orientedEdges == 0 ? "Dot" : orientedEdges == 4 ? "Cross" :
                (e[0] == e[2] ? "Line" : "L shape")
            let local = "OLL pattern \(ollNumber)"
            let ocll = LastLayerNames.ocll[String(state.key.dropFirst())]
            let numbered = LastLayerNames.oll[String(state.key.dropFirst())].map { "OLL \($0)" }
            let name = solved ? "OLL skip" : ocll?.name ?? numbered ?? local
            // Earlier local pattern labels stay searchable; saved IDs never change.
            var aliases = solved ? [] : [local]
            if ocll != nil, let numbered { aliases += [numbered, "OCLL"] }
            add("oll", name, solved ? "Skip" : group, state, .orientation, aliases: aliases)
            if orientedEdges == 4 {
                if !solved { cornerNumber += 1 }
                add("oll.corners", solved ? "Corners oriented" : ocll?.name ?? "Corner pattern \(cornerNumber)",
                    solved ? "Skip" : "Orient corners", state, .orientation,
                    aliases: [local] + (ocll.map { ["OLL \($0.number)"] } ?? []))
            }
        }
        for (name, edges) in [("Dot", [1, 1, 1, 1]), ("L shape", [0, 0, 1, 1]),
                              ("Line", [0, 1, 0, 1]), ("Edges oriented", [0, 0, 0, 0])] {
            add("oll.edges", name, name == "Edges oriented" ? "Skip" : "Orient edges",
                CaseState.orientation(corners: [0, 0, 0, 0], edges: edges).normalized, .edgesOnly)
        }

        let permutations = CaseCatalog.permutations([0, 1, 2, 3])
        var pllStates = Set<CaseState>()
        for c in permutations { for e in permutations where parity(c) == parity(e) {
            pllStates.insert(CaseState.permutation(corners: c, edges: e).normalized)
        } }
        let solvedPLL = CaseState.permutation(corners: [0, 1, 2, 3], edges: [0, 1, 2, 3])
        var pllNumber = 0
        for state in pllStates.sorted(by: { $0.key < $1.key }) {
            guard case let .permutation(c, _) = state else { continue }
            let solved = state == solvedPLL
            if !solved { pllNumber += 1 }
            let local = "PLL pattern \(pllNumber)"
            let name = LastLayerNames.pll[String(state.key.dropFirst())]
            add("pll", solved ? "PLL skip / AUF only" : name.map { "\($0) perm" } ?? local,
                solved ? "Skip" : name.map(LastLayerNames.pllGroup) ?? "Corners and edges", state, .permutation,
                aliases: solved ? [] : [local] + (name.map { [$0] } ?? []))
        }
        // These descriptors intentionally ignore the pieces handled by the other look.
        for (name, corners) in [("Corners permuted", [0, 1, 2, 3]),
                                ("Adjacent corner swap", [1, 0, 2, 3]),
                                ("Diagonal corner swap", [2, 1, 0, 3])] {
            let edges = parity(corners) == 0 ? [0, 1, 2, 3] : [1, 0, 2, 3]
            add("pll.corners", name, name == "Corners permuted" ? "Skip" : "Permute corners",
                .permutation(corners: corners, edges: edges), .cornersOnly,
                aliases: name.hasPrefix("Adjacent") ? ["headlights"] : [])
        }
        for edges in [[0, 1, 2, 3], [1, 3, 2, 0], [3, 0, 2, 1], [2, 3, 0, 1], [1, 0, 3, 2]] {
            let state = CaseState.permutation(corners: [0, 1, 2, 3], edges: edges).normalized
            let name = LastLayerNames.pll[String(state.key.dropFirst())]
            add("pll.edges", name ?? "Edges permuted", name == nil ? "Skip" : "Permute edges", state, .permutation,
                aliases: name.map { ["\($0) perm"] } ?? [])
        }

        var pairs = Set<CaseState>()
        for c in 0..<5 { for t in 0..<3 { for e in 0..<5 { for f in 0..<2 {
            pairs.insert(CaseState.pair(corner: c, twist: t, edge: e, flip: f).normalized)
        } } } }
        var pairNumber = 0
        for state in pairs.sorted(by: { $0.key < $1.key }) {
            guard case let .pair(c, t, e, f) = state else { continue }
            let solved = c == 4 && t == 0 && e == 4 && f == 0
            if !solved { pairNumber += 1 }
            let group = c == 4 ? (e == 4 ? "Both in slot" : "Corner in slot") :
                (e == 4 ? "Edge in slot" : "Both on top")
            let reference = F2LNumbering.entries[state.key]
            add("f2l", solved ? "Pair solved" : reference.map { "F2L \($0.number)" } ?? "F2L pattern \(pairNumber)",
                solved ? "Skip" : reference?.group ?? group, state, .pair,
                aliases: ["F2L pattern \(pairNumber)", group])
        }
        return result
    }()
}

// Conventional last-layer names, derived by scripts/generate-ll-names.py from published
// algorithms run in a local simulator. Keys are normalized descriptor keys without the kind prefix.
// Display names only: persisted IDs never depend on them.
enum LastLayerNames {
    static let pll: [String: String] = [
        "0123-0231": "Ub", "0123-0312": "Ua", "0123-1032": "Z", "0123-2301": "H",
        "0132-0132": "Jb", "0132-0213": "Ja", "0132-0321": "F", "0132-1023": "Ra",
        "0132-1230": "Ab", "0132-1302": "Ga", "0132-2031": "Gb", "0132-2103": "T",
        "0132-2310": "Gd", "0132-3012": "Aa", "0132-3120": "Rb", "0132-3201": "Gc",
        "0321-0132": "Y", "0321-0213": "V", "0321-0321": "Na", "0321-1230": "E",
        "0321-2103": "Nb",
    ]
    static let ocll: [String: (name: String, number: Int)] = [
        "1212-0000": ("H", 21), "1122-0000": ("Pi", 22), "0021-0000": ("U", 23), "0012-0000": ("T", 24),
        "0102-0000": ("L", 25), "0111-0000": ("Anti-Sune", 26), "0222-0000": ("Sune", 27),
    ]
    /// Standard OLL numbers 1–57, derived and cross-checked by scripts/generate-ll-names.py.
    static let oll: [String: Int] = [
        "1212-1111": 1, "1122-1111": 2, "0222-1111": 3, "0111-1111": 4,
        "0222-0110": 5, "0111-0110": 6, "0222-0011": 7, "0111-1100": 8,
        "0111-1001": 9, "0222-1001": 10, "0222-1100": 11, "0111-0011": 12,
        "0222-0101": 13, "0111-1010": 14, "0222-1010": 15, "0111-0101": 16,
        "0102-1111": 17, "0021-1111": 18, "0012-1111": 19, "0000-1111": 20,
        "1212-0000": 21, "1122-0000": 22, "0021-0000": 23, "0012-0000": 24,
        "0102-0000": 25, "0111-0000": 26, "0222-0000": 27, "0000-0011": 28,
        "0012-1100": 29, "0012-1001": 30, "0012-0110": 31, "0012-0011": 32,
        "0012-0101": 33, "0012-1010": 34, "0102-0110": 35, "0102-0011": 36,
        "0102-1001": 37, "0102-1100": 38, "0102-0101": 39, "0102-1010": 40,
        "0021-1001": 41, "0021-1100": 42, "0021-0110": 43, "0021-0011": 44,
        "0021-0101": 45, "0021-1010": 46, "1122-1100": 47, "1122-0110": 48,
        "1122-0011": 49, "1122-1001": 50, "1122-1010": 51, "1122-0101": 52,
        "1212-0110": 53, "1212-0011": 54, "1212-0101": 55, "1212-1010": 56,
        "0000-0101": 57,
    ]
    static func pllGroup(_ name: String) -> String {
        switch name {
        case "Ua", "Ub", "H", "Z": return "Edges only"
        case "Aa", "Ab", "E": return "Corners only"
        case "V", "Y", "Na", "Nb": return "Diagonal swap"
        default: return "Adjacent swap"
        }
    }
}

// Numeric aliases derived from SpeedCubeDB setup moves using our own geometry.
// Persisted v1 descriptor IDs stay unchanged. See scripts/generate-f2l-numbering.py.
enum F2LNumbering {
    struct Entry {
        let number: Int
        let turns: Int
        let group: String
    }
    static let entries: [String: Entry] = [
        "c0t2e3f0": Entry(number: 1, turns: 0, group: "Free Pairs"),
        "c0t1e0f1": Entry(number: 2, turns: 0, group: "Free Pairs"),
        "c0t2e1f1": Entry(number: 3, turns: 0, group: "Free Pairs"),
        "c0t1e2f0": Entry(number: 4, turns: 0, group: "Free Pairs"),
        "c0t2e2f0": Entry(number: 5, turns: 0, group: "Disconnected Pairs"),
        "c0t1e1f1": Entry(number: 6, turns: 0, group: "Disconnected Pairs"),
        "c0t2e1f0": Entry(number: 7, turns: 0, group: "Disconnected Pairs"),
        "c0t1e2f1": Entry(number: 8, turns: 0, group: "Disconnected Pairs"),
        "c0t2e2f1": Entry(number: 9, turns: 0, group: "Disconnected Pairs"),
        "c0t1e1f0": Entry(number: 10, turns: 0, group: "Disconnected Pairs"),
        "c0t2e3f1": Entry(number: 11, turns: 0, group: "Connected Pairs"),
        "c0t1e0f0": Entry(number: 12, turns: 0, group: "Connected Pairs"),
        "c0t2e0f1": Entry(number: 13, turns: 0, group: "Connected Pairs"),
        "c0t1e3f0": Entry(number: 14, turns: 0, group: "Connected Pairs"),
        "c0t2e0f0": Entry(number: 15, turns: 0, group: "Connected Pairs"),
        "c0t1e3f1": Entry(number: 16, turns: 0, group: "Connected Pairs"),
        "c0t0e3f0": Entry(number: 17, turns: 0, group: "Connected Pairs"),
        "c0t0e0f1": Entry(number: 18, turns: 0, group: "Connected Pairs"),
        "c0t0e2f0": Entry(number: 19, turns: 0, group: "Disconnected Pairs"),
        "c0t0e1f1": Entry(number: 20, turns: 0, group: "Disconnected Pairs"),
        "c0t0e1f0": Entry(number: 21, turns: 0, group: "Disconnected Pairs"),
        "c0t0e2f1": Entry(number: 22, turns: 0, group: "Disconnected Pairs"),
        "c0t0e0f0": Entry(number: 23, turns: 0, group: "Connected Pairs"),
        "c0t0e3f1": Entry(number: 24, turns: 0, group: "Connected Pairs"),
        "c4t0e0f0": Entry(number: 25, turns: 3, group: "Corner In Slot"),
        "c4t0e0f1": Entry(number: 26, turns: 0, group: "Corner In Slot"),
        "c4t1e0f0": Entry(number: 27, turns: 3, group: "Corner In Slot"),
        "c4t2e0f1": Entry(number: 28, turns: 0, group: "Corner In Slot"),
        "c4t1e0f1": Entry(number: 29, turns: 0, group: "Corner In Slot"),
        "c4t2e0f0": Entry(number: 30, turns: 3, group: "Corner In Slot"),
        "c0t0e4f1": Entry(number: 31, turns: 0, group: "Edge In Slot"),
        "c0t0e4f0": Entry(number: 32, turns: 0, group: "Edge In Slot"),
        "c0t2e4f0": Entry(number: 33, turns: 0, group: "Edge In Slot"),
        "c0t1e4f0": Entry(number: 34, turns: 0, group: "Edge In Slot"),
        "c0t2e4f1": Entry(number: 35, turns: 0, group: "Edge In Slot"),
        "c0t1e4f1": Entry(number: 36, turns: 0, group: "Edge In Slot"),
        "c4t0e4f1": Entry(number: 37, turns: 0, group: "Pieces In Slot"),
        "c4t1e4f0": Entry(number: 38, turns: 0, group: "Pieces In Slot"),
        "c4t2e4f0": Entry(number: 39, turns: 0, group: "Pieces In Slot"),
        "c4t1e4f1": Entry(number: 40, turns: 0, group: "Pieces In Slot"),
        "c4t2e4f1": Entry(number: 41, turns: 0, group: "Pieces In Slot"),
    ]
}
