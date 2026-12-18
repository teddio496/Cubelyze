import Foundation
import simd

/// A move-level reconstruction of one solve, in solve-local seconds. Moves are written in the
/// solver's current grip, so whole-cube rotations (x, y, z) are turns too.
struct CubeReconstruction: Codable, Equatable {
    var schemaVersion = 1
    var turns: [ReconstructedTurn]
    /// Spans the footage could not resolve. Turns are never inferred inside them.
    var unresolved: [TimeSpan] = []
    /// Optional explicit start: a scramble from a WCA-oriented solved cube (white up, green front),
    /// or 54 facelet colors in URFDLB order. Without one, the start is derived by undoing the turns
    /// from a solved cube in `finalOrientation`.
    var startScramble: String?
    var startFacelets: String?
    var finalOrientation: CubeOrientation?
    /// Phase ends the model saw, used for phases the turns cannot prove (e.g. before an unresolved span).
    var reportedPhases: [ReportedPhase] = []
    /// Regrips and other moments the model noticed; pauses and rotations come from the turns.
    var reportedEvents: [ReportedEvent] = []
    var solveStart: Double?
    var solveEnd: Double?
    /// Where the cube sits in the frame: center as fractions of width/height, side as a fraction of height.
    var cubeRegion: CubeRegion?
    var poseKeyframes: [PoseKeyframe] = []
    var origin: Origin
    var notes: String = ""

    struct Origin: Codable, Equatable {
        var kind: String          // "astra", "imported", "manual"
        var model: String?
        var effort: String?
        var createdAt: Date
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, turns, unresolved, startScramble, startFacelets, finalOrientation, reportedPhases,
             reportedEvents, solveStart, solveEnd, cubeRegion, poseKeyframes, origin, notes
    }

    init(turns: [ReconstructedTurn], origin: Origin) { self.turns = turns; self.origin = origin }

    /// Moves every timestamp, for trimming and undoing a trim.
    func shifted(by offset: Double) -> CubeReconstruction {
        var copy = self
        copy.turns = turns.map { var t = $0; t.start += offset; t.end += offset; return t }
        copy.unresolved = unresolved.map { TimeSpan(start: $0.start + offset, end: $0.end + offset, reason: $0.reason) }
        copy.reportedPhases = reportedPhases.map { var p = $0; p.end += offset; return p }
        copy.reportedEvents = reportedEvents.map { var e = $0; e.time += offset; e.end = e.end.map { $0 + offset }; return e }
        copy.solveStart = solveStart.map { $0 + offset }
        copy.solveEnd = solveEnd.map { $0 + offset }
        copy.poseKeyframes = poseKeyframes.map { PoseKeyframe(time: $0.time + offset, quaternion: $0.quaternion) }
        return copy
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        turns = try c.decode([ReconstructedTurn].self, forKey: .turns)
        unresolved = try c.decodeIfPresent([TimeSpan].self, forKey: .unresolved) ?? []
        startScramble = try c.decodeIfPresent(String.self, forKey: .startScramble)
        startFacelets = try c.decodeIfPresent(String.self, forKey: .startFacelets)
        finalOrientation = try c.decodeIfPresent(CubeOrientation.self, forKey: .finalOrientation)
        reportedPhases = try c.decodeIfPresent([ReportedPhase].self, forKey: .reportedPhases) ?? []
        reportedEvents = try c.decodeIfPresent([ReportedEvent].self, forKey: .reportedEvents) ?? []
        solveStart = try c.decodeIfPresent(Double.self, forKey: .solveStart)
        solveEnd = try c.decodeIfPresent(Double.self, forKey: .solveEnd)
        cubeRegion = try c.decodeIfPresent(CubeRegion.self, forKey: .cubeRegion)
        poseKeyframes = try c.decodeIfPresent([PoseKeyframe].self, forKey: .poseKeyframes) ?? []
        origin = try c.decodeIfPresent(Origin.self, forKey: .origin) ?? Origin(kind: "imported", createdAt: Date())
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
    }
}

struct ReconstructedTurn: Codable, Equatable, Identifiable {
    var move: String
    var start: Double
    var end: Double
    /// "observed", "inferred" or "entered".
    var source: String?
    var note: String?
    var id: String { "\(start)-\(move)" }
    var isInferred: Bool { source == "inferred" }
}

