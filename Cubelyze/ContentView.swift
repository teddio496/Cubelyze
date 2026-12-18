import AVKit
import SwiftUI

struct ContentView: View {
    @StateObject private var playback = PlaybackModel()
    private let refreshTimer = Timer.publish(every: 1.0 / 30, on: .main, in: .common).autoconnect()

    var body: some View {
        Group {
            if playback.selectedSolveID == nil {
                SolveLibrary(playback: playback)
            } else if playback.isExtracting {
                RecordingSplitView(playback: playback)
            } else {
                ReviewScreen(playback: playback)
            }
        }
        .frame(minWidth: 860, minHeight: 560)
        .onReceive(refreshTimer) { _ in playback.refresh() }
        .onDisappear { playback.player.pause() }
    }
}

// MARK: - Shared bits

extension SolveSegmentType {
    /// Short label for dense timeline blocks: "Cross", "F2L 1", "OLL 2", "PLL".
    var shortTitle: String {
        switch id {
        case "f2l.1", "f2l.2", "f2l.3", "f2l.4": return "F2L " + id.suffix(1)
        case "oll.1": return "EO"
        case "oll.2": return "CO"
        case "pll.1": return "CP"
        case "pll.2": return "EP"
        default: return title
        }
    }
}

private extension Solve {
    var taggableSegments: [SolveSegment] { segments.filter(PlaybackModel.hasCases) }
    var taggedCount: Int { taggableSegments.filter { $0.caseSelection != nil }.count }
}

func seconds(_ value: Double) -> String { String(format: "%.2f", max(0, value)) }

/// Proportional phase strip, used in library rows and the solve summary.
private struct PhaseSplitBar: View {
    let segments: [SolveSegment]
    var height: CGFloat = 6
    /// Seconds represented by the full width; nil fits the bar to its own segments.
    var scale: Double?

    var body: some View {
        GeometryReader { geometry in
            let segments = self.segments.filter { !$0.isSkipped }
            let total = segments.reduce(0) { $0 + max(0, $1.duration) }
            let width = geometry.size.width * CGFloat(scale.map { $0 > 0 ? min(1, total / $0) : 1 } ?? 1)
            HStack(spacing: 1) {
                ForEach(segments) { segment in
                    Rectangle().fill(segment.type.color.opacity(0.85))
                        .frame(width: total > 0 ? max(1, (width - CGFloat(segments.count - 1))
                                                       * CGFloat(segment.duration / total)) : 0)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 2))
        }
        .frame(height: height)
    }
}

/// Status text floating over the footage, so messages never shift the timeline.
struct StatusChip: View {
    let message: String?
    var isError = false

    var body: some View {
        if let message {
            Text(message).font(.caption)
                .foregroundStyle(isError || message.hasPrefix("Could not") ? Color.red : Color.primary)
                .lineLimit(2)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                .padding(8)
                .allowsHitTesting(false)
        }
    }
}

struct StatusDot: View {
    let color: Color
    var body: some View { Circle().fill(color).frame(width: 6, height: 6) }
}

// MARK: - Library

private struct SolveLibrary: View {
    @ObservedObject var playback: PlaybackModel
    @State private var query = ""
    @State private var filter = "All"
    @State private var removing: Solve?
    @AppStorage("LibraryMode") private var mode = "Solves"
    private let filters = ["All", "Unreviewed", "In progress", "Complete", "Missing"]

