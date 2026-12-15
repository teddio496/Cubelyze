import SwiftUI

/// Time ruler shared by the review and split timelines: nice tick steps; click or drag to scrub.
struct TimelineRuler: View {
    @ObservedObject var playback: PlaybackModel
    let width: CGFloat
    var height: CGFloat = 16

    private var displayedPosition: Double { playback.scrubPosition ?? playback.position }

    private func x(_ time: Double) -> CGFloat {
        guard playback.duration > 0 else { return 0 }
        return width * min(1, max(0, time / playback.duration))
    }

    private var step: Double {
        guard playback.duration > 0 else { return 1 }
        let perSecond = Double(width) / playback.duration
        return [0.1, 0.2, 0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300, 600, 900, 1800].first { $0 * perSecond >= 64 } ?? 3600
    }

    private func label(_ time: Double) -> String {
        if step >= 1 { return Solve.clock(time.rounded()) }
        let minutes = Int(time) / 60
        return String(format: "%d:%04.1f", minutes, time - Double(minutes * 60))
    }

    var body: some View {
        let count = playback.duration > 0 ? Int(playback.duration / step) : 0
        ZStack(alignment: .topLeading) {
            Rectangle().fill(Color.secondary.opacity(0.08))
            Rectangle().fill(Color.accentColor.opacity(0.25)).frame(width: x(displayedPosition))
            ForEach(0...max(0, count), id: \.self) { index in
                let time = Double(index) * step
                HStack(spacing: 2) {
                    Rectangle().fill(Color.secondary.opacity(0.5)).frame(width: 1, height: height)
                    Text(label(time)).font(.system(size: 9)).monospacedDigit().foregroundStyle(.secondary)
                }
                .offset(x: x(time))
            }
        }
        .frame(width: width, height: height, alignment: .leading)
        .clipped()
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { playback.scrub(to: min(1, max(0, $0.location.x / width)) * playback.duration) }
            .onEnded { playback.endScrubbing(at: min(1, max(0, $0.location.x / width)) * playback.duration) })
        .help("Click or drag to scrub")
    }
}

// MARK: - Split mode

/// Cuts one long practice recording into solves. Each solve stores only its range of the
/// recording; nothing is copied or re-encoded. Keyboard-first: I start, O end, P preview.
struct RecordingSplitView: View {
    @ObservedObject var playback: PlaybackModel
    @AppStorage("ShowsInspector") private var showsList = true
    @State private var zoom: CGFloat = 1
    @State private var focusPlayhead = false
    @State private var deleting: Solve?

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HSplitView {
                VStack(spacing: 0) {
                    AnalysisVideoView(playback: playback)
                        .frame(minHeight: 150, maxHeight: .infinity)
                        .overlay(alignment: .bottomLeading) {
                            StatusChip(message: playback.errorMessage ?? playback.extractionMessage ?? playback.saveMessage,
                                       isError: playback.errorMessage != nil)
                        }
                    SplitControlStrip(playback: playback, zoom: $zoom, focusPlayhead: $focusPlayhead)
                    SplitTimeline(playback: playback, zoom: $zoom, focusPlayhead: $focusPlayhead)
                }
                .frame(minWidth: 540)
                if showsList {
                    SplitList(playback: playback, deleting: $deleting)
                        .frame(minWidth: 240, idealWidth: 300, maxWidth: 420)
                }
            }
        }
        .onChange(of: playback.selectedSolveID) { _, _ in zoom = 1 }
        // Review offers up to 2×; fast speeds are for finding the next solve here.
        .onDisappear { if playback.speed > 2 { playback.setSpeed(1) } }
        .confirmationDialog("Delete \(deleting.map(\.displayName) ?? "this solve")?",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Delete Solve", role: .destructive) { if let deleting { playback.deleteExtraction(deleting) }; deleting = nil }
            Button("Cancel", role: .cancel) { deleting = nil }
        } message: {
            Text("Its range and any analysis are removed; ⌘Z brings them back while this recording is open. The recording is not changed.")
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Button { playback.showLibrary() } label: { Image(systemName: "chevron.left") }
                .keyboardShortcut("l", modifiers: .command).help("Library (⌘L)")
            Image(systemName: "scissors").foregroundStyle(.secondary).help("Splitting a recording into solves")
            Text(playback.selectedSolve?.displayName ?? playback.filename ?? "")
                .fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
            let solves = playback.extractedSolves
            Text(solves.isEmpty ? Solve.clock(playback.duration)
                 : "\(solves.count) solve\(solves.count == 1 ? "" : "s") · \(seconds(solves.reduce(0) { $0 + $1.sourceRange!.duration }))s of \(Solve.clock(playback.duration))")
                .font(.caption).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
            if let solve = playback.selectedSolve, !playback.videoExists(for: solve) {
                Button("Relink Video…") { playback.relinkVideo(for: solve) }.foregroundStyle(.red)
            }
            Spacer(minLength: 4)
            Toggle(isOn: $showsList) { Image(systemName: "sidebar.right") }
                .toggleStyle(.button).keyboardShortcut("i", modifiers: [.command, .option])
                .help("Solve list (⌥⌘I)")
            Menu {
                Button("Split Another Recording…", action: playback.chooseRecording)
                Button("Show Recording in Finder") {
                    if let solve = playback.selectedSolve {
                        NSWorkspace.shared.activateFileViewerSelecting([playback.thumbnailURL(for: solve)])
                    }
                }
            } label: { Image(systemName: "ellipsis.circle") }
            .menuIndicator(.hidden).fixedSize()
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
        .padding(.horizontal, 8).frame(height: 28)
    }
}

