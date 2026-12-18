import SwiftUI
import simd

/// Software-rendered 3D cube for the replay: 26 cubies, depth-sorted, with the active layer turning.
/// No SceneKit or third-party engine; the same Core Graphics approach as the case diagrams.
enum CubeRenderer {
    static let palette: [CubeColor: SIMD3<Double>] = [
        .white: SIMD3(0.95, 0.95, 0.95), .yellow: SIMD3(1, 0.84, 0.1), .green: SIMD3(0.07, 0.69, 0.33),
        .blue: SIMD3(0.1, 0.36, 0.9), .red: SIMD3(0.86, 0.12, 0.15), .orange: SIMD3(1, 0.46, 0.06),
    ]
    private static let cubies: [SIMD3<Int>] = {
        var result: [SIMD3<Int>] = []
        for x in -1...1 { for y in -1...1 { for z in -1...1 where (x, y, z) != (0, 0, 0) { result.append(SIMD3(x, y, z)) } } }
        return result
    }()
    private static let normals = CubeState.faceNormals

    private struct Quad { let points: [SIMD3<Double>]; let depth: Double; let color: SIMD3<Double>; let light: Double }

    static func rotation(axis: Int, angle: Double) -> simd_double3x3 {
        let c = cos(angle), s = sin(angle)
        switch axis {
        case 0: return simd_double3x3(rows: [SIMD3(1, 0, 0), SIMD3(0, c, -s), SIMD3(0, s, c)])
        case 1: return simd_double3x3(rows: [SIMD3(c, 0, s), SIMD3(0, 1, 0), SIMD3(-s, 0, c)])
        default: return simd_double3x3(rows: [SIMD3(c, -s, 0), SIMD3(s, c, 0), SIMD3(0, 0, 1)])
        }
    }

    static func view(yaw: Double, pitch: Double) -> simd_double3x3 {
        rotation(axis: 0, angle: pitch) * rotation(axis: 1, angle: yaw)
    }

    static func draw(_ state: CubeState, moving: CubeMove?, progress: Double, view: simd_double3x3, zoom: Double = 1,
                     in context: GraphicsContext, size: CGSize) {
        let turn = moving.map { rotation(axis: $0.axis, angle: $0.angle * progress) }
        let scale = min(size.width, size.height) * 0.16 * zoom
        let center = SIMD2(Double(size.width) / 2, Double(size.height) / 2)
        let light = simd_normalize(SIMD3(0.3, 0.5, 0.8))  // mostly from the camera, so every visible face reads clearly
        let distance = 11.0
        var quads: [Quad] = []
        quads.reserveCapacity(200)

        func isMoving(_ position: SIMD3<Int>) -> Bool { moving?.affects(position) ?? false }
        func place(_ point: SIMD3<Double>, moving: Bool) -> SIMD3<Double> {
            view * (moving && turn != nil ? turn! * point : point)
        }

        for cubie in cubies {
            let movingCubie = isMoving(cubie)
            let origin = SIMD3(Double(cubie.x), Double(cubie.y), Double(cubie.z))
            for normal in normals {
                let n = SIMD3(Double(normal.x), Double(normal.y), Double(normal.z))
                let viewNormal = place(n, moving: movingCubie) - place(.zero, moving: movingCubie)
                guard viewNormal.z > 0.05 else { continue }  // skip edge-on slivers
                let neighbor = cubie &+ normal
                let outer = abs(neighbor.x) > 1 || abs(neighbor.y) > 1 || abs(neighbor.z) > 1
                // Faces between two cubies that move together are always hidden.
                if !outer, isMoving(neighbor) == movingCubie { continue }
                let (u, v) = tangents(normal)
                let brightness = 0.62 + 0.38 * max(0, simd_dot(simd_normalize(viewNormal), light))
                func quad(offset: Double, half: Double, chamfer: Double) -> [SIMD3<Double>] {
                    let c = origin + n * offset
                    let cut = half * chamfer
                    let corners: [(Double, Double)] = chamfer > 0
                        ? [(-half + cut, -half), (half - cut, -half), (half, -half + cut), (half, half - cut),
                           (half - cut, half), (-half + cut, half), (-half, half - cut), (-half, -half + cut)]
                        : [(-half, -half), (half, -half), (half, half), (-half, half)]
                    return corners.map { place(c + u * $0.0 + v * $0.1, moving: movingCubie) }
                }
                let body = quad(offset: 0.485, half: 0.485, chamfer: 0)
                quads.append(Quad(points: body, depth: body.reduce(0) { $0 + $1.z } / 4,
                                  color: SIMD3(0.07, 0.07, 0.08), light: brightness))
                if outer {
                    let sticker = quad(offset: 0.495, half: 0.415, chamfer: 0.22)
                    let color = palette[state.color(at: cubie, normal: normal)]!
                    quads.append(Quad(points: sticker, depth: sticker.reduce(0) { $0 + $1.z } / Double(sticker.count) + 0.002,
                                      color: color, light: brightness))
                }
            }
        }
        quads.sort { $0.depth < $1.depth }
        for quad in quads {
            var path = Path()
            for (index, point) in quad.points.enumerated() {
                let perspective = distance / (distance - point.z)
                let screen = CGPoint(x: center.x + point.x * scale * perspective, y: center.y - point.y * scale * perspective)
                if index == 0 { path.move(to: screen) } else { path.addLine(to: screen) }
            }
            path.closeSubpath()
            let c = quad.color * quad.light
            context.fill(path, with: .color(Color(red: c.x, green: c.y, blue: c.z)))
        }
    }