    private func status(_ solve: Solve) -> String {
        if !playback.videoExists(for: solve) { return "Missing" }
        if solve.completedDuration != nil { return "Complete" }
        return solve.segments.isEmpty && solve.annotations.isEmpty && solve.pendingSegment == nil ? "Unreviewed" : "In progress"
    }
    private func statusColor(_ status: String) -> Color {
        switch status { case "Complete": return .green; case "In progress": return .orange; case "Missing": return .red; default: return .secondary }
    }
    private var filtered: [Solve] {
        playback.librarySolves.filter { solve in
            (query.isEmpty || solve.filename.localizedStandardContains(query) || solve.scramble?.localizedStandardContains(query) == true
                || solve.phaseTemplate.title.localizedStandardContains(query))
                && (filter == "All" || status(solve) == filter)
        }
    }
    private var days: [Date] {
        Array(Set(filtered.map { Calendar.current.startOfDay(for: $0.recordedAt) })).sorted(by: >)
    }
    private var longest: Double {
        playback.librarySolves.map { $0.segments.reduce(0) { $0 + max(0, $1.duration) } }.max() ?? 0
    }
    private var summary: String {
        let times = playback.completedSolveDurations
        var parts = ["\(playback.librarySolves.count) solves", "\(times.count) complete"]
        if let best = times.min() {
            parts.append("best \(seconds(best))")
            parts.append("mean \(seconds(times.reduce(0, +) / Double(times.count)))")
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Picker("View", selection: $mode) {
                    Text("Solves").tag("Solves")
                    Text("Cases").tag("Cases")
                    Text("Stats").tag("Stats")
                    Text("Recordings").tag("Recordings")
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
                    .help("Solves, per-case statistics, or long recordings split into solves")
                if mode != "Stats" { TextField(mode == "Cases" ? "Search cases" : mode == "Recordings" ? "Search recordings" : "Search name, scramble, method", text: $query)
                    .textFieldStyle(.roundedBorder).frame(minWidth: 110, maxWidth: 280) }
                if mode == "Solves" {
                    // Segmented when there is room, a pop-up menu in narrow windows.
                    ViewThatFits(in: .horizontal) {
                        Picker("Status", selection: $filter) {
                            ForEach(filters, id: \.self) { Text($0).tag($0) }
                        }.pickerStyle(.segmented).labelsHidden().fixedSize()
                        Picker("Status", selection: $filter) {
                            ForEach(filters, id: \.self) { Text($0).tag($0) }
                        }.labelsHidden().fixedSize()
                    }
                }
                Spacer(minLength: 4)
                ViewThatFits(in: .horizontal) {
                    Text(summary).font(.caption).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).fixedSize()
                    Color.clear.frame(width: 0, height: 0)
                }
                Button("Split Recording…", action: playback.chooseRecording).keyboardShortcut("o", modifiers: [.command, .shift])
                    .help("Cut one long practice video into solves without copying it (⇧⌘O)")
                Button("Import…", action: playback.chooseVideo).keyboardShortcut("o")
                    .help("Import solve videos (⌘O). You can also drop videos here.")
            }
            .controlSize(.small)
            .padding(.horizontal, 8).padding(.vertical, 6)
            if let message = playback.importMessage ?? playback.errorMessage ?? playback.saveMessage {
                Text(message).font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8).padding(.bottom, 4)
            }
            Divider()
            if mode == "Cases" {
                CaseStatsView(playback: playback, query: query)
            } else if mode == "Stats" {
                StatsView(playback: playback)
            } else if mode == "Recordings" {
                recordingList
            } else if filtered.isEmpty {
                Text(playback.librarySolves.isEmpty ? "Drop solve videos here or press ⌘O" : "No matching solves")
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(days, id: \.self) { day in
                        Section {
                            ForEach(filtered.filter { Calendar.current.isDate($0.recordedAt, inSameDayAs: day) }) { solve in
                                row(solve)
                            }
                        } header: {
                            Text(day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().year()))
                                .font(.caption2)
                        }
                    }
                }
                .listStyle(.plain)
                .environment(\.defaultMinListRowHeight, 34)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            guard !files.isEmpty else { return false }
            Task { await playback.importVideos(files) }
            return true
        }
        .confirmationDialog("Remove \(removing?.displayName ?? "solve") from the library?",
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Remove", role: .destructive) { if let removing { playback.removeSolve(removing) }; removing = nil }
            Button("Cancel", role: .cancel) { removing = nil }
        } message: {
            Text(removing?.isRecording == true
                 ? "Solves already split from it stay in the library. The video file stays where it is."
                 : "Its phases, events, tags and cases are deleted. The video file stays where it is.")
        }
    }

    private func row(_ solve: Solve) -> some View {
        let state = status(solve)
        let taggable = solve.taggableSegments.count
        return Button { playback.openSolve(solve) } label: {
            HStack(spacing: 10) {
                SolveThumbnail(playback: playback, solve: solve)
                VStack(alignment: .leading, spacing: 1) {
                    Text(solve.displayName).lineLimit(1)
                    HStack(spacing: 4) {
                        Text("\(solve.recordedAt.formatted(date: .omitted, time: .shortened)) · \(solve.phaseTemplate.title)")
                        if solve.reconstruction != nil {
                            Image(systemName: "cube").help("Has a move-level reconstruction")
                        }
                    }
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                .frame(width: 230, alignment: .leading)
                PhaseSplitBar(segments: solve.segments, scale: longest)
                    .frame(maxWidth: .infinity)
                    .help(solve.segments.map { "\($0.type.shortTitle) \($0.isSkipped ? "skip" : seconds($0.duration))" }.joined(separator: " · "))
                Text(taggable == 0 ? "" : "\(solve.taggedCount)/\(taggable)")
                    .font(.caption).monospacedDigit().foregroundStyle(solve.taggedCount == taggable && taggable > 0 ? .primary : .secondary)
                    .frame(width: 36, alignment: .trailing)
                    .help("Phases with a tagged case")
                Text("\(solve.annotations.count)")
                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    .frame(width: 24, alignment: .trailing)
                    .help("Events")
                HStack(spacing: 4) { StatusDot(color: statusColor(state)); Text(state).font(.caption).foregroundStyle(.secondary) }
                    .frame(width: 84, alignment: .leading)
                Text(solve.completedDuration.map(seconds) ?? "—").monospacedDigit()
                    .frame(width: 56, alignment: .trailing)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Open") { playback.openSolve(solve) }
            Button("Show Video in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([playback.thumbnailURL(for: solve)])
            }.disabled(!playback.videoExists(for: solve))
            Button("Relink Video…") { playback.relinkVideo(for: solve) }
            if solve.isExtracted {
                Button("Open Recording") { playback.openSourceRecording(of: solve) }
            } else {
                Button("Split into Solves…") { playback.splitIntoSolves(solve) }
                    .help("For a video with several solves: cut it into solves without copying it")
            }
            Divider()
            Button("Remove from Library…", role: .destructive) { removing = solve }
        }
    }

    private var recordingList: some View {
        let recordings = playback.recordings.filter {
            query.isEmpty || $0.filename.localizedStandardContains(query)
        }
        return Group {
            if recordings.isEmpty {
                Text(playback.recordings.isEmpty ? "Split Recording… (⇧⌘O) cuts one long practice video into solves" : "No matching recordings")
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(recordings) { recording in
                    let split = playback.extractedSolves(of: recording.id)
                    let reviewed = split.filter { !$0.segments.isEmpty || !$0.annotations.isEmpty }.count
                    Button { playback.openSolve(recording) } label: {
                        HStack(spacing: 10) {
                            SolveThumbnail(playback: playback, solve: recording)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(recording.displayName).lineLimit(1)
                                Text(recording.recordedAt.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if recording.pendingExtractionStart != nil {
                                Text("start marked").font(.caption).foregroundStyle(.orange)
                            }
                            Text("\(split.count) solve\(split.count == 1 ? "" : "s")").font(.caption).monospacedDigit()
                            Text("\(reviewed) reviewed").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                                .frame(width: 72, alignment: .trailing)
                            if !playback.videoExists(for: recording) {
                                HStack(spacing: 4) { StatusDot(color: .red); Text("Missing").font(.caption).foregroundStyle(.secondary) }
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("Open") { playback.openSolve(recording) }
                        Button("Show Video in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([playback.thumbnailURL(for: recording)])
                        }.disabled(!playback.videoExists(for: recording))
                        Button("Relink Video…") { playback.relinkVideo(for: recording) }
                        Divider()
                        Button("Remove Recording…", role: .destructive) { removing = recording }
                    }
                }
                .listStyle(.plain)
                .environment(\.defaultMinListRowHeight, 34)
            }
        }
    }
}

struct SolveThumbnail: View {
    @ObservedObject var playback: PlaybackModel
    let solve: Solve
    @State private var image: NSImage?
    var body: some View {
        Group {
            if let image { Image(nsImage: image).resizable().scaledToFill() }
            else { Image(systemName: "video").font(.caption).frame(maxWidth: .infinity, maxHeight: .infinity).background(.quaternary) }
        }.frame(width: 48, height: 27).clipped().clipShape(RoundedRectangle(cornerRadius: 3))
        .task(id: solve.videoPath) {
            let url = playback.thumbnailURL(for: solve)
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 96, height: 54)
            let time = (solve.sourceRange?.start ?? 0) + (solve.segments.first?.start ?? 0)
            if let result = try? await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)) {
                image = NSImage(cgImage: result.image, size: .zero)
            }
        }
    }
}

// MARK: - Review

private struct ReviewScreen: View {
    @ObservedObject var playback: PlaybackModel
    @AppStorage("ShowsInspector") private var showsInspector = true
    @State private var confirmsTrim = false
    @State private var confirmsDeleteOriginal = false
    @State private var zoom: CGFloat = 1
    @State private var focusPlayhead = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HSplitView {
                VStack(spacing: 0) {
                    ReviewStage(playback: playback)
                        .frame(minHeight: 150, maxHeight: .infinity)
                        .overlay(alignment: .bottomLeading) {
                            StatusChip(message: playback.errorMessage ?? playback.saveMessage
                                       ?? playback.annotationMessage ?? playback.segmentMessage,
                                       isError: playback.errorMessage != nil)
                        }
                    ControlStrip(playback: playback, zoom: $zoom, focusPlayhead: $focusPlayhead)
                    ReviewTimeline(playback: playback, zoom: $zoom, focusPlayhead: $focusPlayhead)
                }
                .frame(minWidth: 540)
                if showsInspector {
                    AnalysisInspector(playback: playback)
                        .frame(minWidth: 260, idealWidth: 330, maxWidth: 460)
                }
            }
        }
        .disabled(playback.isTrimming)
        .onChange(of: playback.selectedSolveID) { _, _ in zoom = 1 }
        .confirmationDialog("Trim video to the completed solve?", isPresented: $confirmsTrim) {
            Button("Trim Video") { Task { await playback.trimCompletedSolve() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Cubelyze makes a copy without the video before the first phase and after the last one. Your original file is not changed, and Undo Trim stays available until you delete it.")
        }
        .confirmationDialog("Move the original video to the Trash?", isPresented: $confirmsDeleteOriginal) {
            Button("Move to Trash", role: .destructive) { playback.deleteTrimOriginal() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The trimmed copy stays in your library. After this, the trim can no longer be undone.")
        }
    }

    private var saveState: (Color, String) {
        if playback.saveMessage?.hasPrefix("Could not save") == true { return (.red, "Save failed") }
        return playback.isSaving ? (.orange, "Saving…") : (.green.opacity(0.7), "Saved")
    }

    private var header: some View {
        HStack(spacing: 6) {
            Button { playback.showLibrary() } label: { Image(systemName: "chevron.left") }
                .keyboardShortcut("l", modifiers: .command).help("Library (⌘L)")
            Button { playback.openAdjacentSolve(-1) } label: { Image(systemName: "chevron.up") }
                .keyboardShortcut("[", modifiers: .command).disabled(playback.adjacentSolve(-1) == nil)
                .help("Newer solve (⌘[)")
            Button { playback.openAdjacentSolve(1) } label: { Image(systemName: "chevron.down") }
                .keyboardShortcut("]", modifiers: .command).disabled(playback.adjacentSolve(1) == nil)
                .help("Older solve (⌘])")
            Text(playback.selectedSolve?.displayName ?? playback.filename ?? "")
                .fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
            Text(playback.phaseTemplate.title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            if let solve = playback.selectedSolve, solve.isExtracted {
                Button { playback.openSourceRecording(of: solve) } label: { Image(systemName: "scissors") }
                    .help("Back to the recording this solve was split from")
            }
            if let solve = playback.selectedSolve, !playback.videoExists(for: solve) {
                Button("Relink Video…") { playback.relinkVideo(for: solve) }.foregroundStyle(.red)
            }
            Spacer(minLength: 4)
            StatusDot(color: saveState.0).help(saveState.1)
            Toggle(isOn: $playback.showsCubeReplay) { Image(systemName: "cube") }
                .toggleStyle(.button).help("Video + 3D replay side by side (V)")
            Toggle(isOn: $playback.showsAnalysisOverlay) { Image(systemName: "text.below.photo") }
                .toggleStyle(.button).help("Video overlay (⌘⇧H)")
            Toggle(isOn: $showsInspector) { Image(systemName: "sidebar.right") }
                .toggleStyle(.button).keyboardShortcut("i", modifiers: [.command, .option])
                .help("Inspector (⌥⌘I)")
            Menu {
                Button("Import Video…", action: playback.chooseVideo).keyboardShortcut("o")
                Divider()
                if playback.canUndoTrim {
                    Button("Undo Trim") { playback.undoTrim() }
                    Button("Delete Original Video…") { confirmsDeleteOriginal = true }
                } else if playback.selectedSolve?.isExtracted != true {
                    Button("Trim Video to Solve…") { confirmsTrim = true }.disabled(playback.trimRange == nil)
                }
            } label: { Image(systemName: "ellipsis.circle") }
            .menuIndicator(.hidden).fixedSize()
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
        .padding(.horizontal, 8).frame(height: 28)
    }
}

struct AnalysisVideoView: View {
    @ObservedObject var playback: PlaybackModel
    @State private var zoom: CGFloat = 1
    @State private var pan: CGSize = .zero
    @State private var dragOrigin: CGSize?
    @State private var hovering = false

    var body: some View {
        GeometryReader { geometry in
            let videoWidth = min(geometry.size.width,
                                 geometry.size.height * playback.videoAspectRatio)
            let videoHeight = videoWidth / playback.videoAspectRatio
            ZStack {
                PlayerView(playback: playback)
                    .scaleEffect(zoom).offset(pan)
                    .gesture(DragGesture().onChanged { value in
                        guard zoom > 1 else { return }
                        if dragOrigin == nil { dragOrigin = pan }
                        let origin = dragOrigin ?? .zero
                        let limitX = geometry.size.width * (zoom - 1) / 2
                        let limitY = geometry.size.height * (zoom - 1) / 2
                        pan = CGSize(width: min(limitX, max(-limitX, origin.width + value.translation.width)),
                                     height: min(limitY, max(-limitY, origin.height + value.translation.height)))
                    }.onEnded { _ in dragOrigin = nil })
                    .gesture(MagnifyGesture().onChanged { value in
                        zoom = min(4, max(1, value.magnification))
                    }.onEnded { _ in if zoom == 1 { pan = .zero } })
                if playback.showsAnalysisOverlay && playback.isReady {
                    AnalysisOverlay(playback: playback)
                        .padding(8)
                        .frame(width: videoWidth, height: videoHeight, alignment: .topLeading)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height).clipped()
            .contentShape(Rectangle())
            // Clicking the footage leaves any text field so review keys work again.
            .simultaneousGesture(TapGesture().onEnded { NSApp.keyWindow?.makeFirstResponder(nil) })
            .overlay(alignment: .bottomTrailing) {
                if hovering || zoom > 1 {
                    HStack(spacing: 6) {
                        Button { zoom = max(1, zoom - 0.5); if zoom == 1 { pan = .zero } } label: { Image(systemName: "minus") }
                        Button("\(zoom, specifier: "%.1f")×") { zoom = 1; pan = .zero }.monospacedDigit().help("Reset zoom")
                        Button { zoom = min(4, zoom + 0.5) } label: { Image(systemName: "plus") }
                    }
                    .buttonStyle(.borderless).controlSize(.small)
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background(.regularMaterial, in: Capsule()).padding(6)
                }
            }
        }
        .background(.black)
        .onHover { hovering = $0 }
        .onChange(of: playback.selectedSolveID) { _, _ in zoom = 1; pan = .zero }
    }
}

/// The footage alone, or a square crop of it beside the 3D replay (V).
private struct ReviewStage: View {
    @ObservedObject var playback: PlaybackModel

    var body: some View {
        if playback.showsCubeReplay {
            // Two halves that fill the stage: no letterboxing, the cube framing follows the shorter side.
            VStack(spacing: 2) {
                HStack(spacing: 2) {
                    SquareVideoView(playback: playback).frame(maxWidth: .infinity, maxHeight: .infinity)
                    CubeReplayPane(playback: playback, runner: playback.runner).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                if let replay = playback.replay, !replay.steps.isEmpty {
                    MoveStrip(playback: playback, timeline: replay)
                }
            }
            .background(.black)
        } else {
            AnalysisVideoView(playback: playback)
        }
    }
}

/// A window onto the footage, framed on the cube (the square region fits the pane's shorter side). Drag to move it, pinch or ± to zoom;
/// the framing is saved with the solve and also crops the frames sent for reconstruction.
private struct SquareVideoView: View {
    @ObservedObject var playback: PlaybackModel
    @State private var dragOrigin: CubeRegion?
    @State private var zoomOrigin: CubeRegion?
    @State private var hovering = false

    private static let full = CubeRegion(x: 0.5, y: 0.5, size: 1)
    private var region: CubeRegion { playback.cubeFrame ?? Self.full }

    private func clamped(_ value: CubeRegion) -> CubeRegion {
        CubeRegion(x: min(1, max(0, value.x)), y: min(1, max(0, value.y)), size: min(1.5, max(0.12, value.size)))
    }

    private func zoom(by factor: Double) {
        playback.setCubeFrame(clamped(CubeRegion(x: region.x, y: region.y, size: region.size / factor)), commit: true)
    }

    var body: some View {
        GeometryReader { geometry in
            let pane = geometry.size
            let height = min(pane.width, pane.height) / region.size
            let width = height * playback.videoAspectRatio
            ZStack(alignment: .topLeading) {
                PlayerView(playback: playback)
                    .frame(width: width, height: height)
                    .offset(x: pane.width / 2 - region.x * width, y: pane.height / 2 - region.y * height)
                    .allowsHitTesting(false)
                if playback.showsAnalysisOverlay && playback.isReady {
                    AnalysisOverlay(playback: playback).padding(8).allowsHitTesting(false)
                }
            }
            .frame(width: pane.width, height: pane.height, alignment: .topLeading)
            .clipped()
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 2).onChanged { value in
                let origin = dragOrigin ?? region
                if dragOrigin == nil { dragOrigin = origin }
                playback.setCubeFrame(clamped(CubeRegion(x: origin.x - value.translation.width / width,
                                                         y: origin.y - value.translation.height / height,
                                                         size: origin.size)), commit: false)
            }.onEnded { _ in dragOrigin = nil; playback.setCubeFrame(region, commit: true) })
            .simultaneousGesture(MagnifyGesture().onChanged { value in
                let origin = zoomOrigin ?? region
                if zoomOrigin == nil { zoomOrigin = origin }
                playback.setCubeFrame(clamped(CubeRegion(x: origin.x, y: origin.y, size: origin.size / value.magnification)), commit: false)
            }.onEnded { _ in zoomOrigin = nil; playback.setCubeFrame(region, commit: true) })
            .simultaneousGesture(TapGesture(count: 2).onEnded {
                playback.setCubeFrame(playback.reconstruction?.cubeRegion, commit: true)
            })
            .simultaneousGesture(TapGesture().onEnded { NSApp.keyWindow?.makeFirstResponder(nil) })
            .overlay(alignment: .bottomTrailing) {
                if hovering {
                    HStack(spacing: 6) {
                        Button { zoom(by: 1 / 1.25) } label: { Image(systemName: "minus") }.help("Zoom out")
                        Text("\(1 / region.size, specifier: "%.1f")×").monospacedDigit()
                        Button { zoom(by: 1.25) } label: { Image(systemName: "plus") }.help("Zoom in on the cube")
                        Button { playback.setCubeFrame(nil, commit: true) } label: { Image(systemName: "arrow.counterclockwise") }
                            .help("Reset framing")
                    }
                    .buttonStyle(.borderless).controlSize(.small)
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background(.regularMaterial, in: Capsule()).padding(6)
                }
            }
            .help("Drag to frame the cube · pinch or ± to zoom · double-click to use the detected framing")
        }
        .background(.black)
        .onHover { hovering = $0 }
    }
}

/// One-line chip over the footage: current phase, its case, and running events.
private struct AnalysisOverlay: View {
    @ObservedObject var playback: PlaybackModel

    var body: some View {
        let time = playback.overlayTime
        let segment = playback.segments.first { $0.start <= time && time < $0.end }
        let caseName = segment?.caseSelection.flatMap { CaseCatalog.find($0.caseID) }
            .map { $0.shortName.hasPrefix("#") ? "case \($0.shortName)" : $0.name }
        let pending = playback.pendingAnnotation.flatMap { $0.start <= time ? $0 : nil }
        if playback.overlaySegmentType != nil || !playback.overlayIntervals.isEmpty || pending != nil || !playback.overlayPointEvents.isEmpty {
            HStack(spacing: 6) {
                if let phase = playback.overlaySegmentType {
                    Text(phase.overlayTitle).fontWeight(.semibold)
                    if let segment {
                        Text("\(seconds(time - segment.start))/\(seconds(segment.duration))").foregroundStyle(.secondary)
                    } else if let pendingSegment = playback.pendingSegment {
                        Text(seconds(time - pendingSegment.start)).foregroundStyle(.secondary)
                    }
                    if let caseName { Text(caseName).foregroundStyle(.secondary) }
                }
                ForEach(playback.overlayIntervals) { event in
                    eventLine(event.category, elapsed: time - event.timing.start)
                }
                if let pending { eventLine(pending.category, elapsed: time - pending.start) }
                ForEach(playback.overlayPointEvents) { event in eventLine(event.category, elapsed: nil) }
            }
            .font(.caption).monospacedDigit().lineLimit(1)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(.regularMaterial, in: Capsule())
            .accessibilityElement(children: .combine)
        }
    }

    private func eventLine(_ category: AnnotationCategory, elapsed: Double?) -> some View {
        HStack(spacing: 3) {
            StatusDot(color: category.color)
            Text(category.title)
            if let elapsed { Text(seconds(elapsed)) }
        }
    }
}

// MARK: - Control strip

private struct ControlStrip: View {
    @ObservedObject var playback: PlaybackModel
    @Binding var zoom: CGFloat
    @Binding var focusPlayhead: Bool

    private var displayedPosition: Double { playback.scrubPosition ?? playback.position }

    private func zoomToRange(_ start: Double?, _ end: Double?) {
        guard let start, let end, end > start, playback.duration > 0 else { return }
        zoom = min(32, max(1, CGFloat(playback.duration / (end - start)) * 0.9))
        playback.seek(to: start)
        focusPlayhead.toggle()
    }

    var body: some View {
        HStack(spacing: 4) {
            Button(action: playback.togglePlayback) {
                Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill").frame(width: 14)
            }.help("Play / pause · Space")
            Button("−1s") { playback.seek(by: -1) }.help("Back one second · ⇧←")
            Button { playback.stepFrame(by: -1) } label: { Image(systemName: "backward.frame") }.help("Previous frame · ←")
            Button { playback.stepFrame(by: 1) } label: { Image(systemName: "forward.frame") }.help("Next frame · →")
            Button("+1s") { playback.seek(by: 1) }.help("Forward one second · ⇧→")
            Picker("Speed", selection: Binding(get: { playback.speed }, set: playback.setSpeed)) {
                ForEach([Float(0.1), 0.25, 0.5, 1, 2], id: \.self) { value in
                    Text(value < 1 ? "\(value, specifier: value == 0.25 ? "%.2f" : "%.1f")×" : "\(Int(value))×").tag(value)
                }
            }.labelsHidden().fixedSize().help("Playback speed")
            Toggle(isOn: Binding(get: { playback.loopRange != nil }, set: { _ in playback.toggleLoop() })) {
                Image(systemName: "repeat")
            }.toggleStyle(.button).help("Loop selected phase or event · L")
            Text("\(PlaybackModel.timestamp(displayedPosition)) / \(PlaybackModel.timestamp(playback.duration))")
                .font(.caption).monospacedDigit().foregroundStyle(.secondary).fixedSize()
            Divider().frame(height: 16)
            markButton
            if let pending = playback.pendingSegment {
                Button("Skip") { playback.skipPendingPhase() }
                    .help("\(pending.type.title) was not needed (e.g. OLL skip) · S")
                Button { playback.cancelPendingSegment() } label: { Image(systemName: "xmark") }
                    .help("Cancel the running phase")
            }
            Divider().frame(height: 16)
            ViewThatFits(in: .horizontal) {
                eventButtons(compact: false)
                eventButtons(compact: true)
            }
            Spacer(minLength: 0)
            Button { zoom = max(1, zoom / 2) } label: { Image(systemName: "minus.magnifyingglass") }.help("Zoom timeline out")
            Button { zoom = min(32, zoom * 2); focusPlayhead.toggle() } label: { Image(systemName: "plus.magnifyingglass") }.help("Zoom timeline in")
            Menu("Fit") {
                Button("Video") { zoom = 1 }
                Button("Solve") { zoomToRange(playback.segments.first?.start, playback.segments.last?.end) }
                    .disabled(playback.segments.isEmpty)
                Button("Selection") {
                    if let segment = playback.selectedSegment { zoomToRange(segment.start, segment.end) }
                    else if let event = playback.selectedAnnotation { zoomToRange(event.timing.start - 1, (event.timing.end ?? event.timing.start) + 1) }
                }.disabled(playback.selectedSegment == nil && playback.selectedAnnotation == nil)
            } primaryAction: {
                if playback.segments.isEmpty || zoom > 1 { zoom = 1 }
                else { zoomToRange(playback.segments.first?.start, playback.segments.last?.end) }
            }
            .fixedSize().help("Fit solve / video")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(!playback.isReady)
        .padding(.horizontal, 8).padding(.vertical, 4)
    }

    @ViewBuilder private var markButton: some View {
        if playback.sequenceComplete {
            Label("Complete", systemImage: "checkmark.circle.fill").labelStyle(.titleAndIcon)
                .font(.caption).foregroundStyle(.green).fixedSize()
        } else {
            Button(playback.segmentActionTitle) { playback.markNextSegmentBoundary() }
                .buttonStyle(.borderedProminent).lineLimit(1).fixedSize()
                .help("Mark phase boundary · M or ⇧N")
        }
    }

    private func eventButtons(compact: Bool) -> some View {
        HStack(spacing: 4) {
            ForEach(AnnotationCategory.allCases, id: \.self) { category in
                let ending = category == .pause && playback.pendingAnnotation != nil
                Button { playback.addAnnotation(category) } label: {
                    HStack(spacing: 3) {
                        StatusDot(color: category.color)
                        if !compact { Text(ending ? "End Pause" : category.title) }
                        Text("\(category.rawValue)").foregroundStyle(.tertiary)
                    }
                }
                .help("\(ending ? "End" : "Add") \(category.title) · \(category.rawValue)")
            }
            if playback.pendingAnnotation != nil {
                Button { playback.cancelPendingAnnotation() } label: { Image(systemName: "xmark") }
                    .help("Cancel the open pause · Esc")
            }
        }
        .fixedSize()
    }
}

// MARK: - Timeline

private struct ReviewTimeline: View {
    @ObservedObject var playback: PlaybackModel
    @Binding var zoom: CGFloat
    @Binding var focusPlayhead: Bool

    private let rulerHeight: CGFloat = 16
    private let phaseHeight: CGFloat = 34
    private let eventHeight: CGFloat = 22
    private let movesHeight: CGFloat = 12
    private var showsMoves: Bool { !(playback.replay?.steps.isEmpty ?? true) }
    private var lanesHeight: CGFloat { rulerHeight + phaseHeight + eventHeight + 4 + (showsMoves ? movesHeight + 2 : 0) }
    private var displayedPosition: Double { playback.scrubPosition ?? playback.position }

    private func x(_ time: Double, width: CGFloat) -> CGFloat {
        guard playback.duration > 0 else { return 0 }
        return width * min(1, max(0, time / playback.duration))
    }

    private func pointClusters(width: CGFloat) -> [[VideoAnnotation]] {
        let grouped = Dictionary(grouping: playback.annotations.filter { $0.timing.end == nil }) {
            Int(x($0.timing.start, width: width) / 14)
        }
        return grouped.keys.sorted().compactMap { grouped[$0] }
    }

    var body: some View {
        GeometryReader { geometry in
            let width = max(1, (geometry.size.width - 16) * zoom)
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: zoom > 1) {
                    VStack(alignment: .leading, spacing: 2) {
                        ruler(width: width)
                        phaseLane(width: width)
                        if showsMoves { movesLane(width: width) }
                        eventLane(width: width)
                    }
                    .overlay(alignment: .topLeading) {
                        Rectangle().fill(Color.primary)
                            .frame(width: 1.5, height: lanesHeight)
                            .offset(x: min(width - 1.5, max(0, x(displayedPosition, width: width) - 0.75)))
                            .allowsHitTesting(false)
                    }
                    .overlay(alignment: .topLeading) {
                        // Invisible anchors let zoom and playback keep the playhead in view.
                        Color.clear.frame(width: 1, height: 1).id("playhead")
                            .offset(x: x(displayedPosition, width: width))
                    }
                    .frame(width: width)
                    .padding(.horizontal, 8)
                }
                .onChange(of: focusPlayhead) { _, _ in proxy.scrollTo("playhead", anchor: .center) }
                .onChange(of: Int(displayedPosition * 4)) { _, _ in
                    // Follow playback page-by-page when zoomed in.
                    if zoom > 1, playback.isPlaying { proxy.scrollTo("playhead", anchor: UnitPoint(x: 0.3, y: 0)) }
                }
            }
        }
        .frame(height: lanesHeight + 10)
        .padding(.bottom, 2)
        .disabled(!playback.isReady || playback.duration <= 0)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Video timeline")
        .accessibilityValue("\(PlaybackModel.timestamp(displayedPosition)) of \(PlaybackModel.timestamp(playback.duration))")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: playback.seek(by: 1)
            case .decrement: playback.seek(by: -1)
            @unknown default: break
            }
        }
    }

    private func ruler(width: CGFloat) -> some View {
        TimelineRuler(playback: playback, width: width, height: rulerHeight)
    }

    private func phaseLane(width: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 3).fill(.secondary.opacity(0.08))
                .contentShape(Rectangle())
                .onTapGesture { playback.clearSelection() }
            ForEach(playback.segments.filter(\.isSkipped)) { segment in
                let selected = playback.selectedSegmentID == segment.id
                Button { playback.selectSegment(segment) } label: {
                    Rectangle().fill(segment.type.color.opacity(selected ? 1 : 0.6))
                        .frame(width: 3, height: phaseHeight)
                        // Badge hangs left of the line, in the earlier block's empty corner,
                        // so the next phase's label stays readable.
                        .overlay(alignment: .bottomTrailing) {
                            Text("skip").font(.system(size: 8, weight: .semibold))
                                .padding(.horizontal, 2).background(segment.type.color, in: RoundedRectangle(cornerRadius: 2))
                                .foregroundStyle(.white).fixedSize().padding(.bottom, 2)
                        }
                }
                .buttonStyle(.plain)
                .help("\(segment.type.title) skipped at \(PlaybackModel.timestamp(segment.start))")
                .accessibilityLabel("\(segment.type.title) skipped")
                .offset(x: x(segment.start, width: width) - 1.5)
            }
            ForEach(playback.segments.filter { !$0.isSkipped }) { segment in
                let blockWidth = max(2, x(segment.end, width: width) - x(segment.start, width: width))
                let selected = playback.selectedSegmentID == segment.id
                let caseName = segment.caseSelection.flatMap { CaseCatalog.find($0.caseID)?.shortName }
                Button { playback.selectSegment(segment) } label: {
                    VStack(alignment: .leading, spacing: 0) {
                        if blockWidth >= 30 {
                            HStack(spacing: 4) {
                                Text(segment.type.shortTitle).fontWeight(.medium)
                                if blockWidth >= 78 { Text(seconds(segment.duration)).foregroundStyle(.secondary) }
                            }
                        }
                        if blockWidth >= 30, PlaybackModel.hasCases(segment) {
                            Text(caseName ?? "?").foregroundStyle(caseName == nil ? .tertiary : .secondary)
                        }
                    }
                    .font(.caption2).monospacedDigit().lineLimit(1)
                    .padding(.horizontal, 4)
                    .frame(width: blockWidth, height: phaseHeight, alignment: .leading)
                    .background(segment.type.color.opacity(selected ? 0.5 : 0.22))
                    .overlay {
                        if selected { RoundedRectangle(cornerRadius: 2).stroke(segment.type.color, lineWidth: 1.5) }
                    }
                }
                .buttonStyle(.plain)
                .help("\(segment.type.title): \(PlaybackModel.timestamp(segment.start))–\(PlaybackModel.timestamp(segment.end))\(caseName.map { " · \($0)" } ?? "")")
                .accessibilityLabel("\(segment.type.title), \(PlaybackModel.timestamp(segment.duration))\(caseName.map { ", case \($0)" } ?? "")")
                .offset(x: x(segment.start, width: width))
            }
            // One handle per boundary: skipped phases sitting on it move with it.
            ForEach(zip(playback.segments, playback.segments.dropFirst()).filter { !$0.0.isSkipped }.map(\.1)) { segment in
                TimelineSegmentBoundary(playback: playback, right: segment, timelineWidth: width, height: phaseHeight)
                    .offset(x: x(segment.start, width: width) - 6)
            }
            if let pending = playback.pendingSegment, displayedPosition > pending.start {
                Text(pending.type.shortTitle)
                    .font(.caption2)
                    .padding(.horizontal, 4)
                    .frame(width: max(2, x(displayedPosition, width: width) - x(pending.start, width: width)),
                           height: phaseHeight, alignment: .leading)
                    .background(pending.type.color.opacity(0.12))
                    .overlay(alignment: .leading) { Rectangle().fill(pending.type.color).frame(width: 1) }
                    .offset(x: x(pending.start, width: width))
                    .allowsHitTesting(false)
            }
        }
        .frame(width: width, height: phaseHeight)
    }

    /// One tick per reconstructed move (rotations purple, inferred moves faint); unresolved spans in orange.
    private func movesLane(width: CGFloat) -> some View {
        let steps = playback.replay?.steps ?? []
        let gaps = playback.reconstruction?.unresolved ?? []
        return Canvas { context, size in
            for gap in gaps {
                let rect = CGRect(x: x(gap.start, width: width), y: 0,
                                  width: max(1, x(gap.end, width: width) - x(gap.start, width: width)), height: size.height)
                context.fill(Path(rect), with: .color(.orange.opacity(0.18)))
            }
            // Labels once a quarter second spans at least 16 points.
            let labelled = width / CGFloat(max(0.001, playback.duration)) * 0.25 >= 16
            for step in steps {
                let left = x(step.start, width: width)
                let rect = CGRect(x: left, y: 2, width: max(1.5, x(step.end, width: width) - left), height: size.height - 4)
                let color: Color = step.move.isRotation ? .purple : step.inferred ? .secondary.opacity(0.5) : .primary.opacity(0.7)
                context.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(color))
                if labelled {
                    context.draw(Text(step.move.notation).font(.system(size: 8)).foregroundStyle(.secondary),
                                 at: CGPoint(x: left + 1, y: size.height / 2), anchor: .leading)
                }
            }
        }
        .frame(width: width, height: movesHeight)
        .contentShape(Rectangle())
        .onTapGesture { location in
            guard playback.duration > 0 else { return }
            let time = Double(location.x / width) * playback.duration
            if let step = steps.min(by: { abs($0.start - time) < abs($1.start - time) }) { playback.seek(to: step.start) }
        }
        .help("Reconstructed moves · click to jump to a move · , and . step between moves")
    }

    private func eventLane(width: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 3).fill(.secondary.opacity(0.08))
            ForEach(playback.annotations) { annotation in
                if let end = annotation.timing.end {
                    TimelineIntervalBar(playback: playback, annotation: annotation,
                                        spanWidth: max(3, x(end, width: width) - x(annotation.timing.start, width: width)),
                                        timelineWidth: width, height: eventHeight)
                    .help("\(annotation.category.title): \(PlaybackModel.timestamp(annotation.timing.start))–\(PlaybackModel.timestamp(end))")
                    .offset(x: x(annotation.timing.start, width: width) - 9)
                }
            }
            if let pending = playback.pendingAnnotation, displayedPosition > pending.start {
                Rectangle().fill(pending.category.color.opacity(0.3))
                    .frame(width: max(2, x(displayedPosition, width: width) - x(pending.start, width: width)), height: eventHeight - 4)
                    .offset(x: x(pending.start, width: width))
                    .allowsHitTesting(false)
            }
            ForEach(pointClusters(width: width), id: \.first!.id) { cluster in
                let event = cluster[0]
                let selected = cluster.contains { $0.id == playback.selectedAnnotationID }
                Group {
                    if cluster.count == 1 {
                        Button { playback.selectAnnotation(event) } label: { marker(event.category, selected: selected) }
                    } else {
                        Menu {
                            ForEach(cluster) { annotation in
                                Button("\(annotation.category.title) · \(PlaybackModel.timestamp(annotation.timing.start))") {
                                    playback.selectAnnotation(annotation)
                                }
                            }
                        } label: { Text("\(cluster.count)").font(.caption2.bold()) }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden)
                    }
                }
                .frame(width: 14, height: eventHeight)
                .buttonStyle(.plain)
                .help(cluster.map { "\($0.category.title) · \(PlaybackModel.timestamp($0.timing.start))" }.joined(separator: "\n"))
                .offset(x: min(width - 14, max(0, x(event.timing.start, width: width) - 7)))
            }
        }
        .frame(width: width, height: eventHeight)
    }

    private func marker(_ category: AnnotationCategory, selected: Bool) -> some View {
        let symbol: String
        switch category {
        case .rotation: symbol = "arrow.triangle.2.circlepath"
        case .regrip: symbol = "hand.raised.fill"
        default: symbol = "diamond.fill"
        }
        return Image(systemName: symbol)
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(category.color)
            .frame(width: 14, height: 16)
            .background(selected ? Color.primary.opacity(0.25) : .clear, in: RoundedRectangle(cornerRadius: 3))
    }
}