private struct SplitControlStrip: View {
    @ObservedObject var playback: PlaybackModel
    @Binding var zoom: CGFloat
    @Binding var focusPlayhead: Bool

    private var displayedPosition: Double { playback.scrubPosition ?? playback.position }

    var body: some View {
        HStack(spacing: 4) {
            Button(action: playback.togglePlayback) {
                Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill").frame(width: 14)
            }.help("Play / pause · Space")
            Button("−5s") { playback.seek(by: -5) }.help("Back five seconds · ⌥←")
            Button { playback.stepFrame(by: -1) } label: { Image(systemName: "backward.frame") }.help("Previous frame · ←")
            Button { playback.stepFrame(by: 1) } label: { Image(systemName: "forward.frame") }.help("Next frame · →")
            Button("+5s") { playback.seek(by: 5) }.help("Forward five seconds · ⌥→")
            Picker("Speed", selection: Binding(get: { playback.speed }, set: playback.setSpeed)) {
                ForEach([Float(0.5), 1, 2, 4, 8], id: \.self) { value in
                    Text(value < 1 ? "0.5×" : "\(Int(value))×").tag(value)
                }
            }.labelsHidden().fixedSize().help("Playback speed; 4× and 8× skip idle time")
            Text("\(PlaybackModel.timestamp(displayedPosition)) / \(PlaybackModel.timestamp(playback.duration))")
                .font(.caption).monospacedDigit().foregroundStyle(.secondary).fixedSize()
            Divider().frame(height: 16)
            if let start = playback.pendingExtractionStart {
                Button { playback.markExtractionEnd() } label: {
                    Text("End solve \(seconds(max(0, displayedPosition - start)))").monospacedDigit()
                }
                .buttonStyle(.borderedProminent).tint(.orange)
                .help("Close this solve at the playhead · O")
                Button { playback.cancelExtractionStart() } label: { Image(systemName: "xmark") }
                    .help("Cancel the open start · Esc")
            } else {
                Button("Start solve") { playback.markExtractionStart() }
                    .buttonStyle(.borderedProminent)
                    .help("Mark a solve start at the playhead · I")
            }
            Spacer(minLength: 0)
            Button { zoom = max(1, zoom / 2) } label: { Image(systemName: "minus.magnifyingglass") }.help("Zoom timeline out")
            Button { zoom = min(64, zoom * 2); focusPlayhead.toggle() } label: { Image(systemName: "plus.magnifyingglass") }
                .help("Zoom timeline in")
            Button("Fit") { zoom = 1 }.help("Show the whole recording")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .padding(.horizontal, 8).padding(.vertical, 4)
        .disabled(!playback.isReady)
    }
}

private struct SplitTimeline: View {
    @ObservedObject var playback: PlaybackModel
    @Binding var zoom: CGFloat
    @Binding var focusPlayhead: Bool

    private let rulerHeight: CGFloat = 16
    private let laneHeight: CGFloat = 40
    private var displayedPosition: Double { playback.scrubPosition ?? playback.position }

    private func x(_ time: Double, width: CGFloat) -> CGFloat {
        guard playback.duration > 0 else { return 0 }
        return width * min(1, max(0, time / playback.duration))
    }

