import SwiftUI
import CoreText

/// A slot is relative to the solver's grip at the start of the phase, never to colors.
enum F2LSlot: String, CaseIterable {
    case frontRight = "FR", frontLeft = "FL", backLeft = "BL", backRight = "BR"

    var title: String {
        switch self {
        case .frontRight: return "Front right"
        case .frontLeft: return "Front left"
        case .backLeft: return "Back left"
        case .backRight: return "Back right"
        }
    }
    var quarterTurns: Int {
        switch self {
        case .frontRight: return 0
        case .frontLeft: return 1
        case .backLeft: return 2
        case .backRight: return 3
        }
    }
    var cameraYaw: Double { -Double.pi / 4 + Double(quarterTurns) * Double.pi / 2 }
}

/// Shared Core Graphics renderer. Static thumbnails use it once on a cache actor;
/// only the selected, draggable cube redraws while its camera moves.
private struct CubeArtwork {
    let stickers: [[Int?]]
    let slot: F2LSlot
    let isPair: Bool
    // One reference scheme illustrates every equivalent physical color case.
    // Slot changes rotate this same white/green/red pair without recoloring it.
    private static let symbols = ["U", "R", "F", "D", "L", "B"]
    private static let rgb: [(CGFloat, CGFloat, CGFloat)] = [
        (1, 0.83, 0.08), (0.91, 0.15, 0.13), (0.10, 0.70, 0.31),
        (0.96, 0.96, 0.96), (1, 0.43, 0.08), (0.12, 0.39, 0.91)
    ]

    init(cubeCase: CubeCase, turns: Int, slot: F2LSlot) {
        self.slot = cubeCase.mask == .pair ? slot : .frontRight
        isPair = cubeCase.mask == .pair
        var faces = Array(repeating: [Int?](repeating: nil, count: 9), count: 6)
        let corners = [[(0, 8), (1, 0), (2, 2)], [(0, 6), (2, 0), (4, 2)],
                       [(0, 0), (4, 0), (5, 2)], [(0, 2), (5, 0), (1, 2)],
                       [(3, 2), (2, 8), (1, 6)]]
        let edges = [[(0, 7), (2, 1)], [(0, 3), (4, 1)], [(0, 1), (5, 1)],
                     [(0, 5), (1, 1)], [(2, 5), (1, 3)]]
        func paint(_ locations: [(Int, Int)], _ colors: [Int?], _ orientation: Int = 0) {
            for i in colors.indices {
                let (face, index) = locations[(i + orientation) % locations.count]
                faces[face][index] = colors[i]
            }
        }
        for face in 0..<6 { faces[face][4] = face }
        switch cubeCase.state.turned(turns) {
        case let .orientation(c, e):
            for i in 0..<4 {
                if cubeCase.mask != .edgesOnly { paint(corners[i], [0, nil, nil], c[i]) }
                paint(edges[i], [0, nil], e[i])
            }
        case let .permutation(c, e):
            let cornerColors = [[0, 1, 2], [0, 2, 4], [0, 4, 5], [0, 5, 1]]
            let edgeColors = [[0, 2], [0, 4], [0, 5], [0, 1]]
            for i in 0..<4 {
                paint(corners[i], cornerColors[c[i]].map { Optional($0) })
                if cubeCase.mask != .cornersOnly { paint(edges[i], edgeColors[e[i]].map { Optional($0) }) }
            }
        case let .pair(c, t, e, f):
            paint(corners[c], [3, 2, 1], t)
            paint(edges[e], [2, 1], f)
        }
        stickers = faces
    }

    private func slotRotated(_ point: SIMD3<Double>) -> SIMD3<Double> {
        var p = point
        for _ in 0..<slot.quarterTurns { p = SIMD3(-p.z, p.y, p.x) }
        return p
    }

    private func slotFace(_ face: Int) -> Int {
        var result = face
        let next = [0, 2, 4, 3, 5, 1]
        for _ in 0..<slot.quarterTurns { result = next[result] }
        return result
    }