// MARK: - Inspector (driven entirely by selection)

private struct AnalysisInspector: View {
    @ObservedObject var playback: PlaybackModel
    @State private var requestedTemplate: SolveMethodTemplate?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if let annotation = playback.selectedAnnotation {
                    EventInspector(playback: playback, annotation: annotation).id(annotation.id)
                } else if let segment = playback.selectedSegment {
                    PhaseInspector(playback: playback, segment: segment).id(segment.id)
                } else {
                    SolveSummary(playback: playback, requestedTemplate: $requestedTemplate)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
        }
        .confirmationDialog("Change solve method?", isPresented: Binding(
            get: { requestedTemplate != nil },
            set: { if !$0 { requestedTemplate = nil } }
        )) {
            Button("Change Method and Clear Phases", role: .destructive) {
                if let requestedTemplate { playback.updateMethodTemplate(requestedTemplate) }
                requestedTemplate = nil
            }
            Button("Cancel", role: .cancel) { requestedTemplate = nil }
        } message: {
            Text("Changing the method clears existing phase timings and cases. Events and the scramble are kept.")
        }
    }
}

/// Header row shared by phase and event inspectors.
private struct InspectorHeader<Trailing: View>: View {
    let color: Color
    let title: String
    let detail: String
    let onClose: () -> Void
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 1).fill(color).frame(width: 3, height: 14)
            Text(title).fontWeight(.semibold).lineLimit(1)
            Text(detail).font(.caption).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 2)
            trailing
            Button(action: onClose) { Image(systemName: "xmark") }.help("Deselect · Esc")
        }
        .buttonStyle(.borderless)
    }
}

