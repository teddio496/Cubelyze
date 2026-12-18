import Charts
import SwiftUI

// MARK: - Shared timing analysis

extension ReplayTimeline {
    /// Whether the reconstructed moves cover footage starting at `time`.
    func covers(_ time: Double) -> Bool {
        guard !steps.isEmpty else { return false }
        if case .partial(let from) = status { return time >= from - 0.0005 }
        return true
    }

    /// Seconds from `start` to the first face turn inside [start, end): the look before turning.
    func recognition(start: Double, end: Double) -> Double? {
        guard covers(start), end > start else { return nil }
        guard let first = steps.first(where: { !$0.move.isRotation && $0.start >= start - 0.0005 && $0.start < end - 0.0005 })
        else { return nil }
        return min(end - start, max(0, first.start - start))
    }
}

/// Case families as tabs. Two-look steps share a tab but never a scale or median.
enum CaseTab: String, CaseIterable, Identifiable {
    case f2l = "F2L", oll = "OLL", twoLookOLL = "2-Look OLL", pll = "PLL", twoLookPLL = "2-Look PLL"
    var id: String { rawValue }

    var families: [(id: String, title: String)] {
        switch self {
        case .f2l: return [("f2l", "F2L pairs")]
        case .oll: return [("oll", "OLL")]
        case .twoLookOLL: return [("oll.edges", "Step 1 · Edges (EO)"), ("oll.corners", "Step 2 · Corners (CO)")]
        case .pll: return [("pll", "PLL")]
        case .twoLookPLL: return [("pll.corners", "Step 1 · Corners (CP)"), ("pll.edges", "Step 2 · Edges (EP)")]
        }
    }
    var counterpart: CaseTab? {
        switch self {
        case .oll: return .twoLookOLL
        case .twoLookOLL: return .oll
        case .pll: return .twoLookPLL
        case .twoLookPLL: return .pll
        case .f2l: return nil
        }
    }
    var color: Color {
        switch self {
        case .f2l: return SolveSegmentType.f2l1.color
        case .oll, .twoLookOLL: return SolveSegmentType.oll.color
        case .pll, .twoLookPLL: return SolveSegmentType.pll.color
        }
    }
    static func forFamily(_ family: String) -> CaseTab? { allCases.first { $0.families.contains { $0.id == family } } }
}

// MARK: - Case data

struct CaseOccurrence: Identifiable {
    let solve: Solve
    let segment: SolveSegment
    let recognition: Double?
    let turns: Int?
    let pauses: Int
    /// Seconds of marked pauses inside this phase.
    let paused: Double
    /// Solve and segment: copied solves may share segment IDs.
    var id: String { "\(solve.id)/\(segment.id)" }
    var duration: Double { segment.duration }
    var slot: F2LSlot? { segment.caseSelection?.slot.flatMap(F2LSlot.init(rawValue:)) }
}

struct CaseRow: Identifiable {
    let cubeCase: CubeCase
    /// Oldest first.
    let occurrences: [CaseOccurrence]
    var id: String { cubeCase.id }
    var count: Int { occurrences.count }
    var mean: Double { occurrences.reduce(0) { $0 + $1.duration } / Double(max(1, count)) }
    var best: Double { occurrences.map(\.duration).min() ?? 0 }
    var worst: Double { occurrences.map(\.duration).max() ?? 0 }
    /// Mean seconds paused per occurrence.
    var paused: Double { occurrences.reduce(0) { $0 + $1.paused } / Double(max(1, count)) }
    var pauseCount: Int { occurrences.reduce(0) { $0 + $1.pauses } }
    /// Share of the time spent before the first turn, over occurrences with reconstructed moves.
    var recognitionShare: Double? {
        let covered = occurrences.filter { $0.recognition != nil && $0.duration > 0 }
        guard !covered.isEmpty else { return nil }
        return covered.reduce(0) { $0 + $1.recognition! } / covered.reduce(0) { $0 + $1.duration }
    }
    var meanTurns: Double? {
        let turns = occurrences.compactMap(\.turns)
        return turns.isEmpty ? nil : Double(turns.reduce(0, +)) / Double(turns.count)
    }
    /// The slot this case was most often inserted into, for its thumbnail.
    var slot: F2LSlot {
        let slots = occurrences.compactMap(\.slot)
        return Dictionary(grouping: slots, by: { $0 }).max { $0.value.count < $1.value.count }?.key ?? .frontRight
    }
}

