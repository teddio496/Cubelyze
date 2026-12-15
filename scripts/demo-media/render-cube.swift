// Renders synthetic solve footage for README media and manual testing: a 3x3 cube in a
// fixed three-quarter view, turning layer by layer. No real person or recording is involved.
//
// Usage: render-cube <spec.json> <timings.json>  (raw BGRA frames go to stdout for ffmpeg)
// Spec: {"width":1280,"height":720,"fps":30,"setup":"<moves applied before frame 0>",
//        "steps":[{"label":"inspection","hold":1.5}, {"label":"cross","moves":"F' D R2","tps":5}, ...]}
// Timings: [{"label","start","end"}] in seconds, one per step, for seeding analysis.
// Move conventions match scripts/generate-ll-names.py (R/U/F/S/r/u/f/x/y/z clockwise; L/D/B/M/E/l/d/b mirrored).
import CoreGraphics
import Foundation

struct V { var x, y, z: Double }
func + (a: V, b: V) -> V { V(x: a.x + b.x, y: a.y + b.y, z: a.z + b.z) }
func - (a: V, b: V) -> V { V(x: a.x - b.x, y: a.y - b.y, z: a.z - b.z) }
func * (a: V, s: Double) -> V { V(x: a.x * s, y: a.y * s, z: a.z * s) }
func dot(_ a: V, _ b: V) -> Double { a.x * b.x + a.y * b.y + a.z * b.z }
func cross(_ a: V, _ b: V) -> V { V(x: a.y * b.z - a.z * b.y, y: a.z * b.x - a.x * b.z, z: a.x * b.y - a.y * b.x) }
func norm(_ a: V) -> V { a * (1 / dot(a, a).squareRoot()) }

/// Right-handed rotation about a coordinate axis. A clockwise quarter turn is -90°.
func rotate(_ v: V, axis: Int, angle: Double) -> V {
    let c = cos(angle), s = sin(angle)
    switch axis {
    case 0: return V(x: v.x, y: v.y * c - v.z * s, z: v.y * s + v.z * c)
    case 1: return V(x: v.x * c + v.z * s, y: v.y, z: -v.x * s + v.z * c)
    default: return V(x: v.x * c - v.y * s, y: v.x * s + v.y * c, z: v.z)
    }
}
func snapped(_ v: V) -> V { V(x: v.x.rounded(), y: v.y.rounded(), z: v.z.rounded()) }

struct Cubie { var position: V; var stickers: [(normal: V, color: Character)] }

let moveTable: [Character: (axis: Int, layer: (V) -> Bool, quarter: Int)] = [
    "R": (0, { $0.x > 0.5 }, 1), "L": (0, { $0.x < -0.5 }, 3), "M": (0, { abs($0.x) < 0.5 }, 3),
    "U": (1, { $0.y > 0.5 }, 1), "D": (1, { $0.y < -0.5 }, 3), "E": (1, { abs($0.y) < 0.5 }, 3),
    "F": (2, { $0.z > 0.5 }, 1), "B": (2, { $0.z < -0.5 }, 3), "S": (2, { abs($0.z) < 0.5 }, 1),
    "r": (0, { $0.x > -0.5 }, 1), "l": (0, { $0.x < 0.5 }, 3),
    "u": (1, { $0.y > -0.5 }, 1), "d": (1, { $0.y < 0.5 }, 3),
    "f": (2, { $0.z > -0.5 }, 1), "b": (2, { $0.z < 0.5 }, 3),
    "x": (0, { _ in true }, 1), "y": (1, { _ in true }, 1), "z": (2, { _ in true }, 1),
]

struct Move { let axis: Int; let layer: (V) -> Bool; let quarters: Int; let isRotation: Bool }
func parse(_ text: String) -> [Move] {
    text.split(separator: " ").map { token in
        let entry = moveTable[token.first!]!
        let amount = token.contains("2") ? 2 : token.contains("'") ? 3 : 1
        return Move(axis: entry.axis, layer: entry.layer, quarters: (entry.quarter * amount) % 4,
                    isRotation: "xyz".contains(token.first!))
    }
}