private struct SolveSummary: View {
    @ObservedObject var playback: PlaybackModel
    @Binding var requestedTemplate: SolveMethodTemplate?
    @State private var showsSetup: Bool?
    @State private var showsNotes = false

    private var unreviewed: Bool { playback.segments.isEmpty && playback.pendingSegment == nil }
    private var untagged: [SolveSegment] {
        playback.segments.filter { PlaybackModel.hasCases($0) && !$0.isSkipped && $0.caseSelection == nil }
    }
    /// Setup opens by itself only when it needs input: a new solve, or moves that need a scramble.
    private var setupNeeded: Bool {
        if unreviewed { return true }
        switch playback.replay?.status {
        case .derived?, .mismatch?: return true
        default: return false
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) { content }
    }

    @ViewBuilder private var content: some View {
        HStack(alignment: .firstTextBaseline) {
            if unreviewed {
                Text("Press M when inspection ends to mark each phase, or reconstruct the moves.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Text(seconds(playback.analyzedDuration))
                    .font(.system(size: 24, weight: .semibold, design: .rounded)).monospacedDigit()
            }
            Spacer()
            if let first = untagged.first {
                Button("\(untagged.count) untagged") { playback.selectSegment(first) }
                    .buttonStyle(.plain).font(.caption).foregroundStyle(.secondary)
                    .help("Tag the next phase's case (C)")
            }
            ReconstructionMenu(playback: playback)
        }
        if let replay = playback.replay, playback.reconstruction != nil, !playback.isReconstructingSelected {
            let badge = replay.status.badge
            HStack(spacing: 4) {
                if let first = playback.segments.first, let last = playback.segments.last {
                    let stats = MoveStats(timeline: replay, start: first.start, end: last.end)
                    Text("\(stats.turns) turns · \(String(format: "%.2f", stats.tps)) TPS ·")
                } else {
                    Text("\(replay.turnCount) turns ·")
                }
                StatusDot(color: badge.color)
                Text(badge.text)
            }
            .font(.caption).monospacedDigit().foregroundStyle(.secondary)
            .help(badge.help)
        }
        ReconstructionStatus(playback: playback, runner: playback.runner)
        if !unreviewed {
            VStack(spacing: 0) {
                ForEach(playback.segments) { segment in phaseRow(segment) }
                if let pending = playback.pendingSegment {
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 1).fill(pending.type.color.opacity(0.5)).frame(width: 3, height: 12)
                        Text(pending.type.shortTitle).italic()
                        Spacer()
                        Text("running").foregroundStyle(.secondary)
                    }
                    .font(.callout).padding(.vertical, 3)
                }
            }
        }
        if !playback.annotations.isEmpty || playback.pendingAnnotation != nil {
            eventSummary
        }
        DisclosureGroup("Method & scramble", isExpanded: Binding(
            get: { showsSetup ?? setupNeeded }, set: { showsSetup = $0 }
        )) {
            VStack(alignment: .leading, spacing: 6) {
                Picker("Method", selection: Binding(
                    get: { playback.phaseTemplate.id },
                    set: { id in
                        guard let template = SolveMethodTemplate.presets.first(where: { $0.id == id }),
                              template != playback.phaseTemplate else { return }
                        if unreviewed {
                            playback.updateMethodTemplate(template)
                        } else {
                            requestedTemplate = template
                        }
                    }
                )) {
                    ForEach(SolveMethodTemplate.presets) { template in Text(template.title).tag(template.id) }
                    if !SolveMethodTemplate.presets.contains(where: { $0.id == playback.phaseTemplate.id }) {
                        Text(playback.phaseTemplate.title).tag(playback.phaseTemplate.id)
                    }
                }
                .labelsHidden()
                .help(playback.phaseTemplate.phases.map(\.title).joined(separator: " → "))
                TextField("Scramble", text: Binding(
                    get: { playback.selectedSolve?.scramble ?? "" },
                    set: playback.updateScramble
                ), axis: .vertical)
                .lineLimit(1...3)
                .textFieldStyle(.roundedBorder)
                .font(.system(.callout, design: .monospaced))
            }
            .padding(.top, 4)
        }
        .font(.callout)
        if let notes = playback.reconstruction?.notes, !notes.isEmpty {
            DisclosureGroup("Model notes", isExpanded: $showsNotes) {
                Text(notes).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled).padding(.top, 4)
            }
            .font(.callout)
        }
    }

    private func phaseRow(_ segment: SolveSegment) -> some View {
        let caseName = segment.caseSelection.flatMap { CaseCatalog.find($0.caseID)?.shortName }
        let turns = playback.replay.map { MoveStats(timeline: $0, start: segment.start, end: segment.end).turns }
        return Button { playback.selectSegment(segment) } label: {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 1).fill(segment.type.color).frame(width: 3, height: 12)
                Text(segment.type.shortTitle).lineLimit(1).frame(minWidth: 40, alignment: .leading)
                if let caseName {
                    Text(caseName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 2)
                if segment.isSkipped {
                    Text("skipped").foregroundStyle(.secondary)
                } else {
                    if let turns, turns > 0 {
                        Text("\(turns)t").font(.caption).monospacedDigit().foregroundStyle(.tertiary)
                            .help("\(turns) turns")
                    }
                    Text(seconds(segment.duration)).monospacedDigit().frame(minWidth: 40, alignment: .trailing)
                }
            }
            .font(.callout)
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(segment.type.title)
    }

    private var eventSummary: some View {
        HStack(spacing: 10) {
            ForEach(AnnotationCategory.allCases, id: \.self) { category in
                let events = playback.annotations.filter { $0.category == category }
                if !events.isEmpty {
                    Button { playback.selectAnnotation(events[0]) } label: {
                        HStack(spacing: 3) {
                            StatusDot(color: category.color)
                            Text("\(events.count) \(category.title.lowercased())\(events.count == 1 || category == .other ? "" : "s")")
                            if category == .pause { Text("· \(seconds(playback.totalPauseTime))s").foregroundStyle(.secondary) }
                        }
                    }
                    .buttonStyle(.plain)
                    .help("Step through \(category.title.lowercased()) events with ‹ › in the event")
                }
            }
        }
        .font(.caption).monospacedDigit()
    }
}