struct CaseSection: Identifiable {
    let id: String
    let title: String
    let rows: [CaseRow]
    let skips: [CaseOccurrence]
    var occurrences: Int { rows.reduce(0) { $0 + $1.count } }
    var median: Double? {
        let values = rows.flatMap { $0.occurrences.map(\.duration) }.sorted()
        guard !values.isEmpty else { return nil }
        return values.count % 2 == 1 ? values[values.count / 2] : (values[values.count / 2 - 1] + values[values.count / 2]) / 2
    }
}

enum CaseLibrary {
    /// Every tagged phase in the library, grouped by case family and then by case.
    static func sections(_ solves: [Solve], query: String) -> [String: CaseSection] {
        var byCase: [String: [CaseOccurrence]] = [:]
        for solve in solves.sorted(by: { $0.recordedAt < $1.recordedAt }) {
            let replay = solve.reconstruction.map(ReplayTimeline.init)
            for segment in solve.segments {
                guard let id = segment.caseSelection?.caseID, CaseCatalog.find(id) != nil else { continue }
                let pauses = solve.annotations.filter {
                    $0.category == .pause && $0.timing.start < segment.end && ($0.timing.end ?? $0.timing.start) >= segment.start
                }
                let paused = pauses.reduce(0.0) { total, pause in
                    total + max(0, min(segment.end, pause.timing.end ?? pause.timing.start) - max(segment.start, pause.timing.start))
                }
                let covered = replay.map { $0.covers(segment.start) } ?? false
                byCase[id, default: []].append(CaseOccurrence(
                    solve: solve, segment: segment,
                    recognition: replay?.recognition(start: segment.start, end: segment.end),
                    turns: covered ? MoveStats(timeline: replay!, start: segment.start, end: segment.end).turns : nil,
                    pauses: pauses.count, paused: paused))
            }
        }
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var result: [String: CaseSection] = [:]
        for tab in CaseTab.allCases {
            for family in tab.families {
                let cases = CaseCatalog.byFamily[family.id] ?? []
                let rows = cases.filter { $0.group != "Skip" && $0.matches(search) }.compactMap { item in
                    byCase[item.id].map { CaseRow(cubeCase: item, occurrences: $0) }
                }
                let skips = cases.filter { $0.group == "Skip" }.flatMap { byCase[$0.id] ?? [] }
                result[family.id] = CaseSection(id: family.id, title: family.title, rows: rows, skips: skips)
            }
        }
        return result
    }
}

// MARK: - Cases page

struct CaseStatsView: View {
    @ObservedObject var playback: PlaybackModel
    let query: String
    @AppStorage("CaseTab") private var storedTab = ""
    @AppStorage("CaseView") private var view = "Ranked"
    @AppStorage("CaseSort") private var sort = "Slowest"
    @State private var selectedID: String?

    private static let sorts = ["Slowest", "Time lost", "Most seen", "Least consistent", "Most paused", "Catalog"]

    var body: some View {
        let sections = CaseLibrary.sections(playback.librarySolves, query: query)
        let counts = Dictionary(uniqueKeysWithValues: CaseTab.allCases.map { tab in
            (tab, tab.families.reduce(0) { $0 + (sections[$1.id]?.occurrences ?? 0) + (sections[$1.id]?.skips.count ?? 0) })
        })
        let tab = CaseTab(rawValue: storedTab) ?? CaseTab.allCases.max { (counts[$0] ?? 0) < (counts[$1] ?? 0) } ?? .f2l
        let tabSections = tab.families.compactMap { sections[$0.id] }
        let selected = tabSections.flatMap(\.rows).first { $0.id == selectedID }

        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Picker("Case set", selection: Binding(get: { tab }, set: { storedTab = $0.rawValue; selectedID = nil })) {
                    ForEach(CaseTab.allCases) { item in
                        Text(counts[item, default: 0] > 0 ? "\(item.rawValue)  \(counts[item, default: 0])" : item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                .help("Each case set is ranked on its own scale. Numbers count tagged phases.")
                Spacer()
                if view == "Ranked" {
                    Picker("Sort", selection: $sort) { ForEach(Self.sorts, id: \.self) { Text($0).tag($0) } }
                        .labelsHidden().fixedSize()
                        .help("Time lost = how many seconds a case costs in total above the set's median")
                }
                Picker("View", selection: $view) {
                    Label("Ranked", systemImage: "chart.bar.xaxis").tag("Ranked")
                    Label("Board", systemImage: "square.grid.3x3").tag("Board")
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                .help("Ranked: the cases you met, slowest first. Board: every case in the set, including ones you have not met.")
            }
            .controlSize(.small)
            .padding(.horizontal, 12).padding(.vertical, 8)
            Divider()
            HStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        let isEmpty = tabSections.allSatisfy { $0.occurrences == 0 && $0.skips.isEmpty }
                        if isEmpty { emptyState(tab, counts: counts) }
                        // An empty set still shows its board, as a reference of the cases to learn.
                        if !isEmpty || view == "Board" {
                            ForEach(tabSections) { section in
                                sectionView(section, tab: tab)
                            }
                        }
                    }
                    .frame(maxWidth: 1100, alignment: .leading)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let selected {
                    Divider()
                    CaseInspector(playback: playback, row: selected, color: tab.color,
                                  median: tabSections.first { $0.rows.contains { $0.id == selected.id } }?.median) {
                        selectedID = nil
                    }
                    .frame(width: 330)
                }
            }
        }
    }