    private static func tangents(_ normal: SIMD3<Int>) -> (SIMD3<Double>, SIMD3<Double>) {
        if normal.x != 0 { return (SIMD3(0, 1, 0), SIMD3(0, 0, 1)) }
        if normal.y != 0 { return (SIMD3(1, 0, 0), SIMD3(0, 0, 1)) }
        return (SIMD3(1, 0, 0), SIMD3(0, 1, 0))
    }
}

/// The replay cube for one moment of the video. It follows the camera pose from the reconstruction
/// when there is one; drag to orbit on top of it, pinch or ± to zoom, double-click to reset.
struct CubeReplayView: View {
    let timeline: ReplayTimeline
    let poses: [PoseKeyframe]
    let time: Double
    @Binding var zoom: Double
    @Binding var face: Character?
    @State private var yaw = 0.0
    @State private var pitch = 0.0
    @State private var zoomOrigin: Double?
    @GestureState private var drag = CGSize.zero

    static let defaultView = (yaw: -0.55, pitch: 0.42)

    /// Turns the cube so `face` points at the camera, with U up (for U and D, F toward the bottom or top).
    static func facing(_ face: Character) -> simd_double3x3? {
        switch face {
        case "F": return CubeRenderer.rotation(axis: 1, angle: 0)
        case "R": return CubeRenderer.rotation(axis: 1, angle: -.pi / 2)
        case "L": return CubeRenderer.rotation(axis: 1, angle: .pi / 2)
        case "B": return CubeRenderer.rotation(axis: 1, angle: .pi)
        case "U": return CubeRenderer.rotation(axis: 0, angle: .pi / 2)
        case "D": return CubeRenderer.rotation(axis: 0, angle: -.pi / 2)
        default: return nil
        }
    }

    var body: some View {
        Canvas { context, size in
            let frame = timeline.frame(at: time)
            let orbitYaw = yaw + Double(drag.width) * 0.01
            let orbitPitch = min(1.5, max(-1.5, pitch + Double(drag.height) * 0.01))
            let view: simd_double3x3
            if let face, let facing = Self.facing(face) {
                // Head-on, turned slightly so the neighbouring faces still read as 3D.
                view = CubeRenderer.view(yaw: orbitYaw - 0.32, pitch: orbitPitch + 0.28) * facing
            } else if let pose = PoseKeyframe.pose(at: time, in: poses) {
                view = CubeRenderer.view(yaw: orbitYaw, pitch: orbitPitch) * simd_double3x3(pose)
            } else {
                view = CubeRenderer.view(yaw: Self.defaultView.yaw + orbitYaw, pitch: Self.defaultView.pitch + orbitPitch)
            }
            CubeRenderer.draw(frame.state, moving: frame.moving, progress: frame.progress, view: view, zoom: zoom,
                              in: context, size: size)
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 2)
            .updating($drag) { value, state, _ in state = value.translation }
            .onEnded { value in
                yaw += Double(value.translation.width) * 0.01
                pitch = min(1.5, max(-1.5, pitch + Double(value.translation.height) * 0.01))
            })
        .simultaneousGesture(MagnifyGesture().onChanged { value in
            let origin = zoomOrigin ?? zoom
            if zoomOrigin == nil { zoomOrigin = origin }
            zoom = min(3, max(0.3, origin * value.magnification))
        }.onEnded { _ in zoomOrigin = nil })
        .onTapGesture(count: 2) { yaw = 0; pitch = 0; zoom = 1; face = nil }
        .onChange(of: face) { _, _ in yaw = 0; pitch = 0 }
        .help(poses.isEmpty ? "Drag to orbit · pinch or ± to zoom · double-click to reset"
              : "Follows the camera angle from the footage · drag to adjust · pinch or ± to zoom · double-click to reset")
        .accessibilityLabel("3D replay of the reconstructed solve")
    }
}