    /// Standard last-layer diagram: U face from above with the top row of each side as a strip.
    func drawTopDown(in context: CGContext, size: CGSize) {
        let strip = 0.32, gap = 0.06
        let cell = min(size.width, size.height) / (3 + 2 * (strip + gap) + 0.1)
        let origin = CGPoint(x: (size.width - cell * 3) / 2, y: (size.height - cell * 3) / 2)
        func fill(_ identity: Int?, _ rect: CGRect) {
            let color = identity.map { Self.rgb[$0] } ?? (0.33, 0.33, 0.33)
            context.setFillColor(CGColor(red: color.0, green: color.1, blue: color.2, alpha: 1))
            context.addPath(CGPath(roundedRect: rect.insetBy(dx: cell * 0.04, dy: cell * 0.04),
                                   cornerWidth: cell * 0.08, cornerHeight: cell * 0.08, transform: nil))
            context.fillPath()
        }
        context.setFillColor(CGColor(gray: 0.07, alpha: 1))
        context.fill(CGRect(x: origin.x, y: origin.y, width: cell * 3, height: cell * 3))
        // U face: index row 0 is the back, column 0 is the left.
        for index in 0..<9 {
            fill(stickers[0][index], CGRect(x: origin.x + CGFloat(index % 3) * cell,
                                            y: origin.y + CGFloat(index / 3) * cell, width: cell, height: cell))
        }
        let depth = cell * strip, offset = cell * gap
        for i in 0..<3 {
            let along = CGFloat(i) * cell
            fill(stickers[2][i], CGRect(x: origin.x + along, y: origin.y + cell * 3 + offset, width: cell, height: depth))
            fill(stickers[5][i], CGRect(x: origin.x + CGFloat(2 - i) * cell, y: origin.y - offset - depth, width: cell, height: depth))
            fill(stickers[4][i], CGRect(x: origin.x - offset - depth, y: origin.y + along, width: depth, height: cell))
            fill(stickers[1][i], CGRect(x: origin.x + cell * 3 + offset, y: origin.y + CGFloat(2 - i) * cell, width: depth, height: cell))
        }
    }

    func draw(in context: CGContext, size: CGSize, yaw: Double, pitch: Double) {
        let scale = min(size.width, size.height) * 0.29
        let ca = cos(yaw), sa = sin(yaw), ce = cos(pitch), se = sin(pitch)
        func rotate(_ point: SIMD3<Double>) -> SIMD3<Double> {
            let p = slotRotated(point)
            let x = p.x * ca + p.z * sa
            let z = -p.x * sa + p.z * ca
            return SIMD3(x, p.y * ce - z * se, p.y * se + z * ce)
        }
        func point(_ face: Int, _ u: Double, _ v: Double) -> SIMD3<Double> {
            switch face {
            case 0: return SIMD3(2 * u - 1, 1, 2 * v - 1)
            case 3: return SIMD3(2 * u - 1, -1, 1 - 2 * v)
            case 2: return SIMD3(2 * u - 1, 1 - 2 * v, 1)
            case 5: return SIMD3(1 - 2 * u, 1 - 2 * v, -1)
            case 1: return SIMD3(1, 1 - 2 * v, 1 - 2 * u)
            default: return SIMD3(-1, 1 - 2 * v, 2 * u - 1)
            }
        }
        func project(_ p: SIMD3<Double>) -> CGPoint {
            let r = rotate(p)
            return CGPoint(x: size.width / 2 + CGFloat(r.x) * scale,
                           y: size.height / 2 - CGFloat(r.y) * scale)
        }
        func polygon(_ face: Int, _ u: Double, _ v: Double, _ width: Double) -> CGPath {
            let path = CGMutablePath()
            path.move(to: project(point(face, u, v)))
            path.addLine(to: project(point(face, u + width, v)))
            path.addLine(to: project(point(face, u + width, v + width)))
            path.addLine(to: project(point(face, u, v + width)))
            path.closeSubpath()
            return path
        }
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, max(7, scale * 0.22), nil)
        let markerLines = Self.symbols.map { symbol in
            CTLineCreateWithAttributedString(NSAttributedString(string: symbol, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0.06, alpha: 1)
            ]))
        }
        func marker(_ identity: Int, at location: CGPoint) {
            let line = markerLines[slotFace(identity)]
            let width = CTLineGetTypographicBounds(line, nil, nil, nil)
            context.saveGState()
            context.translateBy(x: location.x, y: location.y)
            context.scaleBy(x: 1, y: -1)
            context.textMatrix = .identity
            context.textPosition = CGPoint(x: -width / 2, y: -CTFontGetSize(font) * 0.35)
            CTLineDraw(line, context)
            context.restoreGState()
        }
        let visibleFaces = (0..<6).filter { rotate(point($0, 0.5, 0.5)).z > 0.001 }
            .sorted { rotate(point($0, 0.5, 0.5)).z < rotate(point($1, 0.5, 0.5)).z }
        for face in visibleFaces {
            context.setFillColor(CGColor(gray: 0.07, alpha: 1))
            context.addPath(polygon(face, 0, 0, 1))
            context.fillPath()
            let light = 0.78 + 0.22 * max(0, rotate(point(face, 0.5, 0.5)).y)
            for index in 0..<9 {
                let inset = 0.014
                let u = Double(index % 3) / 3 + inset
                let v = Double(index / 3) / 3 + inset
                let tile = polygon(face, u, v, 1.0 / 3 - 2 * inset)
                let identity = stickers[face][index]
                let color = identity.map { Self.rgb[$0] } ?? (0.35, 0.35, 0.35)
                context.setFillColor(CGColor(red: color.0 * light, green: color.1 * light,
                                             blue: color.2 * light, alpha: 1))
                context.addPath(tile)
                context.fillPath()
                if index == 4 {
                    marker(face, at: project(point(face, 0.5, 0.5)))
                }
                // The empty destination stays visible even when the pair is on U.
                if isPair && ((face == 2 && [5, 8].contains(index)) || (face == 1 && [3, 6].contains(index))) {
                    context.setStrokeColor(CGColor(red: 0.15, green: 0.9, blue: 1, alpha: 1))
                    context.setLineWidth(max(1.3, scale * 0.04))
                    context.addPath(tile)
                    context.strokePath()
                }
            }
        }
    }
}