func solvedCube() -> [Cubie] {
    let faces: [(V, Character)] = [(V(x: 0, y: 1, z: 0), "U"), (V(x: 0, y: -1, z: 0), "D"), (V(x: 0, y: 0, z: 1), "F"),
                                   (V(x: 0, y: 0, z: -1), "B"), (V(x: 1, y: 0, z: 0), "R"), (V(x: -1, y: 0, z: 0), "L")]
    var cubies: [Cubie] = []
    for x in -1...1 { for y in -1...1 { for z in -1...1 where x != 0 || y != 0 || z != 0 {
        let p = V(x: Double(x), y: Double(y), z: Double(z))
        cubies.append(Cubie(position: p, stickers: faces.filter { dot($0.0, p) > 0.5 }.map { ($0.0, $0.1) }))
    } } }
    return cubies
}

func apply(_ move: Move, to cube: inout [Cubie]) {
    let angle = -Double.pi / 2 * Double(move.quarters == 3 ? -1 : move.quarters)
    for i in cube.indices where move.layer(cube[i].position) {
        cube[i].position = snapped(rotate(cube[i].position, axis: move.axis, angle: angle))
        cube[i].stickers = cube[i].stickers.map { (snapped(rotate($0.normal, axis: move.axis, angle: angle)), $0.color) }
    }
}

// MARK: - Spec

struct Step: Decodable { let label: String; let moves: String?; let tps: Double?; let hold: Double? }
struct Spec: Decodable { let width: Int; let height: Int; let fps: Double; let setup: String?; let steps: [Step] }
let spec = try JSONDecoder().decode(Spec.self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))

// MARK: - Drawing

let palette: [Character: CGColor] = [
    "U": CGColor(red: 1.0, green: 0.84, blue: 0.0, alpha: 1), "D": CGColor(red: 0.96, green: 0.96, blue: 0.94, alpha: 1),
    "F": CGColor(red: 0.0, green: 0.62, blue: 0.33, alpha: 1), "B": CGColor(red: 0.0, green: 0.32, blue: 0.73, alpha: 1),
    "R": CGColor(red: 0.80, green: 0.10, blue: 0.12, alpha: 1), "L": CGColor(red: 1.0, green: 0.45, blue: 0.0, alpha: 1),
]
let eye = V(x: 4.4, y: 4.6, z: 7.2)
let forward = norm(V(x: 0, y: 0.15, z: 0) - eye)
let right = norm(cross(forward, V(x: 0, y: 1, z: 0)))
let up = cross(right, forward)
let width = spec.width, height = spec.height
let focal = Double(height) * 1.55
let light = norm(V(x: 0.4, y: 1, z: 0.7))

func project(_ p: V) -> CGPoint {
    let d = p - eye
    let depth = dot(d, forward)
    return CGPoint(x: Double(width) / 2 + dot(d, right) * focal / depth,
                   y: Double(height) * 0.53 - dot(d, up) * focal / depth)
}

let colorSpace = CGColorSpaceCreateDeviceRGB()
let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                        space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
context.setShouldAntialias(true)
let background = CGGradient(colorsSpace: colorSpace, colors: [CGColor(red: 0.20, green: 0.21, blue: 0.23, alpha: 1),
                                                              CGColor(red: 0.08, green: 0.08, blue: 0.09, alpha: 1)] as CFArray,
                            locations: [0, 1])!

func shade(_ color: CGColor, _ normal: V) -> CGColor {
    let k = 0.62 + 0.38 * max(0, dot(normal, light))
    let c = color.components!
    return CGColor(red: c[0] * k, green: c[1] * k, blue: c[2] * k, alpha: 1)
}

