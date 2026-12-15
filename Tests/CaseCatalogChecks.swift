import Foundation

@main
struct CaseCatalogChecks {
    static func main() throws {
        // Counts include an explicit solved/skip entry. These are independent
        // combinatorial expectations, not snapshots of the generated catalog.
        let expected = ["f2l": 42, "oll": 58, "pll": 22, "oll.edges": 4,
                        "oll.corners": 8, "pll.corners": 3, "pll.edges": 5]
        for (family, count) in expected {
            let cases = CaseCatalog.all.filter { $0.family == family }
            precondition(cases.count == count, "Incorrect size: \(family)")
            precondition(Set(cases.map { $0.state.normalized.key }).count == count,
                         "Equivalent cases duplicated: \(family)")
        }
        precondition(Set(CaseCatalog.all.map(\.id)).count == CaseCatalog.all.count)
        for item in CaseCatalog.all {
            precondition(CaseCatalog.find(item.id)?.state == item.state)
            for turns in 0..<4 {
                precondition(item.state.turned(turns).normalized == item.state.normalized)
            }
            precondition(item.state.turned(4) == item.state)
            switch item.state {
            case let .orientation(c, e):
                precondition(c.count == 4 && e.count == 4)
                precondition(c.allSatisfy { (0..<3).contains($0) } && c.reduce(0, +) % 3 == 0)
                precondition(e.allSatisfy { (0..<2).contains($0) } && e.reduce(0, +) % 2 == 0)
            case let .permutation(c, e):
                precondition(c.sorted() == [0, 1, 2, 3] && e.sorted() == [0, 1, 2, 3])
                precondition(CaseCatalog.parity(c) == CaseCatalog.parity(e))
            case let .pair(c, t, e, f):
                precondition((0..<5).contains(c) && (0..<5).contains(e))
                precondition((0..<3).contains(t) && (0..<2).contains(f))
            }
        }
        // U rotations are equivalent, but mirrored corner twists remain distinct.
        let sune = CaseState.orientation(corners: [0, 1, 1, 1], edges: [0, 0, 0, 0])
        let antiSune = CaseState.orientation(corners: [0, 2, 2, 2], edges: [0, 0, 0, 0])
        precondition(sune.normalized != antiSune.normalized)
        precondition(CaseCatalog.find("cfop.oll.v1.o0111-0000")?.state == sune)
        // Names derived by scripts/generate-ll-names.py (Sune is the case R U R' U R U2 R' solves).
        precondition(CaseCatalog.find("cfop.oll.v1.o0222-0000")?.name == "Sune")
        precondition(CaseCatalog.find("cfop.oll.v1.o0111-0000")?.name == "Anti-Sune")
        precondition(CaseCatalog.find("cfop.oll.corners.v1.o0222-0000")?.name == "Sune")
        precondition(CaseCatalog.find("cfop.pll.edges.v1.p0123-0312")?.name == "Ua")
        precondition(CaseCatalog.find("cfop.pll.v1.p0123-0312")?.name == "Ua perm")
        let pllNames = CaseCatalog.cases(for: "pll").filter { $0.group != "Skip" }.map(\.name)
        precondition(Set(pllNames).count == 21 && pllNames.allSatisfy { $0.hasSuffix(" perm") },
                     "Every PLL has a conventional name")
        precondition(Set(LastLayerNames.pll.values).count == 21)
        for key in LastLayerNames.pll.keys { precondition(CaseCatalog.find("cfop.pll.v1.p" + key) != nil) }
        for key in LastLayerNames.ocll.keys { precondition(CaseCatalog.find("cfop.oll.v1.o" + key) != nil) }
        // Standard OLL numbers: all 57, one per catalog case, OCLL numbers consistent.
        precondition(LastLayerNames.oll.count == 57 && Set(LastLayerNames.oll.values) == Set(1...57))
        for (key, number) in LastLayerNames.oll {
            precondition(CaseCatalog.find("cfop.oll.v1.o" + key) != nil, "OLL \(number) key exists")
        }
        for (key, value) in LastLayerNames.ocll { precondition(LastLayerNames.oll[key] == value.number) }
        let ollCases = CaseCatalog.cases(for: "oll")
        precondition(ollCases.first?.name == "OLL skip")
        precondition(ollCases.dropFirst().map { LastLayerNames.oll[String($0.state.key.dropFirst())] } == (1...57).map { $0 },
                     "OLL cases sort by standard number")
        precondition(!ollCases.contains { $0.name.contains(" pattern ") })
        // Independent spot checks: F R U R' U' F' (OLL 45), R U R' U' R' F R F' (OLL 33), dot OLL 1.
        precondition(CaseCatalog.find("cfop.oll.v1.o0021-0101")?.name == "OLL 45")
        precondition(CaseCatalog.find("cfop.oll.v1.o0012-0101")?.name == "OLL 33")
        precondition(CaseCatalog.find("cfop.oll.v1.o1212-1111")?.name == "OLL 1")
        precondition(CaseCatalog.find("cfop.oll.v1.o0222-0000")?.aliases.contains("OLL 27") == true)
        precondition(!CaseCatalog.cases(for: "oll.2").contains { $0.name.hasPrefix("Corner pattern") },
                     "All seven corner-orientation cases are named")
        precondition(CaseCatalog.find("cfop.f2l.v1.c4t0e4f0")?.name == "Pair solved")
        precondition(F2LNumbering.entries.count == 41)
        precondition(Set(F2LNumbering.entries.values.map(\.number)) == Set(1...41))
        let f2lCases = CaseCatalog.cases(for: "f2l.1")
        precondition(f2lCases.dropFirst().map(\.name) == (1...41).map { "F2L \($0)" })
        // Reference fixtures: opposite three-move inserts and an edge above a solved corner.
        precondition(CaseCatalog.find("cfop.f2l.v1.c0t2e1f1")?.name == "F2L 3")
        precondition(CaseCatalog.find("cfop.f2l.v1.c0t1e2f0")?.name == "F2L 4")
        precondition(CaseCatalog.find("cfop.f2l.v1.c4t0e0f0")?.referenceTurns == 3)
        precondition(CaseCatalog.find("cfop.pll.v1.p0123-0123") != nil)
        for template in SolveMethodTemplate.presets {
            for phase in template.phases {
                let applicable = CaseCatalog.cases(for: phase.id)
                if ["cross", "xcross"].contains(phase.id) { precondition(applicable.isEmpty) }
                else { precondition(!applicable.isEmpty) }
            }
        }
        precondition(CaseCatalog.cases(for: "oll.custom").isEmpty)
        precondition(CaseCatalog.cases(for: "oll.1").allSatisfy { $0.family == "oll.edges" })
        precondition(CaseCatalog.cases(for: "pll.2").allSatisfy { $0.family == "pll.edges" })

        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        let id = "00000000-0000-0000-0000-000000000007"
        let legacy = Data("""
        {"id":"\(id)","type":2,"start":1,"end":2,"caseLabel":"old custom name"}
        """.utf8)
        var segment = try decoder.decode(SolveSegment.self, from: legacy)
        precondition(segment.caseSelection == nil && segment.caseLabel == "old custom name")
        segment.caseSelection = SolveCaseSelection(caseID: "cfop.f2l.v1.c0t0e0f0", recognitionTurns: 3, slot: "BL")
        var restored = try decoder.decode(SolveSegment.self, from: encoder.encode(segment))
        precondition(restored.caseSelection == segment.caseSelection)
        precondition(restored.caseLabel == "old custom name")
        // Unknown catalogs are preserved rather than dropped during a decode/save.
        segment.caseSelection = SolveCaseSelection(caseID: "future.method.v2.example", recognitionTurns: nil, slot: nil)
        restored = try decoder.decode(SolveSegment.self, from: encoder.encode(segment))
        precondition(restored.caseSelection == segment.caseSelection)
        segment.caseSelection = nil
        restored = try decoder.decode(SolveSegment.self, from: encoder.encode(segment))
        precondition(restored.caseSelection == nil)

        // Skipped phases are zero-length segments.
        segment.end = segment.start
        precondition(segment.isSkipped)
        restored = try decoder.decode(SolveSegment.self, from: encoder.encode(segment))
        precondition(restored.isSkipped)

        // Trim origins persist (Undo Trim survives relaunch); solves saved before them still decode.
        var solve = Solve(videoPath: "/tmp/a-trimmed-x.mov", videoBookmark: nil, recordedAt: Date(), trimmedAt: Date())
        let pause = VideoAnnotation(timing: .interval(start: 0.5, end: 2), category: .pause)
        solve.trimOrigin = TrimOrigin(videoPath: "/tmp/a.mov", videoBookmark: nil, offset: 1.25, annotations: [pause])
        let decodedSolve = try decoder.decode(Solve.self, from: encoder.encode(solve))
        precondition(decodedSolve.trimOrigin?.offset == 1.25 && decodedSolve.trimOrigin?.videoPath == "/tmp/a.mov")
        precondition(decodedSolve.trimOrigin?.annotations.first?.id == pause.id)
        var json = try JSONSerialization.jsonObject(with: encoder.encode(solve)) as! [String: Any]
        json.removeValue(forKey: "trimOrigin")
        let legacySolve = try decoder.decode(Solve.self, from: JSONSerialization.data(withJSONObject: json))
        precondition(legacySolve.trimOrigin == nil && legacySolve.trimmedAt != nil)
        print("Case catalog and persistence checks passed")
    }
}