struct TimeSpan: Codable, Equatable { var start: Double; var end: Double; var reason: String? }
struct ReportedPhase: Codable, Equatable { var phase: String; var end: Double; var caseName: String? }
struct ReportedEvent: Codable, Equatable {
    var kind: String   // "regrip", "pause", "rotation", "other"
    var time: Double
    var end: Double?
    var note: String?
    var tagIDs: [String]?
}
struct CubeRegion: Codable, Equatable { var x: Double; var y: Double; var size: Double }
/// How the held cube sits in the camera view: a unit quaternion [x, y, z, w] taking cube axes
/// (x right, y up, z toward the camera when held front-on) to camera axes.
struct PoseKeyframe: Codable, Equatable {
    var time: Double
    var quaternion: [Double]

    init(time: Double, quaternion: [Double]) { self.time = time; self.quaternion = quaternion }

    /// tilt: top toward the camera (about the camera's horizontal axis); turn: front face toward the
    /// camera's right (vertical axis); roll: counterclockwise as the camera sees it. Applied roll·tilt·turn
    /// (Euler ZXY), matching the first Cube Solve Replay prototype.
    init(time: Double, tilt: Double, turn: Double, roll: Double) {
        func q(_ axis: SIMD3<Double>, _ degrees: Double) -> simd_quatd { simd_quatd(angle: degrees * .pi / 180, axis: axis) }
        let value = q(SIMD3(0, 0, 1), roll) * q(SIMD3(1, 0, 0), tilt) * q(SIMD3(0, 1, 0), turn)
        self.init(time: time, quaternion: [value.imag.x, value.imag.y, value.imag.z, value.real])
    }

    var rotation: simd_quatd? {
        guard quaternion.count == 4, quaternion.allSatisfy(\.isFinite) else { return nil }
        let value = simd_quatd(ix: quaternion[0], iy: quaternion[1], iz: quaternion[2], r: quaternion[3])
        return simd_length(value.vector) > 0.5 ? simd_normalize(value) : nil
    }

    /// The pose at `time`, eased between neighboring keyframes; nil without keyframes.
    static func pose(at time: Double, in keyframes: [PoseKeyframe]) -> simd_quatd? {
        let valid = keyframes.compactMap { key in key.rotation.map { (key.time, $0) } }
        guard let first = valid.first else { return nil }
        guard let next = valid.firstIndex(where: { $0.0 > time }) else { return valid.last!.1 }
        guard next > 0 else { return first.1 }
        let (t0, a) = valid[next - 1], (t1, b) = valid[next]
        let u = min(1, max(0, (time - t0) / max(0.001, t1 - t0)))
        return simd_slerp(a, b, u * u * (3 - 2 * u))
    }
}

// MARK: - Import of the Cube Solve Replay v1 file (integer milliseconds)

extension CubeReconstruction {
    static func importReplayJSON(_ data: Data) throws -> CubeReconstruction {
        struct V1: Decodable {
            struct Initial: Decodable { let type: String; let notation: String?; let facelets: String? }
            struct Turn: Decodable { let move: String; let startMs: Double; let endMs: Double; let source: String?; let note: String? }
            struct Pose: Decodable { let timeMs: Double; let quaternion: [Double] }
            let schemaVersion: Int?
            let initialState: Initial?
            let turns: [Turn]
            let poseKeyframes: [Pose]?
        }
        let file = try JSONDecoder().decode(V1.self, from: data)
        var result = CubeReconstruction(
            turns: file.turns.map { ReconstructedTurn(move: $0.move, start: $0.startMs / 1000, end: $0.endMs / 1000,
                                                      source: $0.source, note: $0.note) },
            origin: Origin(kind: "imported", createdAt: Date()))
        if file.initialState?.type == "facelets" { result.startFacelets = file.initialState?.facelets }
        else if let notation = file.initialState?.notation, !notation.isEmpty { result.startScramble = notation }
        result.poseKeyframes = (file.poseKeyframes ?? []).map { PoseKeyframe(time: $0.timeMs / 1000, quaternion: $0.quaternion) }
        for turn in result.turns { _ = try CubeMove.sequence(turn.move) }
        return result
    }

