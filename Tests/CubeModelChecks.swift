import Foundation

@main
struct CubeModelChecks {
    static func check(_ condition: @autoclosure () -> Bool, _ message: String) {
        if !condition() { print("FAIL: \(message)"); exit(1) }
    }

    static func main() throws {
        // Notation
        check(CubeMove("Rw2")?.notation == "Rw2", "wide notation")
        check(CubeMove("R’")?.notation == "R'", "typographic prime")
        check(CubeMove("Q") == nil, "rejects unknown move")
        check((try? CubeMove.sequence("R U R' U'")) != nil, "sequence parses")

        // Group facts: four quarter turns, sexy move order 6, commuting opposite faces.
        let solved = CubeState.solved()
        check(solved.isSolved, "solved state")
        for token in ["R", "U", "F", "D", "L", "B", "M", "E", "S", "r", "x", "y", "z"] {
            let move = CubeMove(token)!
            check(solved.applying([move, move, move, move]) == solved, "\(token)4 = identity")
            check(solved.applying([move, move.inverse]) == solved, "\(token) \(token)' = identity")
        }
        let sexy = try CubeMove.sequence("R U R' U'")
        check(solved.applying(Array(repeating: sexy, count: 6).flatMap { $0 }) == solved, "(R U R' U')6 = identity")
        check(!solved.applying(Array(repeating: sexy, count: 3).flatMap { $0 }).isSolved, "(R U R' U')3 ≠ identity")
        // Wide move = face + slice; rotation = all layers.
        check(solved.applying(try! CubeMove.sequence("r")) == solved.applying(try! CubeMove.sequence("R M'")), "r = R M'")
        check(solved.applying(try! CubeMove.sequence("x")) == solved.applying(try! CubeMove.sequence("R M' L'")), "x = R M' L'")
        check(solved.applying(try! CubeMove.sequence("x")).orientation == CubeOrientation(up: .green, front: .yellow), "x brings F to U")
        check(CubeState.solved(CubeOrientation(up: .yellow, front: .red)).center(SIMD3(1, 0, 0)) == .green, "yellow up, red front → green right")

        // Facelets round trip and the WCA solved facelets.
        check(solved.facelets == String(repeating: "w", count: 9) + String(repeating: "r", count: 9) + String(repeating: "g", count: 9)
              + String(repeating: "y", count: 9) + String(repeating: "o", count: 9) + String(repeating: "b", count: 9), "WCA facelets")
        let scrambled = solved.applying(try CubeMove.sequence("R U2 F' L D B2"))
        check(try! CubeState(facelets: scrambled.facelets) == scrambled, "facelets round trip")

        // Known last-layer algorithms are recognized as the catalog's named cases.
        func lastLayerCase(_ algorithm: String, phase: String) throws -> String? {
            let setup = solved.applying(try CubeMove.sequence("x2")).applying(CubeMove.inverse(try CubeMove.sequence(algorithm)))
            let states = [setup, setup.applying(try CubeMove.sequence(algorithm))]
            return CFOPAnalyzer.recognize(phase, start: states[0], end: states[1], color: .white).0.flatMap { CaseCatalog.find($0)?.name }
        }
        check(try! lastLayerCase("R U R' U' R' F R2 U' R' U' R U R' F'", phase: "pll") == "T perm", "T perm")
        check(try! lastLayerCase("M2 U M U2 M' U M2", phase: "pll") == "Ua perm", "Ua perm")
        check(try! lastLayerCase("R U R' U R U2 R'", phase: "oll") == "Sune", "Sune")
        check(try! lastLayerCase("F R U R' U' F'", phase: "oll") == "OLL 45", "OLL 45")
        check(try! lastLayerCase("F R U R' U' F'", phase: "oll.1") == "Line", "EO line")
        check(try! lastLayerCase("R U R' U R U2 R'", phase: "oll.2") == "Sune", "CO Sune")
        check(try! lastLayerCase("R U R' U' R' F R2 U' R' U' R U R' F'", phase: "pll.1") == "Adjacent corner swap", "CP headlights")
        check(try! lastLayerCase("M2 U M U2 M' U M2", phase: "pll.2") == "Ua", "EP Ua")
        check(try! lastLayerCase("M2 U M U2 M' U M2", phase: "pll.1") == "Corners permuted", "CP skip")

        // F2L: the basic insert U R U' R' solves case F2L 1 (free pair) in the front-right slot.
        let pairSolution = try CubeMove.sequence("U R U' R'")
        let pairStart = solved.applying(try CubeMove.sequence("x2")).applying(CubeMove.inverse(pairSolution))
        let pair = CFOPAnalyzer.recognizePair(start: pairStart, end: pairStart.applying(pairSolution), color: .white)
        check(pair.0.flatMap { CaseCatalog.find($0)?.name } == "F2L 1", "F2L 1 from U R U' R', got \(String(describing: pair.0))")
        check(pair.1 == "FR", "slot FR")
        // The same pair solved in the back-left slot, seen with a y2 grip, is the same case.
        let backLeft = solved.applying(try CubeMove.sequence("x2 y2")).applying(CubeMove.inverse(pairSolution)).applying(try CubeMove.sequence("y2"))
        let backPair = CFOPAnalyzer.recognizePair(start: backLeft, end: backLeft.applying(try CubeMove.sequence("y2")).applying(pairSolution), color: .white)
        check(backPair.0 == pair.0, "slot-independent F2L recognition")
        check(backPair.1 == "BL", "slot BL, got \(String(describing: backPair.1))")

        // The real sample solve: imported, replayed from its facelets, solved, and segmented.
        let url = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Tests/Fixtures/sample-replay.json")
        let reconstruction = try CubeReconstruction.importReplayJSON(Data(contentsOf: url))
        let timeline = ReplayTimeline(reconstruction)
        check(timeline.parseErrors.isEmpty, "sample parses")
        check(timeline.status == .verified, "sample verified, got \(timeline.status)")
        check(timeline.states.last!.isSolved, "sample solves")
        let analysis = ReconstructionAnalysis(reconstruction, timeline: timeline, template: .standard)
        check(analysis.segments.map(\.type.id) == SolveMethodTemplate.standard.phases.map(\.id), "all 7 CFOP phases")
        check(zip(analysis.segments, analysis.segments.dropFirst()).allSatisfy { $0.end == $1.start }, "contiguous phases")
        for segment in analysis.segments where PlaybackModel_hasCases(segment) {
            print("  \(segment.type.title): \(String(format: "%.2f", segment.start))–\(String(format: "%.2f", segment.end))  \(segment.caseSelection.flatMap { CaseCatalog.find($0.caseID)?.name } ?? "—") \(segment.caseSelection?.slot ?? "")")
        }
        let cross = analysis.segments[0]
        print("  Cross: \(String(format: "%.2f", cross.start))–\(String(format: "%.2f", cross.end))")
        // F2L cases exist only for basic positions (pieces on U or in the target slot); OLL and PLL always resolve.
        check(analysis.segments.filter { $0.type.id == "oll" || $0.type.id == "pll" }.allSatisfy { $0.caseSelection != nil },
              "OLL and PLL cases recognized")
        check(analysis.segments.filter { $0.type.id.hasPrefix("f2l") && $0.caseSelection != nil }.count >= 3, "most F2L cases recognized")
        check(analysis.segments.map { String(format: "%.2f", $0.end) } == ["11.79", "15.94", "21.81", "29.32", "34.31", "39.61", "49.09"],
              "sample phase ends")
        check(analysis.events.contains { $0.category == .rotation }, "rotations become events")
        // Camera poses: Euler ZXY from the prototype, eased between keyframes.
        check(reconstruction.poseKeyframes.count == 45, "fixture poses imported")
        let pose = PoseKeyframe(time: 7.5, tilt: 73, turn: -5, roll: -6).quaternion
        check(zip(pose, [0.59161, -0.06612, -0.06794, 0.80063]).allSatisfy { abs($0 - $1) < 1e-4 }, "pose Euler matches three.js")
        let flat = [PoseKeyframe(time: 0, tilt: 0, turn: 0, roll: 0), PoseKeyframe(time: 2, tilt: 90, turn: 0, roll: 0)]
        check(abs(PoseKeyframe.pose(at: 1, in: flat)!.angle - .pi / 4) < 1e-9, "pose eases halfway")
        check(PoseKeyframe.pose(at: 5, in: flat)!.angle > 1.57 && PoseKeyframe.pose(at: -1, in: flat)!.angle < 1e-9, "pose clamps")
        check(PoseKeyframe.pose(at: 1, in: []) == nil, "no poses")
        let json = try reconstruction.exportReplayJSON()
        check(try! CubeReconstruction.importReplayJSON(json).turns == reconstruction.turns, "replay JSON round trip")
        check(try! CubeReconstruction.importReplayJSON(json).poseKeyframes.count == 45, "poses round trip")
        let encoded = try JSONEncoder().encode(reconstruction)
        check(try! JSONDecoder().decode(CubeReconstruction.self, from: encoded) == reconstruction, "Codable round trip")

        // A partial reconstruction replays only the anchored suffix and keeps earlier phases unknown.
        var partial = reconstruction
        let cut = partial.turns[90].start
        partial.turns = partial.turns.filter { $0.start >= cut }
        partial.unresolved = [TimeSpan(start: 7, end: cut, reason: "test")]
        partial.startFacelets = nil
        partial.finalOrientation = timeline.states.last!.orientation
        let partialTimeline = ReplayTimeline(partial)
        check(partialTimeline.status == .partial(from: cut), "partial status")
        check(partialTimeline.states.last!.isSolved, "partial suffix ends solved")
        check(partialTimeline.states.first! == timeline.states[timeline.steps.firstIndex { $0.start >= cut }!], "suffix start matches full replay")
        print("CubeModel checks passed")
    }

    static func PlaybackModel_hasCases(_ segment: SolveSegment) -> Bool { !CaseCatalog.cases(for: segment.type.id).isEmpty }
}