private struct PhaseInspector: View {
    @ObservedObject var playback: PlaybackModel
    let segment: SolveSegment
    @State private var startText = ""
    @State private var endText = ""
    @State private var noteText = ""
    @State private var error: String?
    @State private var confirmsDelete = false
    @State private var showsTiming = false

    private var current: SolveSegment { playback.segments.first { $0.id == segment.id } ?? segment }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) { content }
            .onAppear(perform: resetFields)
            .onChange(of: current.start) { _, _ in resetFields() }
            .onChange(of: current.end) { _, _ in resetFields() }
            .onDisappear { if !current.isSkipped, noteText != current.caseLabel { apply() } }
            .confirmationDialog("Delete this phase and all later phases?", isPresented: $confirmsDelete) {
                Button("Delete Phases", role: .destructive) { playback.deleteSegment(segment) }
            }
    }

    @ViewBuilder private var content: some View {
        InspectorHeader(color: segment.type.color, title: segment.type.title,
                        detail: current.isSkipped ? "skipped" : seconds(current.duration) + "s", onClose: playback.clearSelection) {
            Button { playback.selectAdjacentSegment(-1) } label: { Image(systemName: "chevron.left") }.help("Previous phase · [")
            Button { playback.selectAdjacentSegment(1) } label: { Image(systemName: "chevron.right") }.help("Next phase · ]")
            Button { confirmsDelete = true } label: { Image(systemName: "trash") }.help("Delete this and later phases")
        }
        if current.isSkipped {
            Text("Skipped at \(PlaybackModel.timestamp(current.start)). Delete it to time this phase.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } else {
            PhaseMoves(playback: playback, segment: current)
        }
        if PlaybackModel.hasCases(segment) {
            Divider()
            CasePicker(phaseID: segment.type.id, selection: current.caseSelection,
                       focusRequest: playback.caseSearchRequest) { value in
                let wasUntagged = current.caseSelection == nil
                playback.setSegmentCase(id: segment.id, selection: value)
                // A fresh tag advances to the next untagged phase so a whole solve is fast to tag.
                if wasUntagged, value != nil, let next = playback.nextUntaggedSegment(after: segment.id) {
                    playback.selectSegment(next)
                }
            }
        }
        if !current.isSkipped {
            TextField("Note", text: $noteText, axis: .vertical)
                .lineLimit(1...3).textFieldStyle(.roundedBorder)
                .onSubmit(apply)
            DisclosureGroup(isExpanded: $showsTiming) {
                Grid(alignment: .leading, horizontalSpacing: 4, verticalSpacing: 4) {
                    edgeRow("Start", text: $startText, start: true)
                    edgeRow("End", text: $endText, start: false)
                }
                .controlSize(.small).padding(.top, 4)
            } label: {
                Text("Timing  \(PlaybackModel.timestamp(current.start))–\(PlaybackModel.timestamp(current.end))")
                    .monospacedDigit()
            }
            .font(.callout)
            .help("Drag the phase edges on the timeline, or set them here")
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
        }
    }

    private func edgeRow(_ label: String, text: Binding<String>, start: Bool) -> some View {
        GridRow {
            Text(label).font(.caption).foregroundStyle(.secondary)
            TextField(label, text: text).textFieldStyle(.roundedBorder).monospacedDigit()
                .frame(minWidth: 64).onSubmit(apply)
            Button { place(start) } label: { Image(systemName: "arrow.left.to.line") }
                .help("\(label) ← playhead")
            Button { step(start, -1) } label: { Image(systemName: "minus") }.help("\(label) − 1 frame")
            Button { step(start, 1) } label: { Image(systemName: "plus") }.help("\(label) + 1 frame")
        }
    }

    private func resetFields() {
        startText = String(format: "%.3f", current.start)
        endText = String(format: "%.3f", current.end)
        noteText = current.caseLabel
    }
    private func apply() {
        guard let start = Double(startText), let end = Double(endText),
              playback.updateSegment(current, start: start, end: end, caseLabel: noteText) else {
            error = "Keep boundaries inside the video and neighboring phases."; return
        }
        error = nil
    }
    private func place(_ start: Bool) {
        error = playback.placeSegmentEdgeAtPlayhead(id: segment.id, startEdge: start) ? nil : "Place the playhead inside a valid boundary range."
    }
    private func step(_ start: Bool, _ direction: Double) {
        Task {
            error = await playback.stepSegmentEdge(id: segment.id, startEdge: start, direction: direction)
                ? nil : "The boundary cannot move by a frame here."
        }
    }
}