    func exportReplayJSON() throws -> Data {
        var object: [String: Any] = ["schemaVersion": 1, "puzzle": "3x3x3"]
        if let startFacelets { object["initialState"] = ["type": "facelets", "facelets": startFacelets] }
        else if let startScramble { object["initialState"] = ["type": "scramble", "notation": startScramble] }
        object["turns"] = turns.map { turn -> [String: Any] in
            var item: [String: Any] = ["move": turn.move, "startMs": Int((turn.start * 1000).rounded()),
                                       "endMs": Int((turn.end * 1000).rounded())]
            if let source = turn.source { item["source"] = source }
            if let note = turn.note { item["note"] = note }
            return item
        }
        if !poseKeyframes.isEmpty {
            object["poseKeyframes"] = poseKeyframes.map { ["timeMs": Int(($0.time * 1000).rounded()), "quaternion": $0.quaternion] }
        }
        return try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
    }
}

// MARK: - Replay timeline

/// Turns expanded to single moves with the cube state before each, ready for playback and analysis.
struct ReplayTimeline {
    struct Step { let move: CubeMove; let start: Double; let end: Double; let inferred: Bool; let turnIndex: Int }

    enum Status: Equatable {
        /// The entered scramble plus the turns solves the cube.
        case verified
        /// Start derived by undoing the turns from a solved cube; nothing independent confirms it.
        case derived
        /// Only the turns after the last unresolved span replay; earlier footage is not reconstructed.
        case partial(from: Double)
        /// The entered scramble plus the turns does not solve the cube.
        case mismatch
        case empty
    }

    let steps: [Step]
    /// states[k] is the cube after k steps.
    let states: [CubeState]
    let status: Status
    let parseErrors: [String]
    /// Whole-cube rotation applied before the first turn to make the entered scramble fit.
    let impliedRotation: [CubeMove]

    var replayStart: Double? { steps.first?.start }
    var turnCount: Int { steps.filter { !$0.move.isRotation }.count }

    init(_ reconstruction: CubeReconstruction) {
        var errors: [String] = []
        var all: [Step] = []
        for (index, turn) in reconstruction.turns.enumerated().sorted(by: { $0.element.start < $1.element.start }) {
            guard let moves = try? CubeMove.sequence(turn.move), !moves.isEmpty else {
                errors.append("Turn \(index + 1) “\(turn.move)” is not valid notation.")
                continue
            }
            // A token group like "R U R'" shares its span evenly.
            let span = max(0.001, turn.end - turn.start) / Double(moves.count)
            for (offset, move) in moves.enumerated() {
                all.append(Step(move: move, start: turn.start + span * Double(offset),
                                end: turn.start + span * Double(offset + 1), inferred: turn.isInferred, turnIndex: index))
            }
        }
        parseErrors = errors
        guard !all.isEmpty else {
            steps = []; states = [CubeState.solved(reconstruction.finalOrientation ?? .wca)]; status = .empty; impliedRotation = []
            return
        }
        // Turns after the last unresolved span are anchored to the solved finish.
        let lastGap = reconstruction.unresolved.map(\.end).max()
        let anchored = lastGap.map { gap in all.filter { $0.start >= gap - 0.0005 } } ?? all
        let moves = anchored.map(\.move)
        let finish = CubeState.solved(reconstruction.finalOrientation ?? .wca)
        let derivedStart = finish.applying(CubeMove.inverse(moves))

        var start = derivedStart
        var status: Status = lastGap.map { .partial(from: anchored.first?.start ?? $0) } ?? .derived
        var implied: [CubeMove] = []
        if lastGap == nil, let explicit = Self.explicitStart(reconstruction) {
            // The solver may have rotated the cube during inspection; accept any whole-cube grip that solves.
            if let grip = Self.inspectionGrips.lazy
                .first(where: { explicit.applying($0).applying(moves).isSolved }) {
                start = explicit.applying(grip); implied = grip; status = .verified
            } else {
                status = .mismatch
            }
        }
        var states = [start]
        for move in moves { states.append(states.last!.applying(move)) }
        self.steps = anchored
        self.states = states
        self.status = status
        self.impliedRotation = implied
    }