    var body: some View {
        GeometryReader { geometry in
            let width = max(1, (geometry.size.width - 16) * zoom)
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: zoom > 1) {
                    VStack(alignment: .leading, spacing: 2) {
                        TimelineRuler(playback: playback, width: width, height: rulerHeight)
                        lane(width: width)
                    }
                    .overlay(alignment: .topLeading) {
                        Rectangle().fill(Color.primary)
                            .frame(width: 1.5, height: rulerHeight + laneHeight + 2)
                            .offset(x: min(width - 1.5, max(0, x(displayedPosition, width: width) - 0.75)))
                            .allowsHitTesting(false)
                    }
                    .overlay(alignment: .topLeading) {
                        Color.clear.frame(width: 1, height: 1).id("playhead")
                            .offset(x: x(displayedPosition, width: width))
                    }
                    .frame(width: width)
                    .padding(.horizontal, 8)
                }
                .onChange(of: focusPlayhead) { _, _ in proxy.scrollTo("playhead", anchor: .center) }
                .onChange(of: playback.selectedExtractionID) { _, _ in proxy.scrollTo("playhead", anchor: .center) }
                .onChange(of: Int(displayedPosition)) { _, _ in
                    if zoom > 1, playback.isPlaying { proxy.scrollTo("playhead", anchor: UnitPoint(x: 0.3, y: 0)) }
                }
            }
        }
        .frame(height: rulerHeight + laneHeight + 2 + 10)
        .padding(.bottom, 2)
        .disabled(!playback.isReady || playback.duration <= 0)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Recording timeline")
    }

    private func lane(width: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            // Empty lane works like the ruler: deselect and move the playhead there.
            RoundedRectangle(cornerRadius: 3).fill(.secondary.opacity(0.08))
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if playback.selectedExtractionID != nil { playback.selectExtraction(nil) }
                        playback.scrub(to: min(1, max(0, value.location.x / width)) * playback.duration)
                    }
                    .onEnded { playback.endScrubbing(at: min(1, max(0, $0.location.x / width)) * playback.duration) })
            ForEach(Array(playback.extractedSolves.enumerated()), id: \.element.id) { index, solve in
                SplitRangeBlock(playback: playback, solve: solve, number: index + 1,
                                timelineWidth: width, height: laneHeight)
            }
            if let start = playback.pendingExtractionStart {
                let end = max(start, displayedPosition)
                Rectangle().fill(Color.orange.opacity(0.25))
                    .frame(width: max(2, x(end, width: width) - x(start, width: width)), height: laneHeight)
                    .overlay(alignment: .leading) { Rectangle().fill(.orange).frame(width: 2) }
                    .offset(x: x(start, width: width))
                    .allowsHitTesting(false)
            }
        }
        .frame(width: width, height: laneHeight)
    }
}

/// A solve's range: click selects, double-click analyzes, edges drag to adjust.
private struct SplitRangeBlock: View {
    @ObservedObject var playback: PlaybackModel
    let solve: Solve
    let number: Int
    let timelineWidth: CGFloat
    let height: CGFloat
    @State private var draft: RecordingRange?

    private var range: RecordingRange { draft ?? solve.sourceRange ?? RecordingRange(start: 0, end: 0) }
    private var selected: Bool { playback.selectedExtractionID == solve.id }

    private func x(_ time: Double) -> CGFloat {
        guard playback.duration > 0 else { return 0 }
        return timelineWidth * CGFloat(min(1, max(0, time / playback.duration)))
    }

    var body: some View {
        let width = max(4, x(range.end) - x(range.start))
        let color = SplitList.statusColor(solve)
        HStack(spacing: 4) {
            if width >= 22 { Text("\(number)").fontWeight(.semibold) }
            if width >= 64 { Text(seconds(range.duration)).foregroundStyle(.secondary) }
        }
        .font(.caption2).monospacedDigit().lineLimit(1)
        .padding(.horizontal, 7)
        .frame(width: width, height: height, alignment: .leading)
        .background(color.opacity(selected ? 0.55 : 0.28))
        .overlay { if selected { RoundedRectangle(cornerRadius: 2).stroke(color, lineWidth: 1.5) } }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { playback.openSolve(solve) }
        .onTapGesture { playback.selectExtraction(solve) }
        .overlay(alignment: .leading) { edge(start: true) }
        .overlay(alignment: .trailing) { edge(start: false) }
        .offset(x: x(range.start))
        .help("Solve \(number): \(PlaybackModel.timestamp(range.start))–\(PlaybackModel.timestamp(range.end)). Double-click to analyze; drag an edge to adjust.")
        .accessibilityLabel("Solve \(number), \(seconds(range.duration)) seconds")
    }