    @ViewBuilder private func emptyState(_ tab: CaseTab, counts: [CaseTab: Int]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if !query.isEmpty {
                Text("No \(tab.rawValue) cases match “\(query)”.")
            } else if let other = tab.counterpart, counts[other, default: 0] > 0 {
                Text("No \(tab.rawValue) cases tagged. Your solves use \(other.rawValue) (\(counts[other, default: 0])).")
                Button("Show \(other.rawValue)") { storedTab = other.rawValue }
            } else {
                Text("No \(tab.rawValue) cases tagged yet. Select a phase in a solve and press C, or reconstruct the solve.")
            }
        }
        .foregroundStyle(.secondary)
    }

    @ViewBuilder private func sectionView(_ section: CaseSection, tab: CaseTab) -> some View {
        let catalogSize = (CaseCatalog.byFamily[section.id] ?? []).filter { $0.group != "Skip" }.count
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(section.title).font(.headline)
                Text(summary(section, catalogSize: catalogSize)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                Spacer()
                if view == "Ranked", section.rows.contains(where: { $0.recognitionShare != nil }) {
                    legend(tab.color)
                }
            }
            if view == "Board" {
                CaseBoard(section: section, color: tab.color, selectedID: $selectedID, open: openSlowest)
            } else if section.rows.isEmpty {
                Text(section.skips.isEmpty ? "No cases tagged in this step." : "Only skips so far.")
                    .font(.callout).foregroundStyle(.tertiary)
            } else {
                rankedChart(section, color: tab.color)
            }
        }
    }

    private func summary(_ section: CaseSection, catalogSize: Int) -> String {
        var parts = ["\(section.rows.count) of \(catalogSize) cases seen"]
        if section.occurrences > 0 { parts.append("\(section.occurrences) tagged") }
        if let median = section.median { parts.append("median \(seconds(median)) s") }
        let total = section.occurrences + section.skips.count
        if !section.skips.isEmpty { parts.append("skips \(section.skips.count) (\(Int((Double(section.skips.count) / Double(total) * 100).rounded()))%)") }
        return parts.joined(separator: " · ")
    }

    private func legend(_ color: Color) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 4) { RoundedRectangle(cornerRadius: 2).fill(color.opacity(0.35)).frame(width: 12, height: 8); Text("Recognition") }
            HStack(spacing: 4) { RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 12, height: 8); Text("Execution") }
            HStack(spacing: 4) { Rectangle().fill(.secondary).frame(width: 12, height: 1); Text("Best–worst") }
        }
        .font(.caption2).foregroundStyle(.secondary)
    }

    private func sorted(_ rows: [CaseRow], median: Double?) -> [CaseRow] {
        switch sort {
        case "Time lost":
            let m = median ?? 0
            return rows.sorted { Double($0.count) * ($0.mean - m) > Double($1.count) * ($1.mean - m) }
        case "Most seen": return rows.sorted { ($0.count, $0.mean) > ($1.count, $1.mean) }
        case "Least consistent": return rows.sorted { $0.worst - $0.best > $1.worst - $1.best }
        case "Most paused": return rows.sorted { $0.paused > $1.paused }
        case "Catalog": return rows
        default: return rows.sorted { $0.mean > $1.mean }
        }
    }

    private func rankedChart(_ section: CaseSection, color: Color) -> some View {
        let rows = sorted(section.rows, median: section.median)
        let scale = max(0.5, rows.map(\.worst).max() ?? 1) * 1.04
        return VStack(spacing: 2) {
            ForEach(rows) { row in
                CaseBarRow(row: row, scale: scale, median: section.median, color: color, isSelected: row.id == selectedID)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { openSlowest(row) }
                    .onTapGesture { selectedID = selectedID == row.id ? nil : row.id }
            }
            HStack(spacing: 0) {
                Color.clear.frame(width: 202)  // padding + thumbnail + name column, as in CaseBarRow
                GeometryReader { geometry in
                    ForEach(ticks(scale), id: \.self) { tick in
                        Text(tick == 0 ? "0" : String(format: "%g s", tick)).font(.caption2).foregroundStyle(.tertiary).monospacedDigit()
                            .fixedSize().position(x: geometry.size.width * tick / scale, y: 6)
                    }
                }
                .frame(height: 12)
                Color.clear.frame(width: 152)  // mean + pause columns, as in CaseBarRow
            }
        }
        .help("Click a case for details; double-click to open its slowest solve")
    }

    private func ticks(_ scale: Double) -> [Double] {
        let step = [0.5, 1, 2, 5, 10].first { scale / $0 <= 6 } ?? 10
        return stride(from: 0, through: scale, by: step).map { $0 }
    }

    private func openSlowest(_ row: CaseRow) {
        guard let slowest = row.occurrences.max(by: { $0.duration < $1.duration }) else { return }
        playback.openSolve(slowest.solve, focusing: slowest.segment.id)
    }
}