/// Right half of side-by-side review: the replay cube with its status and the moves around the playhead.
struct CubeReplayPane: View {
    @ObservedObject var playback: PlaybackModel
    @ObservedObject var runner: ReconstructionRunner
    @State private var hovering = false

    var body: some View {
        ZStack {
            Color(white: 0.11)
            if let timeline = playback.replay, !timeline.steps.isEmpty {
                TimelineView(.animation(paused: !playback.isPlaying)) { _ in
                    CubeReplayView(timeline: timeline, poses: playback.reconstruction?.poseKeyframes ?? [],
                                   time: playback.liveTime, zoom: $playback.replayZoom, face: $playback.replayFace)
                }
                .overlay(alignment: .topLeading) { statusChip(timeline).padding(8) }
                .overlay(alignment: .topTrailing) { faceButtons.padding(8) }
                .overlay(alignment: .bottomTrailing) {
                    if hovering {
                        HStack(spacing: 6) {
                            Button { playback.zoomReplay(by: 1 / 1.25) } label: { Image(systemName: "minus") }
                                .help("Zoom out (-)").accessibilityLabel("Zoom out")
                            Text("\(playback.replayZoom, specifier: "%.1f")×").monospacedDigit()
                            Button { playback.zoomReplay(by: 1.25) } label: { Image(systemName: "plus") }
                                .help("Zoom in (=)").accessibilityLabel("Zoom in")
                        }
                        .buttonStyle(.borderless).controlSize(.small)
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(.regularMaterial, in: Capsule()).padding(8)
                    }
                }
            } else {
                placeholder
            }
        }
        .clipped()
        .onHover { hovering = $0 }
    }

    /// Quick views: follow the camera, or one face head-on.
    private var faceButtons: some View {
        let follows = !(playback.reconstruction?.poseKeyframes.isEmpty ?? true)
        return HStack(spacing: 1) {
            Button { playback.replayFace = nil } label: {
                Image(systemName: follows ? "video" : "cube").frame(width: 22, height: 18)
            }
            .help(follows ? "Follow the camera angle in the video" : "Default angle")
            .background(playback.replayFace == nil ? Color.accentColor.opacity(0.35) : .clear, in: RoundedRectangle(cornerRadius: 4))
            ForEach(Array("UFRLBD"), id: \.self) { face in
                Button { playback.replayFace = face } label: {
                    Text(String(face)).font(.system(.callout, design: .monospaced).weight(.semibold)).frame(width: 22, height: 18)
                }
                .help("Show the \(String(face)) face")
                .background(playback.replayFace == face ? Color.accentColor.opacity(0.35) : .clear, in: RoundedRectangle(cornerRadius: 4))
            }
        }
        .buttonStyle(.plain)
        .padding(3)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
    }