    /// Every whole-cube grip: identity first.
    static let inspectionGrips: [[CubeMove]] = ["", "y", "y2", "y'", "x", "x y", "x y2", "x y'", "x2", "x2 y", "x2 y2", "x2 y'",
                                                "x'", "x' y", "x' y2", "x' y'", "z", "z y", "z y2", "z y'", "z'", "z' y", "z' y2", "z' y'"]
        .map { (try? CubeMove.sequence($0)) ?? [] }

    static func explicitStart(_ reconstruction: CubeReconstruction) -> CubeState? {
        if let facelets = reconstruction.startFacelets, let state = try? CubeState(facelets: facelets) { return state }
        if let scramble = reconstruction.startScramble, let moves = try? CubeMove.sequence(scramble), !moves.isEmpty {
            return CubeState.solved().applying(moves)
        }
        return nil
    }

    /// The cube at `time`: the state before the active step, and that step with its progress (0…1).
    func frame(at time: Double) -> (state: CubeState, moving: CubeMove?, progress: Double, index: Int) {
        guard !steps.isEmpty else { return (states[0], nil, 0, 0) }
        let index = steps.firstIndex { $0.end > time } ?? steps.count
        guard index < steps.count else { return (states[index], nil, 0, index) }
        let step = steps[index]
        guard time > step.start else { return (states[index], nil, 0, index) }
        let linear = min(1, (time - step.start) / max(0.001, step.end - step.start))
        return (states[index], step.move, linear * linear * (3 - 2 * linear), index)
    }

    /// Index of the step at or before `time` (for highlighting), nil before the first step.
    func stepIndex(at time: Double) -> Int? {
        steps.lastIndex { $0.start <= time + 0.0005 }
    }
}

// MARK: - From turns to Cubelyze phases, cases and events

struct ReconstructionAnalysis {
    var segments: [SolveSegment]
    var pendingSegment: PendingSegment?
    var events: [VideoAnnotation]
    /// Phases whose timing came from the turns rather than the model's report.
    var provenPhaseIDs: Set<String>

    static let pauseThreshold = 0.6
    static let eventNote = "From reconstruction"

    init(_ reconstruction: CubeReconstruction, timeline: ReplayTimeline, template: SolveMethodTemplate) {
        let phaseIDs = template.phases.map(\.id)
        let steps = timeline.steps
        let isPartial: Bool
        if case .partial = timeline.status { isPartial = true } else { isPartial = false }
        let detected = steps.isEmpty ? [] : CFOPAnalyzer.detect(states: timeline.states, phases: phaseIDs)
        func time(afterSteps count: Int) -> Double? {
            count == 0 ? nil : steps[count - 1].end
        }
        let firstTurn = steps.first { !$0.move.isRotation }?.start
        let solveStart = reconstruction.solveStart ?? (isPartial ? nil : firstTurn) ?? reconstruction.turns.first?.start

        // Phase ends: proven by simulation where the turns cover the phase, else reported by the model.
        var ends: [String: (time: Double, caseID: String?, slot: String?)] = [:]
        var proven = Set<String>()
        for phase in detected {
            // A phase already complete when a partial replay starts happened in unresolved footage.
            if isPartial && phase.endIndex == 0 { continue }
            let end = time(afterSteps: phase.endIndex) ?? solveStart
            guard let end else { continue }
            ends[phase.phaseID] = (end, phase.caseID, phase.slot)
            proven.insert(phase.phaseID)
        }
        for reported in reconstruction.reportedPhases where ends[reported.phase] == nil && phaseIDs.contains(reported.phase) {
            let caseID = reported.caseName.flatMap { Self.caseID(named: $0, phase: reported.phase) }
            ends[reported.phase] = (reported.end, caseID, nil)
        }

        var segments: [SolveSegment] = []
        var previousEnd = solveStart
        var pending: PendingSegment?
        for type in template.phases {
            guard let start = previousEnd else { break }
            guard let end = ends[type.id], end.time >= start - 0.0005 else {
                pending = PendingSegment(type: type, start: start)
                break
            }
            let finish = max(start, end.time)
            var selection = end.caseID.map { SolveCaseSelection(caseID: $0, slot: end.slot) }
            if finish <= start, selection == nil,
               let skip = CaseCatalog.cases(for: type.id).first(where: { $0.group == "Skip" }) {
                selection = SolveCaseSelection(caseID: skip.id)
            }
            segments.append(SolveSegment(type: type, start: start, end: finish, caseLabel: "", caseSelection: selection))
            previousEnd = finish
        }
        self.segments = segments
        self.pendingSegment = segments.isEmpty ? nil : pending
        self.provenPhaseIDs = proven
        self.events = Self.events(reconstruction, timeline: timeline, segments: segments)
    }