/// One case as a horizontal bar: recognition then execution, with the best–worst range and set median.
private struct CaseBarRow: View {
    let row: CaseRow
    let scale: Double
    let median: Double?
    let color: Color
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 10) {
            CaseThumbnail(cubeCase: row.cubeCase, slot: row.slot).frame(width: 36, height: 36)
            VStack(alignment: .leading, spacing: 1) {
                Text(row.cubeCase.name).lineLimit(1)
                Text(row.count == 1 ? "1 time" : "\(row.count) times").font(.caption).foregroundStyle(.secondary)
            }
            .frame(width: 140, alignment: .leading)
            GeometryReader { geometry in
                let width = geometry.size.width
                let x = { (value: Double) in CGFloat(value / scale) * width }
                let barWidth = x(row.mean)
                let recognition = row.recognitionShare.map { barWidth * CGFloat($0) }
                ZStack(alignment: .leading) {
                    if let median {
                        Path { path in path.move(to: CGPoint(x: x(median), y: 0)); path.addLine(to: CGPoint(x: x(median), y: geometry.size.height)) }
                            .stroke(.secondary.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    }
                    HStack(spacing: 0) {
                        if let recognition {
                            Rectangle().fill(color.opacity(0.35)).frame(width: recognition)
                            Rectangle().fill(color).frame(width: max(0, barWidth - recognition))
                        } else {
                            Rectangle().fill(color.opacity(0.8)).frame(width: barWidth)
                        }
                    }
                    .frame(height: 14)
                    .clipShape(RoundedRectangle(cornerRadius: 3))
                    if row.count > 1 {
                        Rectangle().fill(Color.primary.opacity(0.55)).frame(width: max(1, x(row.worst) - x(row.best)), height: 1.5)
                            .offset(x: x(row.best))
                        ForEach([row.best, row.worst], id: \.self) { value in
                            Rectangle().fill(Color.primary.opacity(0.55)).frame(width: 1.5, height: 9).offset(x: x(value) - 0.75)
                        }
                    }
                }
                .frame(maxHeight: .infinity)
            }
            Text(seconds(row.mean)).font(.body.monospacedDigit().weight(.medium)).frame(width: 46, alignment: .trailing)
            Group {
                if row.paused >= 0.01 {
                    Text("\(seconds(row.paused)) s paused").foregroundStyle(.orange)
                        .help("On average \(seconds(row.paused)) s of this case is spent in a pause (\(row.pauseCount) pauses in \(row.count) times)")
                } else {
                    Text(" ")
                }
            }
            .font(.caption).frame(width: 80, alignment: .leading)
        }
        .frame(height: 44)
        .padding(.horizontal, 6)
        .background(isSelected ? Color.accentColor.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 6))
        .help("\(row.cubeCase.name): mean \(seconds(row.mean)) s, best \(seconds(row.best)), worst \(seconds(row.worst))"
              + (row.recognitionShare.map { ", \(Int(($0 * 100).rounded()))% before the first turn" } ?? ""))
    }
}