    private func edge(start: Bool) -> some View {
        Rectangle().fill(Color.white.opacity(selected ? 0.7 : 0.001))
            .frame(width: 6, height: height)
            .onHover { inside in (inside ? NSCursor.resizeLeftRight : NSCursor.arrow).set() }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    guard let original = solve.sourceRange, playback.duration > 0 else { return }
                    if !selected { playback.selectExtraction(solve) }
                    let delta = Double(value.translation.width / timelineWidth) * playback.duration
                    var candidate = original
                    if start { candidate.start = min(original.end - 0.05, max(0, original.start + delta)) }
                    else { candidate.end = max(original.start + 0.05, min(playback.duration, original.end + delta)) }
                    guard playback.resizeExtraction(solve, start: candidate.start, end: candidate.end, commit: false) else { return }
                    draft = candidate
                    playback.seekForTimelineEdit(to: start ? candidate.start : candidate.end)
                }
                .onEnded { _ in
                    if let draft { playback.resizeExtraction(solve, start: draft.start, end: draft.end) }
                    draft = nil
                })
    }
}

/// Right-hand list of the recording's solves, in recording order.
private struct SplitList: View {
    @ObservedObject var playback: PlaybackModel
    @Binding var deleting: Solve?

    static func statusColor(_ solve: Solve) -> Color {
        if solve.completedDuration != nil { return .green }
        let untouched = solve.segments.isEmpty && solve.annotations.isEmpty && solve.pendingSegment == nil
        return untouched ? .teal : .orange
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            let solves = playback.extractedSolves
            if solves.isEmpty {
                Text("Play to where a solve starts and press I, then O where it ends. Each range becomes a solve in the library; the recording itself is never changed.\n\nSpace play · ← → frame · ⌥← ⌥→ 5 s · 4×/8× to skip idle time · P preview · ↩ analyze · [ ] previous/next · ⌫ delete")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .padding(8)
                Spacer()
            } else {
                ScrollViewReader { proxy in
                    List(selection: Binding(get: { playback.selectedExtractionID },
                                            set: { id in playback.selectExtraction(solves.first { $0.id == id }) })) {
                        ForEach(Array(solves.enumerated()), id: \.element.id) { index, solve in
                            row(solve, number: index + 1).tag(solve.id).id(solve.id)
                        }
                    }
                    .listStyle(.plain)
                    .environment(\.defaultMinListRowHeight, 26)
                    .contextMenu(forSelectionType: UUID.self) { ids in
                        if let solve = solves.first(where: { ids.contains($0.id) }) {
                            Button("Analyze") { playback.openSolve(solve) }
                            Button("Preview") { playback.selectExtraction(solve, preview: true) }
                            Divider()
                            Button("Delete…", role: .destructive) { deleting = solve }
                        }
                    } primaryAction: { ids in
                        if let solve = solves.first(where: { ids.contains($0.id) }) { playback.openSolve(solve) }
                    }
                    .onChange(of: playback.selectedExtractionID) { _, id in if let id { proxy.scrollTo(id) } }
                }
                if let solve = playback.selectedExtraction {
                    Divider()
                    HStack(spacing: 4) {
                        Button("Preview") { playback.selectExtraction(solve, preview: true) }.help("Play only this solve · P")
                        Button("Analyze") { playback.openSolve(solve) }.help("Open in review · ↩")
                        Spacer()
                        Button { deleting = solve } label: { Image(systemName: "trash") }.help("Delete this solve · ⌫")
                    }
                    .buttonStyle(.bordered).controlSize(.small).padding(6)
                }
            }
        }
        .background(.background)
    }

    private func row(_ solve: Solve, number: Int) -> some View {
        let range = solve.sourceRange ?? RecordingRange(start: 0, end: 0)
        return HStack(spacing: 6) {
            Text("\(number)").monospacedDigit().frame(width: 22, alignment: .trailing).foregroundStyle(.secondary)
            Text(Solve.clock(range.start)).monospacedDigit()
            Text(seconds(range.duration)).monospacedDigit().foregroundStyle(.secondary)
            Spacer(minLength: 2)
            if let time = solve.completedDuration { Text(seconds(time)).monospacedDigit() }
            StatusDot(color: Self.statusColor(solve))
                .help(solve.completedDuration != nil ? "Phases complete" : Self.statusColor(solve) == .orange ? "In review" : "Not reviewed")
        }
        .font(.callout)
    }
}
