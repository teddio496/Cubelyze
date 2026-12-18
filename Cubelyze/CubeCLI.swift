import Foundation

/// Command-line cube simulator for checking reconstruction hypotheses against footage.
enum CubeCLI {
    static let usage = """
    cube — 3×3 simulator. Moves: U R F D L B, M E S, wide (Rw or r), rotations x y z; suffix ' or 2.
    Colors: w y g b r o. Moves are in the solver's current grip, so rotations change later moves.

      cube after [--scramble "S" | --facelets F | --up C --front C] "MOVES"
          State after MOVES. --scramble starts from a WCA-held solved cube (white up, green front).
          Default start: solved, --up/--front (default white/green).
      cube before --up C --front C "MOVES"
          State before MOVES, assuming the cube is solved afterwards and held with that up/front.
          Use it to test a candidate ending (e.g. last layer) against earlier frames.
      cube check --scramble "S" "MOVES"
          Does S then MOVES solve? Tries every inspection grip. Prints where each CFOP phase ends.
      cube invert "MOVES"

    Output nets list each face row by row as viewed head-on: U with its top edge toward B,
    D with its top edge toward F, side faces with their top edge toward U.
    """

    static func run(_ arguments: [String]) -> Int32 {
        var options: [String: String] = [:]
        var positional: [String] = []
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            if argument.hasPrefix("--"), index + 1 < arguments.count {
                options[String(argument.dropFirst(2))] = arguments[index + 1]
                index += 2
            } else {
                positional.append(argument)
                index += 1
            }
        }
        guard let command = positional.first, command != "help" else { print(usage); return 0 }
        let movesText = positional.dropFirst().joined(separator: " ")
        do {
            let moves = try CubeMove.sequence(movesText)
            switch command {
            case "invert":
                print(CubeMove.notation(CubeMove.inverse(moves)))
            case "after":
                let start = try startState(options)
                describe(start.applying(moves))
            case "before":
                let finish = CubeState.solved(try orientation(options))
                describe(finish.applying(CubeMove.inverse(moves)))
            case "check":
                guard let scramble = options["scramble"] else { print("check needs --scramble"); return 2 }
                var reconstruction = CubeReconstruction(
                    turns: moves.enumerated().map { ReconstructedTurn(move: $1.notation, start: Double($0), end: Double($0) + 0.5) },
                    origin: .init(kind: "cli", createdAt: Date()))
                reconstruction.startScramble = scramble
                let timeline = ReplayTimeline(reconstruction)
                switch timeline.status {
                case .verified:
                    let grip = CubeMove.notation(timeline.impliedRotation)
                    print("SOLVED" + (grip.isEmpty ? "" : " (after inspection rotation \(grip))"))
                    let template = SolveMethodTemplate.presets.first { $0.id == "cfop.x0.o2.p2" } ?? .standard
                    for phase in CFOPAnalyzer.detect(states: timeline.states, phases: template.phases.map(\.id)) {
                        let name = phase.caseID.flatMap { CaseCatalog.find($0)?.name } ?? "—"
                        print("  \(phase.phaseID): moves \(phase.startIndex + 1)–\(phase.endIndex)  case \(name)\(phase.slot.map { " slot \($0)" } ?? "")")
                    }
                default:
                    print("NOT SOLVED. State after scramble then moves (WCA grip):")
                    describe(CubeState.solved().applying(try CubeMove.sequence(scramble)).applying(moves))
                }
            default:
                print(usage); return 2
            }
            return 0
        } catch {
            print(error.localizedDescription)
            return 1
        }
    }

    private static func orientation(_ options: [String: String]) throws -> CubeOrientation {
        let up = options["up"].flatMap(CubeColor.init(name:)) ?? .white
        let front = options["front"].flatMap(CubeColor.init(name:)) ?? .green
        let result = CubeOrientation(up: up, front: front)
        guard result.isValid else { throw CubeError.badFacelets("up and front must be adjacent colors") }
        return result
    }

    private static func startState(_ options: [String: String]) throws -> CubeState {
        if let facelets = options["facelets"] { return try CubeState(facelets: facelets) }
        if let scramble = options["scramble"] { return CubeState.solved().applying(try CubeMove.sequence(scramble)) }
        return CubeState.solved(try orientation(options))
    }

    private static func describe(_ state: CubeState) {
        print(state.net)
        print("held: \(state.orientation.up.name) up, \(state.orientation.front.name) front")
        if state.isSolved { print("status: solved"); return }
        for color in CubeColor.allCases where state.crossSolved(color) {
            let pairs = state.solvedPairs(color).count
            var line = "\(color.name) cross solved, \(pairs)/4 pairs"
            if pairs == 4 {
                line += state.lastLayerOriented(color) ? ", last layer oriented"
                    : state.lastLayerEdgesOriented(color) ? ", last-layer edges oriented" : ""
            }
            print(line)
        }
        print("facelets: \(state.facelets)")
    }
}