/// Every case in a set as a grid of diagrams, tinted by speed against the set median; unseen cases dimmed.
private struct CaseBoard: View {
    let section: CaseSection
    let color: Color
    @Binding var selectedID: String?
    let open: (CaseRow) -> Void

    var body: some View {
        let rows = Dictionary(uniqueKeysWithValues: section.rows.map { ($0.id, $0) })
        let cases = (CaseCatalog.byFamily[section.id] ?? []).filter { $0.group != "Skip" }
        let groups = cases.reduce(into: [String]()) { if !$0.contains($1.group) { $0.append($1.group) } }
        VStack(alignment: .leading, spacing: 12) {
            ForEach(groups, id: \.self) { group in
                VStack(alignment: .leading, spacing: 6) {
                    if groups.count > 1 { Text(group).font(.caption).foregroundStyle(.secondary) }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 92, maximum: 110), spacing: 8)], alignment: .leading, spacing: 8) {
                        ForEach(cases.filter { $0.group == group }) { item in
                            tile(item, row: rows[item.id])
                        }
                    }
                }
            }
        }
    }

    private func tint(_ row: CaseRow) -> Color {
        guard let median = section.median, median > 0 else { return .clear }
        let ratio = row.mean / median
        return ratio < 0.9 ? .green : ratio > 1.25 ? .red : ratio > 1.1 ? .orange : .clear
    }

    private func tile(_ item: CubeCase, row: CaseRow?) -> some View {
        let isSelected = row != nil && row?.id == selectedID
        let tint: Color = row.map(tint) ?? .clear
        let border: Color = isSelected ? .accentColor : row == nil ? Color.secondary.opacity(0.15) : tint.opacity(0.5)
        let help: String = row.map { "\(item.name): mean \(seconds($0.mean)) s over \($0.count)" } ?? "\(item.name): not tagged yet"
        return VStack(spacing: 3) {
            CaseThumbnail(cubeCase: item, slot: row?.slot ?? .frontRight).frame(width: 56, height: 56)
            Text(item.shortName).font(.caption).lineLimit(1)
            Text(row.map { "\(seconds($0.mean)) · ×\($0.count)" } ?? "—")
                .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
        }
        .padding(6)
        .frame(maxWidth: .infinity)
        .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(border, lineWidth: isSelected ? 2 : 1))
        .opacity(row == nil ? 0.35 : 1)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { if let row { open(row) } }
        .onTapGesture { select(row) }
        .help(help)
    }

    private func select(_ row: CaseRow?) {
        guard let row else { return }
        selectedID = selectedID == row.id ? nil : row.id
    }
}