private actor CaseThumbnailCache {
    static let shared = CaseThumbnailCache()
    private let images = NSCache<NSString, CGImage>()

    init() { images.countLimit = 384 }

    func image(for cubeCase: CubeCase, slot: F2LSlot) -> CGImage? {
        let key = "\(cubeCase.id)/\(slot.rawValue)" as NSString
        if let image = images.object(forKey: key) { return image }
        // Render off the main actor at 2x. No cube geometry runs in scrolling cells.
        let dimension = 288
        guard let context = CGContext(data: nil, width: dimension, height: dimension,
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.translateBy(x: 0, y: CGFloat(dimension))
        context.scaleBy(x: 2, y: -2)
        let artwork = CubeArtwork(cubeCase: cubeCase, turns: cubeCase.referenceTurns, slot: slot)
        if artwork.isPair {
            artwork.draw(in: context, size: CGSize(width: 144, height: 144), yaw: slot.cameraYaw, pitch: .pi / 6)
        } else {
            artwork.drawTopDown(in: context, size: CGSize(width: 144, height: 144))
        }
        guard let image = context.makeImage() else { return nil }
        images.setObject(image, forKey: key)
        return image
    }
}

struct CaseThumbnail: View, Equatable {
    let cubeCase: CubeCase
    let slot: F2LSlot
    @State private var bitmap: CGImage?
    @State private var loadedKey: String?
    private var key: String { "\(cubeCase.id)/\(slot.rawValue)" }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.key == rhs.key }

    var body: some View {
        ZStack {
            if let bitmap, loadedKey == key {
                Image(decorative: bitmap, scale: 2).resizable().interpolation(.high).scaledToFit()
            } else {
                RoundedRectangle(cornerRadius: 8).fill(.quaternary)
                    .overlay(Image(systemName: "cube").foregroundStyle(.tertiary))
            }
        }
        .accessibilityHidden(true)
        .task(id: key) {
            let requestedKey = key
            let image = await CaseThumbnailCache.shared.image(for: cubeCase, slot: slot)
            guard !Task.isCancelled else { return }
            bitmap = image
            loadedKey = requestedKey
        }
    }
}