    @ViewBuilder private var placeholder: some View {
        VStack(spacing: 8) {
            Image(systemName: "cube.transparent").font(.system(size: 34)).foregroundStyle(.secondary)
            if runner.isRunning && runner.solveID == playback.selectedSolveID {
                ProgressView().controlSize(.small)
                Text(runner.status ?? "Reconstructing…").font(.caption).foregroundStyle(.secondary)
            } else {
                Text("No reconstruction yet").font(.callout).foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    Button("Reconstruct Moves") { playback.reconstruct() }
                        .buttonStyle(.borderedProminent).disabled(!playback.canReconstruct)
                    Button("Import…") { playback.importReconstruction() }
                }.controlSize(.small)
            }
        }
        .padding()
    }

    private func statusChip(_ timeline: ReplayTimeline) -> some View {
        let (text, color): (String, Color) = {
            switch timeline.status {
            case .verified: return ("Scramble verified", .green)
            case .derived: return ("Start derived from the finish", .secondary)
            case .partial(let from): return ("Reconstructed from \(PlaybackModel.timestamp(from))", .orange)
            case .mismatch: return ("Does not solve the entered scramble", .red)
            case .empty: return ("No moves", .secondary)
            }
        }()
        let before = timeline.replayStart.map { playback.liveTime < $0 - 0.05 } ?? false
        return HStack(spacing: 4) {
            StatusDot(color: color)
            Text(before && timeline.status != .verified ? "\(text) · before the replay" : text)
        }
        .font(.caption)
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(.regularMaterial, in: Capsule())
        .help(timeline.status == .derived
              ? "Moves were reconstructed backward from the solved finish. Enter the scramble to verify them."
              : "")
    }
}

/// A ribbon of the solve's moves under the video and cube. The current move stays in the center box and
/// the ribbon slides past it; each move is underlined in its phase color. Click a move to seek there.
struct MoveStrip: View {
    @ObservedObject var playback: PlaybackModel
    let timeline: ReplayTimeline
    private let cell: CGFloat = 48

    var body: some View {
        TimelineView(.animation(paused: !playback.isPlaying)) { _ in
            let time = playback.liveTime
            let current = timeline.stepIndex(at: time)
            // While playing, slide in over a tenth of a second after each move starts; paused or seeking, snap.
            let position: Double = {
                guard let current else { return -1 }
                guard playback.isPlaying else { return Double(current) }
                let u = min(1, max(0, (time - timeline.steps[current].start) / 0.1))
                return Double(current) - 1 + u * u * (3 - 2 * u)
            }()
            GeometryReader { geometry in
                let center = geometry.size.width / 2
                let reach = Int(geometry.size.width / cell / 2) + 2
                let base = Int(position.rounded())
                ZStack {
                    RoundedRectangle(cornerRadius: 6).fill(Color.accentColor.opacity(0.22))
                        .frame(width: cell, height: geometry.size.height - 6)
                        .position(x: center, y: geometry.size.height / 2)
                    ForEach(max(0, base - reach)..<min(timeline.steps.count, base + reach + 1), id: \.self) { index in
                        moveCell(index, current: current)
                            .frame(width: cell, height: geometry.size.height)
                            .position(x: center + CGFloat(Double(index) - position) * cell, y: geometry.size.height / 2)
                    }
                }
                .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.12),
                                             .init(color: .black, location: 0.88), .init(color: .clear, location: 1)],
                                     startPoint: .leading, endPoint: .trailing))
                .overlay(alignment: .leading) {
                    Text(current.flatMap { playback.segmentAt(timeline.steps[$0].start)?.type.shortTitle } ?? "")
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(.regularMaterial, in: Capsule()).padding(.leading, 8)
                }
                .overlay(alignment: .trailing) {
                    Text("\(min(timeline.steps.count, (current ?? -1) + 1))/\(timeline.steps.count)")
                        .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(.regularMaterial, in: Capsule()).padding(.trailing, 8)
                }
            }
        }
        .frame(height: 46)
        .background(Color(white: 0.09))
        .clipped()
    }

    private func moveCell(_ index: Int, current: Int?) -> some View {
        let step = timeline.steps[index]
        let isCurrent = index == current
        let isPast = current.map { index < $0 } ?? false
        let color: Color = isCurrent ? .primary : step.move.isRotation ? .purple : step.inferred ? .secondary : .primary
        return Button { playback.seek(to: step.start) } label: {
            VStack(spacing: 3) {
                Text(step.move.notation)
                    .font(.system(size: isCurrent ? 22 : 18, weight: isCurrent ? .bold : .medium, design: .monospaced))
                    .italic(step.inferred)
                    .foregroundStyle(color)
                    .opacity(isPast && !isCurrent ? 0.45 : 1)
                RoundedRectangle(cornerRadius: 1)
                    .fill(playback.segmentAt(step.start)?.type.color ?? .clear)
                    .frame(width: cell - 14, height: 3)
                    .opacity(isPast && !isCurrent ? 0.45 : 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(PlaybackModel.timestamp(step.start))\(step.inferred ? " · inferred" : "")")
    }
}