private struct EventInspector: View {
    @ObservedObject var playback: PlaybackModel
    let annotation: VideoAnnotation
    @State private var edgeError: String?
    @State private var query = ""
    @State private var showsTiming = false
    @FocusState private var searchFocused: Bool

    private var current: VideoAnnotation { playback.annotations.first { $0.id == annotation.id } ?? annotation }
    private var note: Binding<String> {
        Binding(get: { current.note }, set: { playback.updateAnnotationNote(id: annotation.id, note: $0) })
    }
    private var detail: String {
        let phase = playback.phaseForAnnotation(current).map { "\($0.shortTitle) · " } ?? ""
        guard let end = current.timing.end else { return phase + PlaybackModel.timestamp(current.timing.start) }
        return "\(phase)\(seconds(end - current.timing.start))s"
    }
    /// The previous or next event of the same kind, for stepping through pauses one by one.
    private func neighbor(_ offset: Int) -> VideoAnnotation? {
        let same = playback.annotations.filter { $0.category == annotation.category }
        guard let index = same.firstIndex(where: { $0.id == annotation.id }), same.indices.contains(index + offset) else { return nil }
        return same[index + offset]
    }
    private var suggestions: [IssueTag] {
        IssueTag.matching(query, event: annotation.category, phase: playback.phaseForAnnotation(annotation))
            .filter { !current.tagIDs.contains($0.id) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) { content }
    }