/// Detail for one case: diagram, numbers, progress over time, and every occurrence to open.
private struct CaseInspector: View {
    @ObservedObject var playback: PlaybackModel
    let row: CaseRow
    let color: Color
    let median: Double?
    let close: () -> Void
    @State private var slowestFirst = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 12) {
                    CaseDiagram(cubeCase: row.cubeCase, turns: row.cubeCase.referenceTurns, slot: row.slot, interactive: true)
                        .frame(width: 100, height: 100)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(row.cubeCase.name).font(.headline)
                        Text(row.cubeCase.group).font(.caption).foregroundStyle(.secondary)
                        Text(seconds(row.mean)).font(.system(size: 22, weight: .semibold, design: .rounded)).monospacedDigit()
                        Text("mean of \(row.count)").font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Button(action: close) { Image(systemName: "xmark") }.buttonStyle(.borderless).help("Close")
                }
                numbers
                if row.count >= 2 { trend }
                if row.cubeCase.family == "f2l" { slots }
                HStack {
                    Button("Open Fastest") { open(row.occurrences.min { $0.duration < $1.duration }) }
                    Button("Open Slowest") { open(row.occurrences.max { $0.duration < $1.duration }) }
                }
                .controlSize(.small)
                occurrences
            }
            .padding(14)
        }
    }

    private var numbers: some View {
        let recognition = row.recognitionShare.map { row.mean * $0 }
        let items: [(String, String)] = [
            ("Best", seconds(row.best)), ("Worst", seconds(row.worst)),
            ("Recognition", recognition.map { seconds($0) } ?? "—"),
            ("Turns", row.meanTurns.map { String(format: "%.1f", $0) } ?? "—"),
            ("Paused", seconds(row.paused) + " s"),
        ]
        return HStack(spacing: 12) {
            ForEach(items, id: \.0) { title, value in
                VStack(alignment: .leading, spacing: 1) {
                    Text(value).monospacedDigit()
                    Text(title).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .help("Recognition is the time before the first turn, from reconstructed moves. Paused is the mean time spent in marked pauses each time.")
    }

    private var trend: some View {
        let points = Array(row.occurrences.enumerated())
        let values = row.occurrences.map(\.duration)
        let low = values.min() ?? 0, high = values.max() ?? 1
        let pad = max(0.2, (high - low) * 0.15)
        return VStack(alignment: .leading, spacing: 4) {
            Text("Over time").font(.caption).foregroundStyle(.secondary)
            Chart {
                ForEach(points, id: \.element.id) { index, item in
                    LineMark(x: .value("Occurrence", index + 1), y: .value("Seconds", item.duration))
                        .foregroundStyle(color.opacity(0.5))
                    PointMark(x: .value("Occurrence", index + 1), y: .value("Seconds", item.duration))
                        .foregroundStyle(color).symbolSize(30)
                }
                if let median {
                    RuleMark(y: .value("Set median", median))
                        .foregroundStyle(.secondary).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
            }
            .chartXScale(domain: 1...max(2, points.count))
            .chartYScale(domain: max(0, min(low, median ?? low) - pad)...(max(high, median ?? high) + pad))
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: min(points.count, 6))) { AxisValueLabel() } }
            .frame(height: 110)
        }
        .help("Each dot is one time you met this case, oldest on the left. The dashed line is the set median.")
    }

    @ViewBuilder private var slots: some View {
        let grouped = Dictionary(grouping: row.occurrences.filter { $0.slot != nil }, by: { $0.slot! })
        if grouped.count > 1 {
            VStack(alignment: .leading, spacing: 4) {
                Text("By slot").font(.caption).foregroundStyle(.secondary)
                let scale = grouped.values.map { $0.reduce(0) { $0 + $1.duration } / Double($0.count) }.max() ?? 1
                ForEach(F2LSlot.allCases.filter { grouped[$0] != nil }, id: \.self) { slot in
                    let items = grouped[slot]!
                    let mean = items.reduce(0) { $0 + $1.duration } / Double(items.count)
                    HStack(spacing: 6) {
                        Text(slot.rawValue).font(.caption.monospaced()).frame(width: 22, alignment: .leading)
                        GeometryReader { geometry in
                            RoundedRectangle(cornerRadius: 2).fill(color.opacity(0.8))
                                .frame(width: geometry.size.width * CGFloat(mean / scale), height: 10)
                                .frame(maxHeight: .infinity)
                        }
                        Text("\(seconds(mean)) ×\(items.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            .frame(width: 70, alignment: .trailing)
                    }
                    .frame(height: 16)
                }
            }
        }
    }

    private var occurrences: some View {
        let items = slowestFirst ? row.occurrences.sorted { $0.duration > $1.duration } : row.occurrences.reversed()
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Every time").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Picker("Order", selection: $slowestFirst) {
                    Text("Slowest").tag(true); Text("Newest").tag(false)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize().controlSize(.mini)
            }
            ForEach(items) { item in
                Button { open(item) } label: {
                    HStack(spacing: 6) {
                        Text(item.solve.recordedAt.formatted(.dateTime.month(.abbreviated).day().hour().minute()))
                            .foregroundStyle(.secondary).lineLimit(1)
                        if let slot = item.slot, row.cubeCase.family == "f2l" {
                            Text(slot.rawValue).font(.caption2.monospaced()).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if item.paused >= 0.01 {
                            Text("\(seconds(item.paused)) s paused").font(.caption).foregroundStyle(.orange)
                        }
                        Text(seconds(item.duration)).monospacedDigit()
                    }
                    .font(.callout)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Open this solve at this phase")
            }
        }
    }

    private func open(_ occurrence: CaseOccurrence?) {
        guard let occurrence else { return }
        playback.openSolve(occurrence.solve, focusing: occurrence.segment.id)
    }
}