struct CaseDiagram: View {
    let cubeCase: CubeCase
    var turns = 0
    var slot: F2LSlot = .frontRight
    var interactive = false
    @State private var yawOffset = 0.0
    @State private var pitch = Double.pi / 6
    @GestureState private var dragOffset = CGSize.zero

    var body: some View {
        let artwork = CubeArtwork(cubeCase: cubeCase, turns: turns, slot: slot)
        Canvas { context, size in
            let yaw = artwork.slot.cameraYaw + yawOffset + Double(dragOffset.width) * 0.012
            let elevation = min(1.4, max(-1.4, pitch - Double(dragOffset.height) * 0.012))
            context.withCGContext { cg in
                // Last-layer cases read best top-down until the user drags to inspect in 3D.
                if !artwork.isPair && yawOffset == 0 && pitch == Double.pi / 6 && dragOffset == .zero {
                    artwork.drawTopDown(in: cg, size: size)
                } else {
                    artwork.draw(in: cg, size: size, yaw: yaw, pitch: elevation)
                }
            }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 3)
            .updating($dragOffset) { value, state, _ in state = value.translation }
            .onEnded { value in
                yawOffset += Double(value.translation.width) * 0.012
                pitch = min(1.4, max(-1.4, pitch - Double(value.translation.height) * 0.012))
            }, including: interactive ? .all : .none)
        .onTapGesture(count: 2) { if interactive { resetCamera() } }
        .onChange(of: slot) { _, _ in resetCamera() }
        .accessibilityLabel("\(cubeCase.name), reference-color 3D cube\(artwork.isPair ? ", target \(slot.title)" : "")")
        .accessibilityHint(interactive ? "Drag to inspect all faces. Double-click to reset." : "")
        .help(interactive ? "Drag to inspect in 3D · double-click to reset. Colors are a reference: match shape and sticker relationships to your own cube\(artwork.isPair ? "; cyan marks the target slot, relative to your grip" : "")." : "")
    }

    private func resetCamera() { yawOffset = 0; pitch = .pi / 6 }
}

extension CubeCase {
    /// Compact label for timeline blocks and grid tiles.
    var shortName: String {
        if family == "f2l", name.hasPrefix("F2L ") { return "#" + name.dropFirst(4) }
        if family == "oll", name.hasPrefix("OLL "), Int(name.dropFirst(4)) != nil { return "#" + name.dropFirst(4) }
        if name.hasSuffix(" perm") { return String(name.dropLast(5)) }
        if let range = name.range(of: " pattern ") { return "pattern " + name[range.upperBound...] }
        return name
    }
}

/// Compact, inline picker: slot, selected case, search, grid. No modal, no nested scrolling.
struct CasePicker: View {
    let phaseID: String
    let selection: SolveCaseSelection?
    var focusRequest = 0
    let onSelect: (SolveCaseSelection?) -> Void
    @State private var query = ""
    @State private var group = "All"
    @State private var pendingSlot: F2LSlot = .frontRight
    @FocusState private var searchFocused: Bool

    private var cases: [CubeCase] { CaseCatalog.cases(for: phaseID) }
    private var isPair: Bool { CaseCatalog.phaseFamilies[phaseID] == "f2l" }
    private var groups: [String] { ["All"] + Set(cases.map(\.group)).sorted() }
    private var selected: CubeCase? { selection.flatMap { CaseCatalog.find($0.caseID) } }
    private var slot: F2LSlot { selection?.slot.flatMap(F2LSlot.init(rawValue:)) ?? pendingSlot }
    private var turns: Int { selection?.recognitionTurns ?? selected?.referenceTurns ?? 0 }
    private var filtered: [CubeCase] {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        // A bare number matches that case number exactly ("5" → F2L 5 / OLL 5), not 15, 25…
        if let number = Int(search) {
            let exact = cases.filter { $0.name.hasSuffix(" \(number)") || $0.aliases.contains("OLL \(number)") }
            if !exact.isEmpty { return exact + cases.filter { !exact.map(\.id).contains($0.id) && $0.matches(search) } }
        }
        return cases.filter { (group == "All" || $0.group == group) && $0.matches(search) }
    }

