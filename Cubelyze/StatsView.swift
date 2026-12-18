import Charts
import SwiftUI

/// Library-wide statistics: progress over time, and where the time goes per phase.
struct StatsView: View {
    @ObservedObject var playback: PlaybackModel
    @AppStorage("LibraryMode") private var libraryMode = "Solves"
    @AppStorage("CaseTab") private var caseTab = ""
    @AppStorage("StatsTrendMode") private var trendMode = "Times"
    @State private var hovered: Int?

    struct Entry: Identifiable {
        let id: UUID
        let index: Int
        let solve: Solve
        let time: Double
        let replay: ReplayTimeline?
    }

    struct PhaseRow: Identifiable {
        let id: String
        let title: String
        let color: Color
        var isSubStep = false
        /// Non-skipped durations only: a skip is not a fast phase.
        var durations: [Double] = []
        var recognized: [(recognition: Double, duration: Double)] = []
        var turns: [Int] = []
        var tps: [Double] = []
        var skips = 0
        var mean: Double? { durations.isEmpty ? nil : durations.reduce(0, +) / Double(durations.count) }
        var best: Double? { durations.min() }
        var recognitionShare: Double? {
            let total = recognized.reduce(0) { $0 + $1.duration }
            return total > 0 ? recognized.reduce(0) { $0 + $1.recognition } / total : nil
        }
        var caseTab: CaseTab? {
            switch id {
            case "f2l.1", "f2l.2", "f2l.3", "f2l.4": return .f2l
            case "oll": return .oll
            case "oll.1", "oll.2": return .twoLookOLL
            case "pll": return .pll
            case "pll.1", "pll.2": return .twoLookPLL
            default: return nil
            }
        }
    }

    private var entries: [Entry] {
        playback.librarySolves.filter { $0.completedDuration != nil }
            .sorted { $0.recordedAt < $1.recordedAt }
            .enumerated().map { index, solve in
                Entry(id: solve.id, index: index + 1, solve: solve, time: solve.completedDuration!,
                      replay: solve.reconstruction.map(ReplayTimeline.init))
            }
    }

    /// WCA-style average: drop the best and worst of the last n, mean the rest.
    static func average(_ times: [Double], of n: Int) -> Double? {
        guard times.count >= n else { return nil }
        let window = times.suffix(n).sorted()
        let trimmed = window.dropFirst().dropLast()
        return trimmed.reduce(0, +) / Double(trimmed.count)
    }

    private func phaseRows(_ entries: [Entry]) -> [PhaseRow] {
        let f2l = SolveSegmentType.f2l1.color, oll = SolveSegmentType.oll.color, pll = SolveSegmentType.pll.color
        let order: [PhaseRow] = [
            PhaseRow(id: "cross", title: "Cross", color: SolveSegmentType.cross.color),
            PhaseRow(id: "f2l.1", title: "F2L #1", color: f2l), PhaseRow(id: "f2l.2", title: "F2L #2", color: f2l),
            PhaseRow(id: "f2l.3", title: "F2L #3", color: f2l), PhaseRow(id: "f2l.4", title: "F2L #4", color: f2l),
            PhaseRow(id: "oll", title: "OLL", color: oll),
            PhaseRow(id: "oll.1", title: "EO", color: oll, isSubStep: true), PhaseRow(id: "oll.2", title: "CO", color: oll, isSubStep: true),
            PhaseRow(id: "pll", title: "PLL", color: pll),
            PhaseRow(id: "pll.1", title: "CP", color: pll, isSubStep: true), PhaseRow(id: "pll.2", title: "EP", color: pll, isSubStep: true),
        ]
        var rows = Dictionary(uniqueKeysWithValues: order.map { ($0.id, $0) })
        func keys(_ id: String) -> [String] {
            switch id {
            case "cross", "xcross": return ["cross"]
            case "f2l.1", "f2l.2", "f2l.3", "f2l.4", "oll", "pll": return [id]
            case "oll.1", "oll.2": return ["oll", id]
            case "pll.1", "pll.2": return ["pll", id]
            default: return []
            }
        }
        for entry in entries {
            // Two-look steps also add up into one OLL or PLL span per solve.
            var spans: [String: (start: Double, end: Double, skipped: Bool)] = [:]
            for segment in entry.solve.segments {
                for key in keys(segment.type.id) {
                    let current = spans[key]
                    spans[key] = (min(current?.start ?? segment.start, segment.start), max(current?.end ?? segment.end, segment.end),
                                  (current?.skipped ?? true) && segment.isSkipped)
                }
            }
            for (key, span) in spans {
                if span.skipped { rows[key]?.skips += 1; continue }
                rows[key]?.durations.append(span.end - span.start)
                guard let replay = entry.replay, replay.covers(span.start) else { continue }
                let stats = MoveStats(timeline: replay, start: span.start, end: span.end)
                rows[key]?.turns.append(stats.turns)
                if stats.duration > 0 { rows[key]?.tps.append(stats.tps) }
                if let recognition = replay.recognition(start: span.start, end: span.end) {
                    rows[key]?.recognized.append((recognition, span.end - span.start))
                }
            }
        }
        return order.compactMap { rows[$0.id] }.filter { !$0.durations.isEmpty || $0.skips > 0 }
    }