    @ViewBuilder private var content: some View {
        InspectorHeader(color: annotation.category.color, title: annotation.category.title,
                        detail: detail, onClose: playback.clearSelection) {
            Button { neighbor(-1).map { playback.selectAnnotation($0) } } label: { Image(systemName: "chevron.left") }
                .disabled(neighbor(-1) == nil).help("Previous \(annotation.category.title.lowercased())")
            Button { neighbor(1).map { playback.selectAnnotation($0) } } label: { Image(systemName: "chevron.right") }
                .disabled(neighbor(1) == nil).help("Next \(annotation.category.title.lowercased())")
            Button { playback.deleteAnnotation(annotation) } label: { Image(systemName: "trash") }.help("Delete event · ⌫")
        }
        TextField("Note", text: note, axis: .vertical)
            .lineLimit(1...4).textFieldStyle(.roundedBorder)
        if !current.tagIDs.isEmpty {
            FlowTags(ids: current.tagIDs) { playback.toggleAnnotationTag(id: annotation.id, tagID: $0) }
        }
        TextField("Add issue tag", text: $query)
            .textFieldStyle(.roundedBorder).focused($searchFocused)
            .onSubmit {
                if let first = suggestions.first { playback.toggleAnnotationTag(id: annotation.id, tagID: first.id); query = "" }
            }
            .onExitCommand { searchFocused = false }
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(suggestions.prefix(query.isEmpty ? (searchFocused ? 8 : 0) : 30).enumerated()), id: \.element.id) { index, tag in
                Button { playback.toggleAnnotationTag(id: annotation.id, tagID: tag.id) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "plus").font(.caption2).foregroundStyle(.secondary)
                        Text(tag.name).lineLimit(1)
                        Spacer(minLength: 0)
                        if index == 0 && searchFocused && !query.isEmpty { Text("⏎").foregroundStyle(.tertiary) }
                    }
                    .font(.callout).padding(.vertical, 3).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("\(tag.category)\(tag.description.isEmpty ? "" : " — \(tag.description)")")
            }
        }
        if let end = current.timing.end {
            DisclosureGroup(isExpanded: $showsTiming) {
                HStack(spacing: 4) {
                    Button("Start ← playhead") { placeEdge(start: true) }
                    Button("End ← playhead") { placeEdge(start: false) }
                }
                .controlSize(.small).disabled(!playback.isReady).padding(.top, 4)
            } label: {
                Text("Timing  \(PlaybackModel.timestamp(current.timing.start))–\(PlaybackModel.timestamp(end))").monospacedDigit()
            }
            .font(.callout)
            if let edgeError { Text(edgeError).font(.caption).foregroundStyle(.red) }
        }
    }

    private func placeEdge(start: Bool) {
        edgeError = playback.placeAnnotationEdgeAtPlayhead(id: annotation.id, startEdge: start)
            ? nil : "Step to a frame inside the valid range first."
    }
}