func draw(_ cube: [Cubie], turning: Move?, angle: Double) {
    context.drawLinearGradient(background, start: CGPoint(x: 0, y: height), end: CGPoint(x: 0, y: 0), options: [])
    // Soft floor shadow.
    context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 0.35))
    let base = project(V(x: 0, y: -1.75, z: 0))
    context.fillEllipse(in: CGRect(x: base.x - 230, y: Double(height) - base.y - 26, width: 460, height: 52))

    struct Quad { let points: [CGPoint]; let depth: Double; let fill: CGColor; let inset: CGColor? }
    var quads: [Quad] = []
    for cubie in cube {
        let moving = turning.map { $0.layer(cubie.position) } ?? false
        let place: (V) -> V = { moving ? rotate($0, axis: turning!.axis, angle: angle) : $0 }
        let center = place(cubie.position)
        for axis in 0..<3 { for sign in [-1.0, 1.0] {
            var n0 = V(x: 0, y: 0, z: 0)
            if axis == 0 { n0.x = sign } else if axis == 1 { n0.y = sign } else { n0.z = sign }
            let n = place(n0)
            let faceCenter = center + n * 0.5
            guard dot(n, eye - faceCenter) > 0 else { continue }
            let a0 = axis == 0 ? V(x: 0, y: 1, z: 0) : V(x: 1, y: 0, z: 0)
            let b0 = cross(n0, a0)
            let a = place(a0) * 0.5, b = place(b0) * 0.5
            let corners = [faceCenter + a + b, faceCenter + a - b, faceCenter - a - b, faceCenter - a + b].map(project)
            let sticker = cubie.stickers.first { dot($0.normal, n0) > 0.5 }?.color
            quads.append(Quad(points: corners, depth: dot(faceCenter - eye, forward), fill: CGColor(red: 0.05, green: 0.05, blue: 0.05, alpha: 1),
                              inset: sticker.map { shade(palette[$0]!, n) }))
        } }
    }
    for quad in quads.sorted(by: { $0.depth > $1.depth }) {
        let flipped = quad.points.map { CGPoint(x: $0.x, y: Double(height) - $0.y) }
        context.beginPath(); context.addLines(between: flipped); context.closePath()
        context.setFillColor(quad.fill); context.fillPath()
        guard let inset = quad.inset else { continue }
        let mid = CGPoint(x: flipped.map(\.x).reduce(0, +) / 4, y: flipped.map(\.y).reduce(0, +) / 4)
        let inner = flipped.map { CGPoint(x: mid.x + ($0.x - mid.x) * 0.86, y: mid.y + ($0.y - mid.y) * 0.86) }
        context.beginPath(); context.addLines(between: inner); context.closePath()
        context.setFillColor(inset); context.fillPath()
    }
}

let stdout = FileHandle.standardOutput
func emit() {
    let data = Data(bytesNoCopy: context.data!, count: width * height * 4, deallocator: .none)
    stdout.write(data)
}

// MARK: - Timeline

var cube = solvedCube()
if let setup = spec.setup { for move in parse(setup) { apply(move, to: &cube) } }
var frame = 0
var timings: [[String: Any]] = []
func now() -> Double { Double(frame) / spec.fps }

for step in spec.steps {
    let start = now()
    if let hold = step.hold {
        let frames = Int((hold * spec.fps).rounded())
        for _ in 0..<frames { draw(cube, turning: nil, angle: 0); emit(); frame += 1 }
    }
    if let text = step.moves, !text.isEmpty {
        let tps = step.tps ?? 5
        for move in parse(text) {
            // Half turns take a little longer; whole-cube rotations a little longer still.
            let seconds = (move.quarters == 2 ? 1.35 : 1) * (move.isRotation ? 1.4 : 1) / tps
            let frames = max(2, Int((seconds * spec.fps).rounded()))
            let total = -Double.pi / 2 * Double(move.quarters == 3 ? -1 : move.quarters)
            for i in 1...frames {
                let t = Double(i) / Double(frames)
                let eased = t < 0.5 ? 2 * t * t : 1 - pow(-2 * t + 2, 2) / 2
                if i == frames { apply(move, to: &cube); draw(cube, turning: nil, angle: 0) }
                else { draw(cube, turning: move, angle: total * eased) }
                emit(); frame += 1
            }
        }
    }
    timings.append(["label": step.label, "start": start, "end": now()])
}
try JSONSerialization.data(withJSONObject: timings, options: [.prettyPrinted])
    .write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