    var body: some View {
        let entries = entries
        if entries.isEmpty {
            Text("Complete the phases of a solve (by hand or with a reconstruction) to see statistics.")
                .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    tiles(entries)
                    trend(entries)
                    breakdown(phaseRows(entries))
                }
                .frame(maxWidth: 1200, alignment: .leading)
                .padding(16)
                .frame(maxWidth: .infinity)
            }
        }
    }

    // MARK: Headline numbers

    private func tiles(_ entries: [Entry]) -> some View {
        let times = entries.map(\.time)
        let reconstructed = entries.compactMap { entry -> MoveStats? in
            guard let replay = entry.replay, replay.status == .verified || replay.status == .derived,
                  let first = entry.solve.segments.first, let last = entry.solve.segments.last else { return nil }
            return MoveStats(timeline: replay, start: first.start, end: last.end)
        }
        let pauses = entries.map { $0.solve.annotations.filter { $0.category == .pause } }
        let ao5 = Self.average(times, of: 5)
        let previousAo5 = times.count > 5 ? Self.average(Array(times.dropLast()), of: 5) : nil
        let best = entries.min { $0.time < $1.time }
        return HStack(alignment: .top, spacing: 8) {
            tile("Ao5", ao5.map(seconds) ?? "—",
                 detail: ao5 == nil ? "\(5 - times.count) more solves" : previousAo5.map { delta(ao5! - $0) } ?? "\(times.count) solves")
            tile("Ao12", Self.average(times, of: 12).map(seconds) ?? "—",
                 detail: times.count < 12 ? "\(12 - times.count) more solves" : nil)
            tile("Best", best.map { seconds($0.time) } ?? "—",
                 detail: best?.solve.recordedAt.formatted(.dateTime.month(.abbreviated).day()))
                .onTapGesture { if let best { playback.openSolve(best.solve) } }
                .help("Click to open your best solve")
            tile("Mean", seconds(times.reduce(0, +) / Double(times.count)), detail: "\(times.count) solves")
            Divider().frame(height: 44).padding(.horizontal, 6)
            tile("Turns / solve", reconstructed.isEmpty ? "—" : String(format: "%.0f", Double(reconstructed.map(\.turns).reduce(0, +)) / Double(reconstructed.count)),
                 detail: "\(reconstructed.count) reconstructed", small: true)
            tile("TPS", reconstructed.isEmpty ? "—" : String(format: "%.2f", reconstructed.map(\.tps).reduce(0, +) / Double(reconstructed.count)),
                 detail: nil, small: true)
            tile("Paused / solve", seconds(pauses.flatMap { $0 }.compactMap(\.timing.duration).reduce(0, +) / Double(entries.count)) + " s",
                 detail: String(format: "%.1f pauses", Double(pauses.map(\.count).reduce(0, +)) / Double(entries.count)), small: true)
        }
    }

    private func delta(_ value: Double) -> String {
        value < 0 ? "▼ \(seconds(-value)) vs last" : value > 0 ? "▲ \(seconds(value)) vs last" : "same as last"
    }

    private func tile(_ title: String, _ value: String, detail: String?, small: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.system(size: small ? 17 : 22, weight: .semibold, design: .rounded)).monospacedDigit()
            Text(detail ?? " ").font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
        }
        .frame(minWidth: small ? 92 : 110, alignment: .leading)
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
    }

    // MARK: Progress over time

    private static let phaseGroups = ["Cross", "F2L", "OLL", "PLL"]

    private func trend(_ entries: [Entry]) -> some View {
        let times = entries.map(\.time)
        let ao5 = entries.indices.compactMap { index -> (Int, Double)? in
            Self.average(Array(times[...index]), of: 5).map { (entries[index].index, $0) }
        }
        let ao12 = entries.indices.compactMap { index -> (Int, Double)? in
            Self.average(Array(times[...index]), of: 12).map { (entries[index].index, $0) }
        }
        let best = entries.min { $0.time < $1.time }
        let low = times.min() ?? 0, high = times.max() ?? 1
        let pad = max(0.5, (high - low) * 0.12)
        let hoveredEntry = hovered.flatMap { index in entries.first { $0.index == index } }

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("Solves over time").font(.headline)
                if let entry = hoveredEntry {
                    Text("#\(entry.index) · \(seconds(entry.time)) s · \(entry.solve.recordedAt.formatted(.dateTime.month(.abbreviated).day().hour().minute()))")
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
                Spacer()
                Picker("Show", selection: $trendMode) {
                    Text("Times").tag("Times")
                    Text("By phase").tag("Phases")
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize().controlSize(.small)
            }
            Group {
                if trendMode == "Phases" {
                    phaseChart(entries)
                } else {
                    Chart {
                        ForEach(entries) { entry in
                            LineMark(x: .value("Solve", entry.index), y: .value("Seconds", entry.time), series: .value("Series", "Single"))
                                .foregroundStyle(Color.secondary.opacity(0.35)).lineStyle(StrokeStyle(lineWidth: 1))
                            PointMark(x: .value("Solve", entry.index), y: .value("Seconds", entry.time))
                                .foregroundStyle(entry.id == best?.id ? Color.yellow : entry.index == hovered ? Color.primary : Color.secondary)
                                .symbolSize(entry.id == best?.id ? 70 : 34)
                                .annotation(position: .top, spacing: 2) {
                                    if entry.id == best?.id { Text("PB").font(.caption2.bold()).foregroundStyle(.yellow) }
                                }
                        }
                        ForEach(ao5, id: \.0) { index, value in
                            LineMark(x: .value("Solve", index), y: .value("Seconds", value), series: .value("Series", "Ao5"))
                                .foregroundStyle(Color.accentColor).lineStyle(StrokeStyle(lineWidth: 2.5)).interpolationMethod(.monotone)
                        }
                        ForEach(ao12, id: \.0) { index, value in
                            LineMark(x: .value("Solve", index), y: .value("Seconds", value), series: .value("Series", "Ao12"))
                                .foregroundStyle(Color.accentColor.opacity(0.6))
                                .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3])).interpolationMethod(.monotone)
                        }
                    }
                    .chartYScale(domain: max(0, low - pad)...(high + pad))
                }
            }
            .chartXScale(domain: 0.5...(Double(entries.count) + 0.5))
            .chartXAxis {
                AxisMarks(values: .stride(by: Double(max(1, entries.count / 12)))) { value in
                    if let index = value.as(Double.self), index >= 1, index <= Double(entries.count) {
                        AxisGridLine(); AxisValueLabel("\(Int(index))")
                    }
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let location): hovered = index(at: location, proxy: proxy, geometry: geometry, count: entries.count)
                            case .ended: hovered = nil
                            }
                        }
                        .onTapGesture { location in
                            if let index = index(at: location, proxy: proxy, geometry: geometry, count: entries.count),
                               let entry = entries.first(where: { $0.index == index }) {
                                playback.openSolve(entry.solve)
                            }
                        }
                }
            }
            .frame(height: 220)
            HStack(spacing: 12) {
                if trendMode == "Phases" {
                    ForEach(Self.phaseGroups, id: \.self) { group in
                        HStack(spacing: 4) { RoundedRectangle(cornerRadius: 2).fill(color(group)).frame(width: 10, height: 8); Text(group) }
                    }
                } else {
                    HStack(spacing: 4) { Circle().fill(.secondary).frame(width: 6, height: 6); Text("Solve") }
                    HStack(spacing: 4) { Rectangle().fill(Color.accentColor).frame(width: 14, height: 2.5); Text("Ao5") }
                    if !ao12.isEmpty { HStack(spacing: 4) { Rectangle().fill(Color.accentColor.opacity(0.6)).frame(width: 14, height: 1.5); Text("Ao12") } }
                }
                Spacer()
                Text("Click a solve to open it").foregroundStyle(.tertiary)
            }
            .font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func index(at location: CGPoint, proxy: ChartProxy, geometry: GeometryProxy, count: Int) -> Int? {
        guard let frame = proxy.plotFrame.map({ geometry[$0] }),
              let value: Double = proxy.value(atX: location.x - frame.origin.x) else { return nil }
        let index = Int(value.rounded())
        return (1...count).contains(index) ? index : nil
    }

    private func color(_ group: String) -> Color {
        switch group {
        case "Cross": return SolveSegmentType.cross.color
        case "F2L": return SolveSegmentType.f2l1.color
        case "OLL": return SolveSegmentType.oll.color
        default: return SolveSegmentType.pll.color
        }
    }

    private struct PhasePart: Identifiable {
        let index: Int
        let group: String
        let start: Double
        let end: Double
        var id: String { "\(index)/\(group)" }
    }

    private func phaseBar(_ part: PhasePart) -> some ChartContent {
        let left: Double = Double(part.index) - 0.35
        let right: Double = Double(part.index) + 0.35
        let faded: Bool = hovered != nil && hovered != part.index
        return RectangleMark(xStart: .value("Solve", left), xEnd: .value("Solve", right),
                       yStart: .value("Seconds", part.start), yEnd: .value("Seconds", part.end))
            .foregroundStyle(by: .value("Phase", part.group))
            .opacity(faded ? 0.55 : 1)
    }

    /// One stacked bar per solve, stacked by hand so bars keep a width on a numeric axis.
    private func phaseChart(_ entries: [Entry]) -> some View {
        var parts: [PhasePart] = []
        for entry in entries {
            var bottom = 0.0
            for group in Self.phaseGroups {
                let total = entry.solve.segments.filter { $0.type.groupTitle == group }.reduce(0) { $0 + max(0, $1.duration) }
                parts.append(PhasePart(index: entry.index, group: group, start: bottom, end: bottom + total))
                bottom += total
            }
        }
        let colors = Self.phaseGroups.map(color)
        return Chart(parts) { part in phaseBar(part) }
        .chartForegroundStyleScale(domain: Self.phaseGroups, range: colors)
        .chartLegend(.hidden)
    }

    // MARK: Where the time goes

    private func breakdown(_ rows: [PhaseRow]) -> some View {
        let main = rows.filter { !$0.isSubStep }
        let total = main.compactMap(\.mean).reduce(0, +)
        let scale = max(0.5, rows.compactMap(\.mean).max() ?? 1) * 1.05
        let hasRecognition = rows.contains { $0.recognitionShare != nil }
        let hasSkips = rows.contains { $0.skips > 0 }
        let shares: [(String, Double)] = Self.phaseGroups.map { group in
            (group, main.filter { row in
                group == "Cross" ? row.id == "cross" : row.id.hasPrefix(group.lowercased())
            }.compactMap(\.mean).reduce(0, +))
        }.filter { $0.1 > 0 }

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Where the time goes").font(.headline)
                Spacer()
                if hasRecognition {
                    HStack(spacing: 10) {
                        HStack(spacing: 4) { RoundedRectangle(cornerRadius: 2).fill(Color.secondary.opacity(0.35)).frame(width: 12, height: 8); Text("Recognition") }
                        HStack(spacing: 4) { RoundedRectangle(cornerRadius: 2).fill(Color.secondary).frame(width: 12, height: 8); Text("Execution") }
                        HStack(spacing: 4) { Rectangle().fill(Color.primary).frame(width: 2, height: 10); Text("Best") }
                    }
                    .font(.caption2).foregroundStyle(.secondary)
                }
            }
            // Mean solve, split by phase.
            GeometryReader { geometry in
                HStack(spacing: 2) {
                    ForEach(shares, id: \.0) { group, value in
                        let fraction = total > 0 ? value / total : 0
                        ZStack {
                            Rectangle().fill(color(group))
                            Text("\(group) \(Int((fraction * 100).rounded()))%").font(.caption.weight(.semibold)).foregroundStyle(.white)
                                .lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, 3)
                        }
                        .frame(width: max(0, (geometry.size.width - CGFloat(shares.count - 1) * 2) * CGFloat(fraction)))
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 5))
            }
            .frame(height: 24)

            VStack(spacing: 2) {
                HStack(spacing: 10) {
                    Text("").frame(width: 84)
                    Spacer()
                    header("Mean"); header("Best"); header("Turns"); header("TPS")
                    if hasSkips { header("Skips") }
                }
                .font(.caption2).foregroundStyle(.secondary)
                ForEach(rows) { row in
                    phaseBar(row, scale: scale, hasSkips: hasSkips)
                }
            }
            Text("Click a phase with cases to see them. Recognition is the time before the first turn, from reconstructed moves; skips are left out of mean and best.")
                .font(.caption2).foregroundStyle(.tertiary)
        }
    }

    private func header(_ text: String) -> some View { Text(text).frame(width: 50, alignment: .trailing) }

    private func phaseBar(_ row: PhaseRow, scale: Double, hasSkips: Bool) -> some View {
        func mean<T: BinaryFloatingPoint>(_ values: [T]) -> T? { values.isEmpty ? nil : values.reduce(0, +) / T(values.count) }
        return HStack(spacing: 10) {
            Text(row.title).font(row.isSubStep ? .callout : .callout.weight(.medium))
                .foregroundStyle(row.isSubStep ? .secondary : .primary)
                .padding(.leading, row.isSubStep ? 14 : 0)
                .frame(width: 84, alignment: .leading)
            GeometryReader { geometry in
                let width = geometry.size.width
                let barWidth = CGFloat((row.mean ?? 0) / scale) * width
                ZStack(alignment: .leading) {
                    HStack(spacing: 0) {
                        if let share = row.recognitionShare {
                            Rectangle().fill(row.color.opacity(0.35)).frame(width: barWidth * CGFloat(share))
                            Rectangle().fill(row.color).frame(width: barWidth * CGFloat(1 - share))
                        } else {
                            Rectangle().fill(row.color.opacity(0.8)).frame(width: barWidth)
                        }
                    }
                    .frame(height: row.isSubStep ? 9 : 14)
                    .clipShape(RoundedRectangle(cornerRadius: 3))
                    if let best = row.best {
                        Rectangle().fill(Color.primary).frame(width: 2, height: row.isSubStep ? 13 : 18)
                            .offset(x: CGFloat(best / scale) * width - 1)
                    }
                }
                .frame(maxHeight: .infinity)
            }
            cell(row.mean.map(seconds) ?? "—", primary: true)
            cell(row.best.map(seconds) ?? "—")
            cell(mean(row.turns.map(Double.init)).map { String(format: "%.1f", $0) } ?? "—")
            cell(mean(row.tps).map { String(format: "%.2f", $0) } ?? "—")
            if hasSkips { cell(row.skips > 0 ? "\(row.skips)" : "") }
        }
        .frame(height: row.isSubStep ? 22 : 28)
        .contentShape(Rectangle())
        .onTapGesture {
            guard let tab = row.caseTab else { return }
            caseTab = tab.rawValue
            libraryMode = "Cases"
        }
        .help(row.caseTab.map { "\(row.title): click to see its \($0.rawValue) cases" } ?? row.title)
    }

    private func cell(_ text: String, primary: Bool = false) -> some View {
        Text(text).font(.callout.monospacedDigit().weight(primary ? .medium : .regular))
            .foregroundStyle(primary ? .primary : .secondary)
            .frame(width: 50, alignment: .trailing)
    }
}