    static func caseID(named name: String, phase: String) -> String? {
        let query = name.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return nil }
        let cases = CaseCatalog.cases(for: phase)
        let exact = cases.first { item in
            let names = [item.name, item.name.replacingOccurrences(of: " perm", with: "")] + item.aliases
            return names.contains { $0.caseInsensitiveCompare(query) == .orderedSame
                || $0.caseInsensitiveCompare(query.replacingOccurrences(of: "-perm", with: "")) == .orderedSame }
        }
        return exact?.id
    }

    /// Rotations from rotation turns, pauses from long gaps between turns, and the model's regrips.
    static func events(_ reconstruction: CubeReconstruction, timeline: ReplayTimeline,
                       segments: [SolveSegment]) -> [VideoAnnotation] {
        var events: [VideoAnnotation] = []
        let steps = timeline.steps
        // Consecutive rotation tokens (e.g. "y x'") are one physical regrip of the whole cube.
        var lastRotationEnd = -Double.infinity
        for step in steps where step.move.isRotation {
            if step.start - lastRotationEnd > 0.05 {
                events.append(VideoAnnotation(timing: .point(step.start), category: .rotation,
                                              note: "\(eventNote): \(step.move.notation)",
                                              tagIDs: []))
            } else if let last = events.indices.last {
                events[last].note += " \(step.move.notation)"
            }
            lastRotationEnd = step.end
        }
        let solveEnd = segments.last?.end ?? steps.last?.end ?? 0
        let solveStart = segments.first?.start ?? steps.first?.start ?? 0
        let layerTurns = steps.filter { !$0.move.isRotation }
        for (before, after) in zip(layerTurns, layerTurns.dropFirst()) {
            let gap = after.start - before.end
            guard gap >= pauseThreshold, before.end >= solveStart, after.start <= solveEnd,
                  !reconstruction.unresolved.contains(where: { $0.start < after.start && $0.end > before.end }) else { continue }
            var tags: [String] = []
            for (index, segment) in segments.enumerated() where abs(segment.end - before.end) < 0.02 && index + 1 < segments.count {
                let next = segments[index + 1].type.id
                if segment.type.id == "cross" || segment.type.id == "xcross" { tags.append("pause.long_after_cross") }
                else if segment.type.id.hasPrefix("f2l"), next.hasPrefix("f2l") { tags.append("pause.after_insertion") }
            }
            events.append(VideoAnnotation(timing: .interval(start: before.end, end: after.start), category: .pause,
                                          note: eventNote, tagIDs: tags))
        }
        let known = Set(IssueTag.builtIn.map(\.id))
        for event in reconstruction.reportedEvents {
            let category: AnnotationCategory
            switch event.kind {
            case "regrip": category = .regrip
            case "other": category = .other
            default: continue   // pauses and rotations come from the turns above
            }
            let note = "Suggested by \(reconstruction.origin.model ?? "model")" + (event.note.map { ": \($0)" } ?? "")
            events.append(VideoAnnotation(timing: .point(event.time), category: category, note: note,
                                          tagIDs: (event.tagIDs ?? []).filter(known.contains)))
        }
        return events.sorted { $0.timing.start < $1.timing.start }
    }
}

// MARK: - Per-solve move statistics

struct MoveStats {
    let turns: Int
    let rotations: Int
    let duration: Double
    var tps: Double { duration > 0 ? Double(turns) / duration : 0 }

    /// Turns that start inside [start, end): quarter and half turns both count as one (HTM-style).
    init(timeline: ReplayTimeline, start: Double, end: Double) {
        let inside = timeline.steps.filter { $0.start >= start - 0.0005 && $0.start < end - 0.0005 }
        turns = inside.filter { !$0.move.isRotation }.count
        rotations = inside.filter { $0.move.isRotation }.count
        duration = max(0, end - start)
    }
}