/// Selected tags as removable chips that wrap to the inspector width.
private struct FlowTags: View {
    let ids: [String]
    let remove: (String) -> Void

    var body: some View {
        FlowLayout(spacing: 4) {
            ForEach(ids, id: \.self) { id in
                Button { remove(id) } label: {
                    HStack(spacing: 3) {
                        Text(IssueTag.displayName(for: id)).lineLimit(1)
                        Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(.secondary)
                    }
                    .font(.caption)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Color.accentColor.opacity(0.18), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove \(IssueTag.displayName(for: id))")
            }
        }
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: min(maxX, width), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX { x = bounds.minX; y += rowHeight + spacing; rowHeight = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

// MARK: - Player and keyboard

struct PlayerView: NSViewRepresentable {
    let playback: PlaybackModel

    func makeCoordinator() -> Coordinator { Coordinator(playback: playback) }

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.black.cgColor
        view.controlsStyle = .none
        view.videoGravity = .resizeAspect
        view.player = playback.player
        context.coordinator.installKeyboardControls(for: view)
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        view.player = playback.player
    }

    static func dismantleNSView(_ view: AVPlayerView, coordinator: Coordinator) {
        coordinator.removeKeyboardControls()
    }

    @MainActor
    final class Coordinator {
        let playback: PlaybackModel
        private var keyMonitor: Any?

        init(playback: PlaybackModel) { self.playback = playback }

        func installKeyboardControls(for view: AVPlayerView) {
            // Handle review keys even when a button or speed picker has focus, but never in text fields or panels.
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak view] event in
                guard let self, let window = view?.window, window.isKeyWindow,
                      event.window === window, window.attachedSheet == nil,
                      NSApp.modalWindow == nil,
                      !(window.firstResponder is NSTextView) else { return event }
                let modifiers = event.modifierFlags.intersection([.shift, .control, .option, .command])
                let model = self.playback
                if model.isExtracting {
                    switch (event.keyCode, modifiers) {
                    case (34, []): if !event.isARepeat { model.markExtractionStart() }      // I
                    case (31, []): if !event.isARepeat { model.markExtractionEnd() }        // O
                    case (35, []): if !event.isARepeat { model.previewSelectedExtraction() } // P
                    case (36, []), (76, []): model.analyzeSelectedExtraction()               // Return
                    case (33, []): model.adjacentExtraction(-1)                              // [
                    case (30, []): model.adjacentExtraction(1)                               // ]
                    case (51, []), (117, []):                                                // ⌫ / ⌦
                        guard let solve = model.selectedExtraction else { return event }
                        model.deleteExtraction(solve)
                    case (53, []):                                                           // Esc
                        if model.pendingExtractionStart != nil { model.cancelExtractionStart() }
                        else if model.selectedExtractionID != nil { model.selectExtraction(nil) }
                        else { return event }
                    case (49, []): if !event.isARepeat { model.togglePlayback() }
                    case (123, []): model.stepFrame(by: -1)
                    case (124, []): model.stepFrame(by: 1)
                    case (123, .shift): model.seek(by: -1)
                    case (124, .shift): model.seek(by: 1)
                    case (123, .option): model.seek(by: -5)
                    case (124, .option): model.seek(by: 5)
                    default: return event
                    }
                    return nil
                }
                if (modifiers == .shift && event.keyCode == 45) || (modifiers.isEmpty && event.keyCode == 46) {
                    if !event.isARepeat { model.markNextSegmentBoundary() }   // ⇧N or M
                    return nil
                }
                if modifiers.isEmpty,
                   let characters = event.charactersIgnoringModifiers,
                   let number = Int(characters),
                   let category = AnnotationCategory(rawValue: number) {
                    if !event.isARepeat { model.addAnnotation(category) }
                    return nil
                }
                switch (event.keyCode, modifiers) {
                case (4, [.command, .shift]):
                    if !event.isARepeat { model.showsAnalysisOverlay.toggle() }
                case (49, []):
                    if !event.isARepeat { model.togglePlayback() }
                case (123, []): model.stepFrame(by: -1)
                case (124, []): model.stepFrame(by: 1)
                case (123, .shift): model.seek(by: -1)
                case (124, .shift): model.seek(by: 1)
                case (8, []): if !event.isARepeat { model.requestCaseSearch() }     // C
                case (9, []): if !event.isARepeat { model.showsCubeReplay.toggle() } // V
                case (43, []): model.seekMove(-1)                                   // ,
                case (47, []): model.seekMove(1)                                    // .
                case (27, []) where model.showsCubeReplay: model.zoomReplay(by: 1 / 1.25) // - zooms the 3D cube out
                case (24, []) where model.showsCubeReplay: model.zoomReplay(by: 1.25)     // =
                case (1, []): if !event.isARepeat { model.skipPendingPhase() }      // S
                case (37, []): if !event.isARepeat { model.toggleLoop() }           // L
                case (33, []): model.selectAdjacentSegment(-1)                      // [
                case (30, []): model.selectAdjacentSegment(1)                       // ]
                case (51, []), (117, []):                                           // ⌫ / ⌦
                    guard model.selectedAnnotation != nil else { return event }
                    model.deleteSelectedAnnotation()
                case (53, []):                                                      // Esc
                    if model.selectedAnnotationID != nil || model.selectedSegmentID != nil { model.clearSelection() }
                    else if model.loopRange != nil { model.toggleLoop() }
                    else if model.pendingAnnotation != nil { model.cancelPendingAnnotation() }
                    else { return event }
                default: return event
                }
                return nil
            }
        }

        func removeKeyboardControls() {
            if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
            keyMonitor = nil
        }
    }
}