    private func choose(_ item: CubeCase) {
        onSelect(SolveCaseSelection(caseID: item.id, recognitionTurns: nil, slot: isPair ? slot.rawValue : nil))
        query = ""
        searchFocused = false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if isPair {
                Picker("Slot", selection: Binding(get: { slot }, set: { target in
                    pendingSlot = target
                    if var value = selection { value.slot = target.rawValue; onSelect(value) }
                })) {
                    ForEach([F2LSlot.frontLeft, .frontRight, .backLeft, .backRight], id: \.rawValue) {
                        Text($0.rawValue).tag($0).help($0.title)
                    }
                }
                .pickerStyle(.segmented).labelsHidden()
                .help("Target slot, relative to how you hold the cube at this phase")
            }
            if let selected {
                HStack(alignment: .top, spacing: 8) {
                    CaseDiagram(cubeCase: selected, turns: turns, slot: slot, interactive: true)
                        .frame(width: 104, height: 104)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(selected.name).fontWeight(.semibold)
                        Text(selected.group).font(.caption).foregroundStyle(.secondary)
                        if isPair && selection?.slot == nil {
                            Text("No slot saved").font(.caption).foregroundStyle(.orange)
                        }
                        Spacer(minLength: 0)
                        HStack(spacing: 4) {
                            Button { var value = selection!; value.recognitionTurns = (turns + 1) % 4; onSelect(value) } label: {
                                Image(systemName: "arrow.clockwise")
                            }.help("Turn U to match the angle you saw (does not change the case)")
                            if selection?.recognitionTurns != nil {
                                Button { var value = selection!; value.recognitionTurns = nil; onSelect(value) } label: {
                                    Image(systemName: "arrow.uturn.backward")
                                }.help("Reset U angle")
                            }
                            Button { onSelect(nil) } label: { Image(systemName: "xmark") }.help("Clear case")
                        }
                        .controlSize(.small)
                    }
                }
                .frame(height: 104)
            } else if let selection {
                Text("Unavailable case: \(selection.caseID)").font(.caption).textSelection(.enabled)
            }
            HStack(spacing: 4) {
                TextField(isPair ? "Case number or group  (C)" : "Case name or number  (C)", text: $query)
                    .textFieldStyle(.roundedBorder).focused($searchFocused)
                    .onSubmit { if let first = filtered.first { choose(first) } }
                    .onExitCommand { query = ""; searchFocused = false }
                Picker("Group", selection: $group) {
                    ForEach(groups, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden().fixedSize()
            }
            .controlSize(.small)
            if filtered.isEmpty { Text("No matching cases").font(.caption).foregroundStyle(.secondary) }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 62, maximum: 90), spacing: 4)], spacing: 4) {
                ForEach(Array(filtered.enumerated()), id: \.element.id) { index, item in
                    let isSelected = selection?.caseID == item.id
                    Button { choose(item) } label: {
                        VStack(spacing: 0) {
                            CaseThumbnail(cubeCase: item, slot: isPair ? slot : .frontRight)
                                .equatable().aspectRatio(1, contentMode: .fit)
                            Text(item.shortName).font(.caption2).lineLimit(1)
                        }
                        .padding(2)
                        .background(isSelected ? Color.accentColor.opacity(0.2) : Color.gray.opacity(0.06),
                                    in: RoundedRectangle(cornerRadius: 5))
                        .overlay(RoundedRectangle(cornerRadius: 5)
                            .stroke(isSelected ? Color.accentColor : index == 0 && searchFocused && !query.isEmpty ? Color.secondary : .clear,
                                    lineWidth: 1.5))
                    }
                    .buttonStyle(.plain)
                    .help("\(item.name) · \(item.group)")
                    .accessibilityLabel("\(item.name)\(isPair ? ", insert into \(slot.title)" : "")")
                    .accessibilityAddTraits(isSelected ? [.isSelected] : [])
                }
            }
        }
        .onChange(of: focusRequest) { _, _ in searchFocused = true }
    }
}
