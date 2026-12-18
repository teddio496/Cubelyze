import AppKit
import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class PlaybackModel: ObservableObject {
    let player = AVPlayer()
    @Published private(set) var filename: String?
    @Published private(set) var position: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var videoAspectRatio: CGFloat = 16.0 / 9.0
    @Published private(set) var isPlaying = false
    @Published private(set) var isReady = false
    @Published private(set) var speed: Float = 1
    @Published private(set) var scrubPosition: Double?
    @Published private(set) var annotations: [VideoAnnotation] = []
    @Published var selectedAnnotationID: UUID?
    @Published private(set) var pendingAnnotation: PendingAnnotation?
    @Published var annotationMessage: String?
    @Published private(set) var segments: [SolveSegment] = []
    @Published var selectedSegmentID: UUID?
    @Published private(set) var pendingSegment: PendingSegment?
    @Published var segmentMessage: String?
    @Published var errorMessage: String?
    @Published private(set) var isSaving = false
    @Published private(set) var saveMessage: String?
    @Published private(set) var solves: [Solve] = []
    @Published private(set) var selectedSolveID: UUID?
    @Published private(set) var importMessage: String?
    @Published private(set) var isTrimming = false
    /// Incremented to ask the case picker to focus its search field (C key).
    @Published private(set) var caseSearchRequest = 0
    @Published private(set) var loopRange: ClosedRange<Double>?
    @Published var showsAnalysisOverlay: Bool =
        UserDefaults.standard.object(forKey: "ShowsAnalysisOverlay") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showsAnalysisOverlay, forKey: "ShowsAnalysisOverlay") }
    }
    /// Reconstruction of the open solve and its replay; set together.
    @Published private(set) var reconstruction: CubeReconstruction? {
        didSet { replay = reconstruction.map(ReplayTimeline.init) }
    }
    @Published private(set) var replay: ReplayTimeline?
    @Published private(set) var cubeFrame: CubeRegion?
    @Published var showsCubeReplay: Bool =
        UserDefaults.standard.object(forKey: "ShowsCubeReplay") as? Bool ?? false {
        didSet { UserDefaults.standard.set(showsCubeReplay, forKey: "ShowsCubeReplay") }
    }
    /// 3D replay zoom, 0.3× to 3×.
    @Published var replayZoom: Double = UserDefaults.standard.object(forKey: "ReplayZoom") as? Double ?? 1 {
        didSet { UserDefaults.standard.set(replayZoom, forKey: "ReplayZoom") }
    }
    func zoomReplay(by factor: Double) { replayZoom = min(3, max(0.3, replayZoom * factor)) }
    /// The phase that contains `time`, if any.
    func segmentAt(_ time: Double) -> SolveSegment? {
        segments.first { $0.start - 0.0005 <= time && time < $0.end - 0.0005 }
    }
    /// A face to show head-on in the 3D replay (U, F, R, L, B or D in the solver's grip); nil follows the video.
    @Published var replayFace: Character?
    let runner = ReconstructionRunner()
    /// Split mode: the selected solve range of the open recording.
    @Published var selectedExtractionID: UUID?
    @Published var extractionMessage: String?
    private var previewEnd: Double?
    private var videoLoadTask: Task<Void, Never>?
    private var restorePosition: Double?
    private var timelineUndoRecorded = false
    private var seekTarget: CMTime?
    private var isSeeking = false
    private var pendingSteps = 0
    private var isScrubbing = false
    private var playAfterSeek = false
    private var reachedEnd = false
    private var endObserver: NSObjectProtocol?
    private var terminationObserver: NSObjectProtocol?
    private var saveTask: Task<Void, Never>?
    private var videoURL: URL?
    private var scopedVideoURL: URL?
    private var lastTimelineEditSeek: TimeInterval = 0
    private let analysisStore: AnalysisStore
    private let trimStore = VideoTrimStore()

    func videoExists(for solve: Solve) -> Bool { analysisStore.videoExists(for: solve) }
    /// Solves for the library and statistics; recordings are only sources.
    var librarySolves: [Solve] { solves.filter { $0.isRecording != true } }
    var recordings: [Solve] { solves.filter { $0.isRecording == true } }
    var isExtracting: Bool { selectedSolve?.isRecording == true }
    func extractedSolves(of recordingID: UUID?) -> [Solve] {
        solves.filter { $0.sourceRecordingID == recordingID && $0.sourceRange != nil }
            .sorted { $0.sourceRange!.start < $1.sourceRange!.start }
    }
    var extractedSolves: [Solve] { extractedSolves(of: selectedSolveID) }
    var selectedExtraction: Solve? { extractedSolves.first { $0.id == selectedExtractionID } }
    var pendingExtractionStart: Double? { selectedSolve?.pendingExtractionStart }
    var selectedSolve: Solve? { solves.first { $0.id == selectedSolveID } }
    var phaseTemplate: SolveMethodTemplate { selectedSolve?.phaseTemplate ?? .standard }
    /// Cheap enough for every render; the original's presence is checked when an action runs.
    var canUndoTrim: Bool { !isTrimming && selectedSolve?.trimOrigin != nil }
    private func originalURL(of solve: Solve) -> URL? {
        solve.trimOrigin.map { analysisStore.resolveURL(path: $0.videoPath, bookmark: $0.videoBookmark) }
    }
    private func originalExists(_ solve: Solve) -> Bool {
        originalURL(of: solve).map { FileManager.default.fileExists(atPath: $0.path) } ?? false
    }
    var trimRange: (start: Double, end: Double)? {
        guard !isTrimming, isReady, duration > 0, let solve = selectedSolve,
              solve.trimmedAt == nil, solve.sourceRange == nil, solve.isRecording != true, pendingSegment == nil,
              phaseTemplate.isComplete(segments),
              let first = segments.first, let last = segments.last,
              first.start >= 0, last.end <= duration + 0.05,
              first.start > 0.05 || duration - last.end > 0.05,
              segments.allSatisfy({ $0.start.isFinite && $0.end.isFinite && $0.end >= $0.start }),
              zip(segments, segments.dropFirst()).allSatisfy({ abs($0.end - $1.start) < 0.05 }),
              !solves.contains(where: {
                  $0.id != solve.id &&
                  analysisStore.resolveVideoURL(for: $0).standardizedFileURL ==
                  analysisStore.resolveVideoURL(for: solve).standardizedFileURL
              })
        else { return nil }
        return (first.start, min(last.end, duration))
    }

    var completedSolveDurations: [Double] { librarySolves.compactMap(\.completedDuration) }

    func updateMethodTemplate(_ template: SolveMethodTemplate) {
        guard !isTrimming, template != phaseTemplate, !template.phases.isEmpty,
              let index = solves.firstIndex(where: { $0.id == selectedSolveID }) else { return }
        solves[index].methodTemplate = template
        segments = []
        pendingSegment = nil
        selectedSegmentID = nil
        segmentMessage = nil
        scheduleSave()
    }

    var segmentActionTitle: String {
        if let pending = pendingSegment {
            if let next = phaseTemplate.nextPhase(after: pending.type) {
                return "Finish \(pending.type.title) → \(next.title)"
            }
            return "Finish Solve"
        }
        return phaseTemplate.nextPhase(after: segments.last?.type).map { "Start \($0.title)" } ?? "Solve Complete"
    }

    var sequenceComplete: Bool { pendingSegment == nil && phaseTemplate.isComplete(segments) }

    func adjacentSolve(_ offset: Int) -> Solve? {
        let library = librarySolves
        guard let index = library.firstIndex(where: { $0.id == selectedSolveID }),
              library.indices.contains(index + offset) else { return nil }
        return library[index + offset]
    }
    func openAdjacentSolve(_ offset: Int) {
        if let solve = adjacentSolve(offset) { openSolve(solve) }
    }

    func thumbnailURL(for solve: Solve) -> URL { analysisStore.resolveVideoURL(for: solve) }

    private struct EditSnapshot {
        let solveID: UUID?
        let segments: [SolveSegment]
        let pendingSegment: PendingSegment?
        let annotations: [VideoAnnotation]
        let pendingAnnotation: PendingAnnotation?
    }
    private var editSnapshot: EditSnapshot {
        EditSnapshot(solveID: selectedSolveID, segments: segments, pendingSegment: pendingSegment,
                     annotations: annotations, pendingAnnotation: pendingAnnotation)
    }
    func recordUndo(_ name: String) {
        registerUndo(editSnapshot, name: name)
    }
    private func registerUndo(_ snapshot: EditSnapshot, name: String) {
        let manager = NSApp?.keyWindow?.undoManager
        manager?.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated {
                guard model.selectedSolveID == snapshot.solveID else { return }
                model.registerUndo(model.editSnapshot, name: name)
                model.segments = snapshot.segments
                model.pendingSegment = snapshot.pendingSegment
                model.annotations = snapshot.annotations
                model.pendingAnnotation = snapshot.pendingAnnotation
                model.clearSelection()
                model.scheduleSave()
            }
        }
        manager?.setActionName(name)
    }

    func updateScramble(_ value: String) {
        guard let index = solves.firstIndex(where: { $0.id == selectedSolveID }) else { return }
        solves[index].scramble = value.isEmpty ? nil : value
        scheduleSave()
        syncScrambleIntoReconstruction()
    }

    /// `maintenance: false` skips app-level cleanup, for tests with a temporary store.
    init(analysisStore: AnalysisStore = AnalysisStore(), maintenance: Bool = true) {
        self.analysisStore = analysisStore
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main
        ) { [weak self] notification in
            let item = notification.object as? AVPlayerItem
            Task { @MainActor [weak self] in
                guard let self, self.player.currentItem === item else { return }
                self.reachedEnd = true
                self.refresh()
            }
        }
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.saveNow()
            }
        }
        do { solves = try analysisStore.allSolves() }
        catch { errorMessage = "Could not load solve library: \(error.localizedDescription)" }
        if maintenance { trimStore.removeLegacyDeletionQueue() }
    }

    deinit {
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        if let terminationObserver { NotificationCenter.default.removeObserver(terminationObserver) }
        saveTask?.cancel()
        videoLoadTask?.cancel()
        scopedVideoURL?.stopAccessingSecurityScopedResource()
    }

    func chooseVideo() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.prompt = "Import"
        panel.begin { [weak self] response in
            guard response == .OK else { return }
            Task { @MainActor [weak self] in await self?.importVideos(panel.urls) }
        }
    }

    func importVideos(_ urls: [URL]) async {
        var added = 0
        var existing = 0
        var failed = 0
        var first: Solve?
        for url in urls where url.isFileURL {
            let file = url.standardizedFileURL
            if let match = solves.first(where: {
                $0.sourceRange == nil && analysisStore.resolveVideoURL(for: $0).standardizedFileURL == file
            }) {
                existing += 1
                if urls.count == 1 { first = match }
                continue
            }
            let accessed = file.startAccessingSecurityScopedResource()
            defer { if accessed { file.stopAccessingSecurityScopedResource() } }
            let recordedAt = await Self.recordingDate(for: file)
            let solve = Solve(videoPath: file.path,
                              videoBookmark: analysisStore.bookmark(for: file),
                              recordedAt: recordedAt)
            do {
                try analysisStore.save(solve)
                solves.append(solve)
                added += 1
                if first == nil { first = solve }
            } catch { failed += 1 }
        }
        solves.sort { $0.recordedAt > $1.recordedAt }
        if urls.count == 1, let first { openSolve(first) }
        else if added > 0, selectedSolveID != nil { showLibrary() }
        importMessage = "Imported \(added) video(s). \(existing) already in library. \(failed) failed."
    }

    static func recordingDate(for url: URL) async -> Date {
        let asset = AVURLAsset(url: url)
        if let item = try? await asset.load(.creationDate),
           let date = try? await item.load(.dateValue) { return date }
        let values = try? url.resourceValues(forKeys: [.creationDateKey])
        return values?.creationDate ?? Date()
    }

    func relinkVideo(for solve: Solve) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.prompt = "Relink"
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.setVideo(url, for: solve.id)
        }
    }

    private func setVideo(_ url: URL, for id: UUID) {
        guard !isTrimming else { return }
        if let solve = solves.first(where: { $0.id == id }), originalExists(solve) {
            importMessage = "Undo the trim before relinking this video."
            return
        }
        if selectedSolveID == id {
            saveTask?.cancel()
            saveNow()
        }
        guard let index = solves.firstIndex(where: { $0.id == id }) else { return }
        let file = url.standardizedFileURL
        let accessed = file.startAccessingSecurityScopedResource()
        defer { if accessed { file.stopAccessingSecurityScopedResource() } }
        let bookmark = analysisStore.bookmark(for: file)
        // A recording and the solves split from it share one file: relink them together.
        let sourceID = solves[index].sourceRecordingID ?? (solves[index].isRecording == true ? solves[index].id : nil)
        let related = solves.indices.filter {
            $0 == index || (sourceID != nil && (solves[$0].id == sourceID || solves[$0].sourceRecordingID == sourceID))
        }
        do {
            for member in related {
                var value = solves[member]
                value.videoPath = file.path
                value.videoBookmark = bookmark
                try analysisStore.save(value)
                solves[member] = value
            }
            if let selected = selectedSolve, related.contains(where: { solves[$0].id == selected.id }) { openSolve(selected) }
            importMessage = related.count > 1 ? "Video relinked for \(related.count) entries." : "Video relinked."
        } catch { saveMessage = "Could not relink video: \(error.localizedDescription)" }
    }

    func openSolve(_ solve: Solve) {
        guard !isTrimming else { return }
        let url = analysisStore.resolveVideoURL(for: solve)
        videoLoadTask?.cancel()
        previewEnd = nil
        selectedExtractionID = nil
        extractionMessage = nil
        saveTask?.cancel()
        saveNow()
        player.pause()
        scopedVideoURL?.stopAccessingSecurityScopedResource()
        NSApp?.keyWindow?.undoManager?.removeAllActions(withTarget: self)
        timelineUndoRecorded = false
        restorePosition = solve.lastPosition
        selectedSolveID = solve.id
        if url.startAccessingSecurityScopedResource() { scopedVideoURL = url } else { scopedVideoURL = nil }
        videoURL = FileManager.default.fileExists(atPath: url.path) ? url : nil
        filename = solve.filename
        annotations = solve.annotations
        selectedAnnotationID = nil
        pendingAnnotation = solve.pendingAnnotation
        annotationMessage = nil
        loopRange = nil
        segments = solve.segments
        selectedSegmentID = nil
        pendingSegment = solve.pendingSegment
        segmentMessage = nil
        reconstruction = solve.reconstruction
        cubeFrame = solve.cubeFrame
        position = 0
        duration = 0
        videoAspectRatio = 16.0 / 9.0
        isReady = false
        isPlaying = false
        errorMessage = videoURL == nil ? "The video is missing or was moved." : nil
        seekTarget = nil
        isSeeking = false
        pendingSteps = 0
        isScrubbing = false
        playAfterSeek = false
        scrubPosition = nil
        reachedEnd = false
        player.replaceCurrentItem(with: nil)
        if let videoURL, let range = solve.sourceRange {
            // A split solve plays its range as a standalone, zero-based video; nothing is copied.
            videoLoadTask = Task { [weak self] in
                do {
                    let clip = try await Self.clipAsset(source: videoURL, range: range)
                    guard !Task.isCancelled, let self, self.selectedSolveID == solve.id else { return }
                    self.player.replaceCurrentItem(with: AVPlayerItem(asset: clip))
                } catch {
                    guard !Task.isCancelled, let self, self.selectedSolveID == solve.id else { return }
                    self.errorMessage = "Could not open this solve: \(error.localizedDescription)"
                }
            }
        } else if let videoURL {
            player.replaceCurrentItem(with: AVPlayerItem(url: videoURL))
        }
        // Review opens paused; restore the saved playhead when the asset is ready.
    }

    /// Opens a solve with one phase selected and the playhead at its start.
    func openSolve(_ solve: Solve, focusing segmentID: UUID) {
        openSolve(solve)
        guard let segment = segments.first(where: { $0.id == segmentID }) else { return }
        restorePosition = segment.start
        selectSegment(segment, seek: false)
    }

    func showLibrary() {
        guard !isTrimming else { return }
        videoLoadTask?.cancel()
        previewEnd = nil
        saveTask?.cancel()
        saveNow()
        player.pause()
        player.replaceCurrentItem(with: nil)
        scopedVideoURL?.stopAccessingSecurityScopedResource()
        scopedVideoURL = nil
        videoURL = nil
        selectedSolveID = nil
        filename = nil
        loopRange = nil
        isReady = false
        isPlaying = false
    }

    func removeSolve(_ solve: Solve) {
        guard !isTrimming, solve.id != selectedSolveID else { return }
        do {
            try analysisStore.delete(solve)
            solves.removeAll { $0.id == solve.id }
            // The app-made trimmed copy belongs to the solve; the user's own video is kept.
            if solve.trimmedAt != nil {
                try? trimStore.discardTrimmedFile(at: URL(fileURLWithPath: solve.videoPath))
            }
            let split = extractedSolves(of: solve.id).count
            importMessage = solve.isRecording == true && split > 0
                ? "Removed the recording \(solve.displayName). Its \(split) solves stay in the library."
                : "Removed \(solve.displayName). Your video file was kept."
        } catch { importMessage = "Could not remove \(solve.displayName): \(error.localizedDescription)" }
    }

    func trimCompletedSolve() async {
        guard let range = trimRange, let original = selectedSolve, let source = videoURL else { return }
        saveTask?.cancel()
        saveNow()
        guard saveMessage == nil, let original = solves.first(where: { $0.id == original.id }) else { return }
        isTrimming = true
        player.pause()
        defer { isTrimming = false }
        var exportedURL: URL?
        do {
            let before = try trimStore.fingerprint(for: source)
            let export = try await trimStore.export(source: source, start: range.start, end: range.end)
            exportedURL = export.url
            let after = try trimStore.fingerprint(for: source)
            guard before.size == after.size, before.modified == after.modified,
                  before.fileNumber == after.fileNumber else { throw VideoTrimError.changedOriginal }
            var updated = original
            updated.videoPath = export.url.path
            updated.videoBookmark = nil
            updated.trimmedAt = Date()
            updated.lastPosition = max(0, min(export.duration, position - range.start))
            updated.segments = segments.map { segment in
                var shifted = segment
                shifted.start = max(0, segment.start - range.start)
                shifted.end = min(export.duration, segment.end - range.start)
                return shifted
            }
            updated.reconstruction = original.reconstruction?.shifted(by: -range.start)
            var affected: [VideoAnnotation] = []
            updated.annotations = annotations.compactMap { annotation -> VideoAnnotation? in
                let timing: AnnotationTiming
                switch annotation.timing {
                case .point(let time):
                    guard time >= range.start, time <= range.end else { affected.append(annotation); return nil }
                    timing = .point(min(export.duration, time - range.start))
                case .interval(let start, let end):
                    let clippedStart = max(start, range.start)
                    let clippedEnd = min(end, range.end)
                    if clippedStart != start || clippedEnd != end { affected.append(annotation) }
                    guard clippedEnd > clippedStart else { return nil }
                    let shiftedStart = max(0, clippedStart - range.start)
                    let shiftedEnd = min(export.duration, clippedEnd - range.start)
                    guard shiftedEnd > shiftedStart else { return nil }
                    timing = .interval(start: shiftedStart, end: shiftedEnd)
                }
                var shifted = annotation
                shifted.timing = timing
                return shifted
            }
            if let pending = pendingAnnotation {
                updated.pendingAnnotation = pending.start >= range.start && pending.start <= range.end
                    ? PendingAnnotation(category: pending.category, start: pending.start - range.start) : nil
            }
            updated.trimOrigin = TrimOrigin(videoPath: source.path, videoBookmark: original.videoBookmark,
                                            offset: range.start, annotations: affected)
            try analysisStore.save(updated)
            if let index = solves.firstIndex(where: { $0.id == original.id }) { solves[index] = updated }
            selectedSolveID = nil
            isTrimming = false
            openSolve(updated)
            saveMessage = "Video trimmed. The original is kept until you delete it."
        } catch {
            if let exportedURL { try? trimStore.discardTrimmedFile(at: exportedURL) }
            saveMessage = "Could not trim video: \(error.localizedDescription)"
        }
    }

    /// Restores the original video, shifting everything edited since the trim back
    /// into original-video time and bringing back annotations the trim removed.
    func undoTrim() {
        guard canUndoTrim, let id = selectedSolveID else { return }
        guard let solve = selectedSolve, originalExists(solve) else {
            saveMessage = "Could not undo trim: the original video is missing."
            return
        }
        saveTask?.cancel()
        saveNow()
        guard let current = solves.first(where: { $0.id == id }), let origin = current.trimOrigin else { return }
        let offset = origin.offset
        var restored = current
        restored.videoPath = origin.videoPath
        restored.videoBookmark = origin.videoBookmark
        restored.trimmedAt = nil
        restored.trimOrigin = nil
        restored.lastPosition = current.lastPosition.map { $0 + offset }
        restored.segments = current.segments.map { segment in
            var shifted = segment
            shifted.start += offset
            shifted.end += offset
            return shifted
        }
        restored.reconstruction = current.reconstruction?.shifted(by: offset)
        restored.annotations = current.annotations.map { annotation in
            var shifted = annotation
            switch annotation.timing {
            case .point(let time): shifted.timing = .point(time + offset)
            case .interval(let start, let end): shifted.timing = .interval(start: start + offset, end: end + offset)
            }
            return shifted
        }
        for original in origin.annotations {
            if let index = restored.annotations.firstIndex(where: { $0.id == original.id }) {
                restored.annotations[index].timing = original.timing
            } else {
                restored.annotations.append(original)
            }
        }
        restored.pendingSegment = current.pendingSegment.map { PendingSegment(type: $0.type, start: $0.start + offset) }
        restored.pendingAnnotation = current.pendingAnnotation.map {
            PendingAnnotation(category: $0.category, start: $0.start + offset)
        }
        do {
            try analysisStore.save(restored)
            if let index = solves.firstIndex(where: { $0.id == id }) { solves[index] = restored }
            selectedSolveID = nil
            openSolve(restored)
            try? trimStore.discardTrimmedFile(at: URL(fileURLWithPath: current.videoPath))
            saveMessage = "Trim undone. The original video is active again."
        } catch { saveMessage = "Could not undo trim: \(error.localizedDescription)" }
    }

    /// Moves the original of a trimmed solve to the Trash. After this, the trim is final.
    func deleteTrimOriginal() {
        guard canUndoTrim, let solve = selectedSolve, let url = originalURL(of: solve) else { return }
        guard FileManager.default.fileExists(atPath: url.path) else {
            finalizeTrim(of: solve.id, message: "The original video was already gone; the trim is now final.")
            return
        }
        let path = url.standardizedFileURL.path
        let shared = solves.contains { other in
            other.id != solve.id && (
                analysisStore.resolveVideoURL(for: other).standardizedFileURL.path == path ||
                originalURL(of: other)?.standardizedFileURL.path == path)
        }
        guard !shared else {
            saveMessage = "Another solve uses the original video, so it was kept."
            return
        }
        saveTask?.cancel()
        saveNow()
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        do {
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            finalizeTrim(of: solve.id, message: "Original video moved to the Trash.")
        } catch { saveMessage = "Could not delete the original: \(error.localizedDescription)" }
    }

    private func finalizeTrim(of id: UUID, message: String) {
        guard let index = solves.firstIndex(where: { $0.id == id }) else { return }
        var updated = solves[index]
        updated.trimOrigin = nil
        do {
            try analysisStore.save(updated)
            solves[index] = updated
            saveMessage = message
        } catch { saveMessage = "Could not save analysis: \(error.localizedDescription)" }
    }

    func togglePlayback() {
        guard isReady else { return }
        if isSeeking || isScrubbing {
            playAfterSeek.toggle()
            refresh()
            return
        }
        if player.rate != 0 {
            player.pause()
        } else {
            if reachedEnd {
                reachedEnd = false
                playAfterSeek = true
                seekTarget = .zero
                seekToTarget()
                refresh()
                return
            }
            player.play()
        }
        refresh()
    }

    func setSpeed(_ value: Float) {
        speed = value
        player.defaultRate = value
        if player.rate != 0 { player.rate = value }
        refresh()
    }

    func addAnnotation(_ category: AnnotationCategory) {
        guard isReady else { return }
        let time = player.currentTime().seconds
        guard time.isFinite else { return }
        let timing: AnnotationTiming
        if category.isInterval {
            if let pending = pendingAnnotation {
                guard pending.category == category, time > pending.start else {
                    annotationMessage = "Finish \(pending.category.title) after its start, or cancel it."
                    return
                }
                timing = .interval(start: pending.start, end: time)
                recordUndo("Add \(category.title)")
                pendingAnnotation = nil
            } else {
                pendingAnnotation = PendingAnnotation(category: category, start: max(0, time))
                annotationMessage = nil
                scheduleSave()
                return
            }
        } else {
            timing = .point(max(0, time))
        }
        if !category.isInterval { recordUndo("Add \(category.title)") }
        let annotation = VideoAnnotation(timing: timing, category: category)
        let index = annotations.firstIndex { $0.timing.start > timing.start } ?? annotations.endIndex
        annotations.insert(annotation, at: index)
        annotationMessage = nil
        selectedAnnotationID = annotation.id
        scheduleSave()
    }

    func cancelPendingAnnotation() {
        pendingAnnotation = nil
        annotationMessage = nil
        scheduleSave()
    }

    func deleteAnnotation(_ annotation: VideoAnnotation) {
        recordUndo("Delete Event")
        annotations.removeAll { $0.id == annotation.id }
        if selectedAnnotationID == annotation.id { selectedAnnotationID = nil }
        scheduleSave()
    }

    func selectAnnotation(_ annotation: VideoAnnotation, seek: Bool = true) {
        selectedAnnotationID = annotation.id
        selectedSegmentID = nil
        if seek { self.seek(to: annotation.timing.start) }
    }

    func updateAnnotationNote(id: UUID, note: String) {
        guard let index = annotations.firstIndex(where: { $0.id == id }) else { return }
        recordUndo("Edit Note")
        annotations[index].note = note
        scheduleSave()
    }

    func toggleAnnotationTag(id: UUID, tagID: String) {
        guard let index = annotations.firstIndex(where: { $0.id == id }) else { return }
        recordUndo("Change Tags")
        if annotations[index].tagIDs.contains(tagID) {
            annotations[index].tagIDs.removeAll { $0 == tagID }
        } else {
            annotations[index].tagIDs.append(tagID)
        }
        scheduleSave()
    }

    func phaseForAnnotation(_ annotation: VideoAnnotation) -> SolveSegmentType? {
        let time = annotation.timing.start
        return segments.first { $0.start <= time && time < $0.end }?.type
            ?? (pendingSegment.flatMap { $0.start <= time ? $0.type : nil })
    }

    @discardableResult
    func updateAnnotationInterval(id: UUID, start: Double, end: Double, commit: Bool) -> Bool {
        guard duration > 0, start.isFinite, end.isFinite,
              start >= 0, end <= duration, end - start >= 0.001,
              let index = annotations.firstIndex(where: { $0.id == id }),
              annotations[index].timing.end != nil else { return false }
        if !timelineUndoRecorded { recordUndo("Move Boundary"); timelineUndoRecorded = true }
        if commit { timelineUndoRecorded = false }
        if !commit { saveTask?.cancel() }
        annotations[index].timing = .interval(start: start, end: end)
        if commit {
            annotations.sort { $0.timing.start < $1.timing.start }
            scheduleSave()
        }
        return true
    }

    func placeAnnotationEdgeAtPlayhead(id: UUID, startEdge: Bool) -> Bool {
        guard isReady, let annotation = annotations.first(where: { $0.id == id }),
              let end = annotation.timing.end else { return false }
        let time = player.currentTime().seconds
        return updateAnnotationInterval(id: id,
                                        start: startEdge ? time : annotation.timing.start,
                                        end: startEdge ? end : time, commit: true)
    }

    func markNextSegmentBoundary() {
        guard isReady else { return }
        let time = player.currentTime().seconds
        guard time.isFinite else { return }
        guard let pending = pendingSegment else {
            guard let expected = phaseTemplate.nextPhase(after: segments.last?.type) else {
                segmentMessage = "The solve sequence is complete."
                return
            }
            recordUndo("Start Phase")
            pendingSegment = PendingSegment(type: expected, start: segments.last?.end ?? max(0, time))
            segmentMessage = nil
            scheduleSave()
            return
        }
        let next = phaseTemplate.nextPhase(after: pending.type)
        guard time > pending.start else {
            segmentMessage = "End time must be later than start time."
            return
        }
        recordUndo("Mark Phase Boundary")
        segments.append(SolveSegment(type: pending.type, start: pending.start, end: time, caseLabel: ""))
        pendingSegment = next.map { PendingSegment(type: $0, start: time) }
        if next == nil { clearSelection(); player.pause() }
        segmentMessage = nil
        scheduleSave()
    }

    /// Records the pending phase as skipped (zero length, tagged with the family's skip case)
    /// and starts the next phase at the same moment.
    func skipPendingPhase() {
        guard let pending = pendingSegment else {
            segmentMessage = "Start a phase before skipping one."
            return
        }
        recordUndo("Skip Phase")
        let skip = CaseCatalog.cases(for: pending.type.id).first { $0.group == "Skip" }
        segments.append(SolveSegment(type: pending.type, start: pending.start, end: pending.start, caseLabel: "",
                                     caseSelection: skip.map { SolveCaseSelection(caseID: $0.id) }))
        let next = phaseTemplate.nextPhase(after: pending.type)
        pendingSegment = next.map { PendingSegment(type: $0, start: pending.start) }
        if next == nil { clearSelection(); player.pause() }
        segmentMessage = nil
        scheduleSave()
    }

    func cancelPendingSegment() {
        pendingSegment = nil
        segmentMessage = nil
        scheduleSave()
    }

    func setSegmentCase(id: UUID, selection: SolveCaseSelection?) {
        guard let index = segments.firstIndex(where: { $0.id == id }) else { return }
        if let selection {
            guard CaseCatalog.cases(for: segments[index].type.id).contains(where: { $0.id == selection.caseID }),
                  selection.recognitionTurns.map({ (0..<4).contains($0) }) ?? true,
                  selection.slot.map({ ["FR", "FL", "BR", "BL"].contains($0) }) ?? true else { return }
        }
        guard segments[index].caseSelection != selection else { return }
        recordUndo("Change Cube Case")
        segments[index].caseSelection = selection
        scheduleSave()
    }

    /// The boundary that starts `segments[index]` (or ends the last segment when
    /// `index == segments.count`). Skipped phases on it move with it and stay zero-length.
    private func boundaryGroup(at index: Int) -> (left: Int?, right: Int?, skipped: Range<Int>) {
        var low = index, high = index
        while low > 0, segments[low - 1].isSkipped { low -= 1 }
        while high < segments.count, segments[high].isSkipped { high += 1 }
        return (low > 0 ? low - 1 : nil, high < segments.count ? high : nil, low..<high)
    }

    private func boundaryRange(at index: Int) -> ClosedRange<Double> {
        let group = boundaryGroup(at: index)
        let lower = group.left.map { segments[$0].start + 0.001 } ?? 0
        let upper = group.right.map { segments[$0].end - 0.001 } ?? duration
        return lower...max(lower, upper)
    }

    private func setBoundary(at index: Int, to time: Double) {
        let group = boundaryGroup(at: index)
        if let left = group.left { segments[left].end = time }
        for skipped in group.skipped { segments[skipped].start = time; segments[skipped].end = time }
        if let right = group.right { segments[right].start = time }
        else if let pending = pendingSegment { pendingSegment = PendingSegment(type: pending.type, start: time) }
    }

    /// Allowed times for the boundary before a phase, for drag clamping.
    func sharedBoundaryRange(before rightID: UUID) -> ClosedRange<Double>? {
        segments.firstIndex(where: { $0.id == rightID }).map(boundaryRange(at:))
    }

    func updateSegment(_ segment: SolveSegment, start: Double, end: Double, caseLabel: String) -> Bool {
        guard start.isFinite, end.isFinite, end > start, end <= duration,
              let index = segments.firstIndex(where: { $0.id == segment.id }), !segments[index].isSkipped,
              boundaryRange(at: index).lowerBound <= start,
              end <= boundaryRange(at: index + 1).upperBound else {
            return false
        }
        recordUndo("Edit Phase")
        setBoundary(at: index, to: start)
        setBoundary(at: index + 1, to: end)
        segments[index].caseLabel = caseLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        scheduleSave()
        return true
    }

    @discardableResult
    func moveSharedBoundary(before rightID: UUID, to time: Double, commit: Bool) -> Bool {
        guard time.isFinite,
              let index = segments.firstIndex(where: { $0.id == rightID }), index > 0,
              boundaryRange(at: index).contains(time) else { return false }
        if !timelineUndoRecorded { recordUndo("Move Boundary"); timelineUndoRecorded = true }
        if commit { timelineUndoRecorded = false }
        if !commit { saveTask?.cancel() }
        setBoundary(at: index, to: time)
        if commit { scheduleSave() }
        return true
    }

    func placeSegmentEdgeAtPlayhead(id: UUID, startEdge: Bool) -> Bool {
        guard isReady, let segment = segments.first(where: { $0.id == id }) else { return false }
        let time = player.currentTime().seconds
        return updateSegment(segment, start: startEdge ? time : segment.start,
                             end: startEdge ? segment.end : time, caseLabel: segment.caseLabel)
    }

    func stepSegmentEdge(id: UUID, startEdge: Bool, direction: Double) async -> Bool {
        guard isReady, let item = player.currentItem else { return false }
        let solveID = selectedSolveID
        guard let tracks = try? await item.asset.loadTracks(withMediaType: .video),
              let track = tracks.first, let rate = try? await track.load(.nominalFrameRate),
              rate > 0, selectedSolveID == solveID, player.currentItem === item,
              let segment = segments.first(where: { $0.id == id }) else { return false }
        let step = direction / Double(rate)
        return updateSegment(segment, start: segment.start + (startEdge ? step : 0),
                             end: segment.end + (startEdge ? 0 : step), caseLabel: segment.caseLabel)
    }

    func deleteSegment(_ segment: SolveSegment) {
        guard let index = segments.firstIndex(where: { $0.id == segment.id }) else { return }
        recordUndo("Delete Phases")
        let restart = segments[index].start
        segments.removeSubrange(index...)
        if selectedSegmentID == segment.id { selectedSegmentID = nil }
        pendingSegment = PendingSegment(type: segment.type, start: restart)
        segmentMessage = "Deleted \(segment.type.title) and later segments; mark \(segment.type.title) end again."
        scheduleSave()
    }

    nonisolated static func hasCases(_ segment: SolveSegment) -> Bool { !CaseCatalog.cases(for: segment.type.id).isEmpty }

    /// Focus case search for the selected phase, or for the taggable phase under the playhead.
    func requestCaseSearch() {
        if let segment = selectedSegment, Self.hasCases(segment) { caseSearchRequest += 1; return }
        let time = overlayTime
        guard let segment = segments.first(where: { $0.start <= time && time < $0.end && Self.hasCases($0) })
                ?? segments.first(where: { Self.hasCases($0) && $0.caseSelection == nil }) else { return }
        selectSegment(segment)
        caseSearchRequest += 1
    }

    func nextUntaggedSegment(after id: UUID) -> SolveSegment? {
        guard let index = segments.firstIndex(where: { $0.id == id }) else { return nil }
        return segments[(index + 1)...].first { $0.caseSelection == nil && Self.hasCases($0) }
    }

    func selectAdjacentSegment(_ offset: Int) {
        guard !segments.isEmpty else { return }
        let current = selectedSegmentID.flatMap { id in segments.firstIndex { $0.id == id } }
            ?? segments.firstIndex { $0.start <= overlayTime && overlayTime < $0.end }
            ?? (offset > 0 ? -1 : segments.count)
        selectSegment(segments[min(max(0, current + offset), segments.count - 1)])
    }

    func deleteSelectedAnnotation() {
        if let annotation = selectedAnnotation { deleteAnnotation(annotation) }
    }

    /// Loops the selected phase or event (or the phase under the playhead); toggles off when active.
    func toggleLoop() {
        guard isReady else { return }
        if loopRange != nil { loopRange = nil; return }
        let time = overlayTime
        let range: ClosedRange<Double>?
        if let segment = selectedSegment { range = segment.start...segment.end }
        else if let event = selectedAnnotation {
            range = max(0, event.timing.start - 0.5)...min(duration, (event.timing.end ?? event.timing.start) + 0.5)
        } else if let segment = segments.first(where: { $0.start <= time && time < $0.end }) {
            range = segment.start...segment.end
        } else { range = nil }
        guard let range, range.upperBound - range.lowerBound > 0.05 else {
            segmentMessage = "Select a phase or event to loop."
            return
        }
        loopRange = range
        seek(to: range.lowerBound)
        playAfterSeek = true
        refresh()
    }

    var selectedAnnotation: VideoAnnotation? {
        annotations.first { $0.id == selectedAnnotationID }
    }

    var selectedSegment: SolveSegment? {
        segments.first { $0.id == selectedSegmentID }
    }

    func selectSegment(_ segment: SolveSegment, seek: Bool = true) {
        selectedSegmentID = segment.id
        selectedAnnotationID = nil
        if seek { self.seek(to: segment.start) }
    }

    func seekForTimelineEdit(to seconds: Double, final: Bool = false) {
        guard isReady else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard final || now - lastTimelineEditSeek >= 0.06 else { return }
        lastTimelineEditSeek = now
        player.pause()
        playAfterSeek = false
        seek(to: seconds)
        playAfterSeek = false
    }

    func clearSelection() {
        selectedAnnotationID = nil
        selectedSegmentID = nil
    }

    var analyzedDuration: Double {
        guard let first = segments.first, let last = segments.last else { return 0 }
        return max(0, last.end - first.start)
    }

    var pauseAnnotations: [VideoAnnotation] { annotations.filter { $0.category == .pause } }
    var totalPauseTime: Double { pauseAnnotations.compactMap(\.timing.duration).reduce(0, +) }
    var longestPause: VideoAnnotation? { pauseAnnotations.max { ($0.timing.duration ?? 0) < ($1.timing.duration ?? 0) } }
    func eventCount(_ category: AnnotationCategory) -> Int { annotations.filter { $0.category == category }.count }

    var overlayTime: Double { scrubPosition ?? position }

    var overlaySegmentType: SolveSegmentType? {
        let time = overlayTime
        if let segment = segments.first(where: { $0.start <= time && time < $0.end }) {
            return segment.type
        }
        if let pendingSegment, pendingSegment.start <= time { return pendingSegment.type }
        return nil
    }

    var overlayIntervals: [VideoAnnotation] {
        let time = overlayTime
        return annotations.filter {
            guard let end = $0.timing.end else { return false }
            return $0.timing.start <= time && time < end
        }
    }

    var overlayPointEvents: [VideoAnnotation] {
        let time = overlayTime
        return annotations.filter {
            $0.timing.end == nil && abs($0.timing.start - time) <= 0.15
        }
    }

    func cancelPendingSave() { saveTask?.cancel() }

    func scheduleSave() {
        guard selectedSolveID != nil else { return }
        saveTask?.cancel()
        isSaving = true
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    func saveNow() {
        guard let id = selectedSolveID,
              let index = solves.firstIndex(where: { $0.id == id }) else { return }
        do {
            var solve = solves[index]
            solve.segments = segments
            solve.pendingSegment = pendingSegment
            solve.pendingAnnotation = pendingAnnotation
            solve.annotations = annotations
            if isReady, position.isFinite { solve.lastPosition = position }
            try analysisStore.save(solve)
            solves[index] = solve
            saveMessage = nil
            isSaving = false
        } catch {
            isSaving = false
            saveMessage = "Could not save analysis: \(error.localizedDescription)"
        }
    }

    func stepFrame(by count: Int) {
        guard isReady, let item = player.currentItem else { return }
        player.pause()
        playAfterSeek = false
        reachedEnd = false
        guard count > 0 ? item.canStepForward : item.canStepBackward else {
            errorMessage = "This video does not support stepping in that direction."
            refresh()
            return
        }
        if isSeeking {
            pendingSteps += count
        } else {
            item.step(byCount: count)
        }
        refresh()
    }

    func seek(by seconds: Double) {
        guard isReady else { return }
        let base = seekTarget?.seconds ?? player.currentTime().seconds
        seek(to: base + seconds)
    }

    func scrub(to seconds: Double) {
        guard isReady, duration > 0 else { return }
        if !isScrubbing {
            playAfterSeek = isPlaying
            isScrubbing = true
        }
        scrubPosition = min(duration, max(0, seconds))
        seek(to: seconds)
    }

    func endScrubbing(at seconds: Double) {
        scrub(to: seconds)
        isScrubbing = false
    }

    func seek(to seconds: Double) {
        guard isReady else { return }
        reachedEnd = false
        if !isSeeking && !isScrubbing { playAfterSeek = player.rate != 0 }
        player.pause()
        seekTarget = CMTime(seconds: min(duration, max(0, seconds)), preferredTimescale: 60_000)
        if !isSeeking { seekToTarget() }
        refresh()
    }

    private func seekToTarget() {
        guard let target = seekTarget, let item = player.currentItem else { return }
        isSeeking = true
        // Coalesce drag/key-repeat requests without continually cancelling frame decoding.
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            Task { @MainActor [weak self] in
                guard let self, self.player.currentItem === item else { return }
                if finished, self.seekTarget != target {
                    self.seekToTarget()
                    return
                }
                self.isSeeking = false
                self.seekTarget = nil
                if self.pendingSteps != 0 {
                    item.step(byCount: self.pendingSteps)
                    self.pendingSteps = 0
                }
                if !self.isScrubbing {
                    self.scrubPosition = nil
                    if self.playAfterSeek { self.player.play() }
                }
                self.refresh()
            }
        }
    }

    func refresh() {
        guard let item = player.currentItem else { return }
        isReady = item.status == .readyToPlay
        let size = item.presentationSize
        if size.width > 0, size.height > 0 {
            let ratio = size.width / size.height
            if abs(videoAspectRatio - ratio) > 0.001 { videoAspectRatio = ratio }
        }
        isPlaying = isSeeking || isScrubbing ? playAfterSeek : player.rate != 0
        let current = player.currentTime().seconds
        let total = item.duration.seconds
        position = current.isFinite ? max(0, current) : 0
        duration = total.isFinite ? max(0, total) : 0
        if let end = previewEnd, !isSeeking, !isScrubbing, position >= end {
            player.pause()
            previewEnd = nil
        }
        if let loop = loopRange, isReady, !isSeeking, !isScrubbing,
           reachedEnd || (player.rate != 0 && position >= loop.upperBound) {
            reachedEnd = false
            seek(to: loop.lowerBound)
            playAfterSeek = true
        }
        if isReady, duration > 0, let restore = restorePosition {
            restorePosition = nil
            seek(to: min(duration, max(0, restore)))
        }
        if item.status == .failed, errorMessage == nil {
            errorMessage = item.error?.localizedDescription ?? "This video could not be played."
        }
    }

    // MARK: - Splitting a long recording into solves

    /// A zero-based, copy-free view of one range of the source (also used for thumbnails).
    static func clipAsset(source: URL, range: RecordingRange) async throws -> AVMutableComposition {
        let asset = AVURLAsset(url: source)
        let total = try await asset.load(.duration).seconds
        guard range.isValid(duration: total + 0.001) else {
            throw NSError(domain: "Cubelyze", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "The recording no longer contains this solve's range."])
        }
        let composition = AVMutableComposition()
        let timeRange = CMTimeRange(start: CMTime(seconds: range.start, preferredTimescale: 60_000),
                                    duration: CMTime(seconds: min(range.duration, total - range.start), preferredTimescale: 60_000))
        let video = try await asset.loadTracks(withMediaType: .video)
        guard !video.isEmpty else {
            throw NSError(domain: "Cubelyze", code: 2, userInfo: [NSLocalizedDescriptionKey: "The recording has no video track."])
        }
        for track in video + (try await asset.loadTracks(withMediaType: .audio)) {
            guard let output = composition.addMutableTrack(withMediaType: track.mediaType,
                                                            preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
            try output.insertTimeRange(timeRange, of: track, at: .zero)
            if track.mediaType == .video { output.preferredTransform = try await track.load(.preferredTransform) }
        }
        return composition
    }

    func chooseRecording() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.prompt = "Split"
        panel.message = "Choose a long recording with several solves"
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor [weak self] in await self?.importRecording(url) }
        }
    }

    func importRecording(_ url: URL) async {
        let file = url.standardizedFileURL
        if let existing = recordings.first(where: { analysisStore.resolveVideoURL(for: $0).standardizedFileURL == file }) {
            openSolve(existing)
            return
        }
        let scoped = file.startAccessingSecurityScopedResource()
        defer { if scoped { file.stopAccessingSecurityScopedResource() } }
        var recording = Solve(videoPath: file.path, videoBookmark: analysisStore.bookmark(for: file),
                              recordedAt: await Self.recordingDate(for: file))
        recording.isRecording = true
        do {
            try analysisStore.save(recording)
            solves.append(recording)
            solves.sort { $0.recordedAt > $1.recordedAt }
            openSolve(recording)
        } catch { errorMessage = "Could not save recording: \(error.localizedDescription)" }
    }

    /// Turns a library video into a recording to split. An unreviewed entry is converted in place;
    /// one with analysis is kept and a separate recording entry is added for the same file.
    func splitIntoSolves(_ solve: Solve) {
        guard !isTrimming, solve.isRecording != true, solve.sourceRange == nil else { return }
        let untouched = solve.segments.isEmpty && solve.annotations.isEmpty && solve.pendingSegment == nil
            && solve.pendingAnnotation == nil && solve.trimmedAt == nil
        guard untouched, let index = solves.firstIndex(where: { $0.id == solve.id }) else {
            Task { await importRecording(analysisStore.resolveVideoURL(for: solve)) }
            return
        }
        if selectedSolveID == solve.id { saveTask?.cancel(); saveNow() }
        var recording = solves[index]
        recording.isRecording = true
        recording.lastPosition = nil
        do {
            try analysisStore.save(recording)
            solves[index] = recording
            openSolve(recording)
        } catch { importMessage = "Could not convert \(solve.displayName): \(error.localizedDescription)" }
    }

    /// From a split solve back to its recording, with that solve selected.
    func openSourceRecording(of solve: Solve) {
        guard let source = solves.first(where: { $0.id == solve.sourceRecordingID }) else { return }
        openSolve(source)
        if let range = solve.sourceRange {
            selectedExtractionID = solve.id
            restorePosition = range.start
        }
    }

    func markExtractionStart() {
        guard isExtracting, isReady, let index = solves.firstIndex(where: { $0.id == selectedSolveID }) else { return }
        let time = player.currentTime().seconds
        guard time.isFinite, time < duration else { return }
        if let inside = extractedSolves.firstIndex(where: { $0.sourceRange!.start <= time && time < $0.sourceRange!.end }) {
            extractionMessage = "That is inside solve \(inside + 1). Move past it to start another."
            return
        }
        let previous = solves[index].pendingExtractionStart
        solves[index].pendingExtractionStart = time
        registerPendingStartUndo(previous)
        extractionMessage = nil
        previewEnd = nil
        scheduleSave()
    }

    func cancelExtractionStart() {
        guard isExtracting, let index = solves.firstIndex(where: { $0.id == selectedSolveID }),
              let previous = solves[index].pendingExtractionStart else { return }
        solves[index].pendingExtractionStart = nil
        registerPendingStartUndo(previous)
        scheduleSave()
    }

    private func registerPendingStartUndo(_ previous: Double?) {
        let recordingID = selectedSolveID
        let manager = NSApp?.keyWindow?.undoManager
        manager?.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated {
                guard model.selectedSolveID == recordingID,
                      let index = model.solves.firstIndex(where: { $0.id == recordingID }) else { return }
                let current = model.solves[index].pendingExtractionStart
                model.solves[index].pendingExtractionStart = previous
                model.registerPendingStartUndo(current)
                model.scheduleSave()
            }
        }
        manager?.setActionName("Mark Start")
    }

    func markExtractionEnd() {
        guard isExtracting, isReady, let source = selectedSolve else { return }
        guard let start = pendingExtractionStart else {
            extractionMessage = "Press I where a solve starts, then O where it ends."
            return
        }
        let range = RecordingRange(start: start, end: player.currentTime().seconds)
        guard range.isValid(duration: duration, excluding: extractedSolves.compactMap(\.sourceRange)) else {
            extractionMessage = range.end <= range.start ? "The end must come after the start."
                : "A solve cannot overlap another one."
            return
        }
        var solve = Solve(videoPath: source.videoPath, videoBookmark: source.videoBookmark,
                          recordedAt: source.recordedAt.addingTimeInterval(start),
                          methodTemplate: extractedSolves.last { $0.sourceRange!.start < start }?.methodTemplate)
        solve.sourceRecordingID = source.id
        solve.sourceRange = range
        do {
            try analysisStore.save(solve)
            insert(solve)
            selectedExtractionID = solve.id
            registerExtractionUndo(solve, replacement: nil, name: "Mark Solve")
            if let index = solves.firstIndex(where: { $0.id == source.id }) { solves[index].pendingExtractionStart = nil }
            scheduleSave()
            let number = (extractedSolves.firstIndex { $0.id == solve.id } ?? 0) + 1
            extractionMessage = "Solve \(number) added (\(PlaybackModel.timestamp(range.duration))). Press I at the next start."
        } catch { extractionMessage = "Could not save solve: \(error.localizedDescription)" }
    }

    private func insert(_ solve: Solve) {
        solves.removeAll { $0.id == solve.id }
        solves.append(solve)
        solves.sort { $0.recordedAt > $1.recordedAt }
    }

    /// Undo swaps `current` (present now) for `replacement`; either may be nil.
    private func registerExtractionUndo(_ current: Solve?, replacement: Solve?, name: String) {
        let recordingID = selectedSolveID
        let manager = NSApp?.keyWindow?.undoManager
        manager?.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated {
                guard model.selectedSolveID == recordingID else { return }
                do {
                    if let replacement { try model.analysisStore.save(replacement) }
                    else if let current { try model.analysisStore.delete(current) }
                    if let current { model.solves.removeAll { $0.id == current.id } }
                    if let replacement { model.insert(replacement) }
                    model.selectedExtractionID = replacement?.id
                    model.registerExtractionUndo(replacement, replacement: current, name: name)
                    model.extractionMessage = nil
                } catch { model.extractionMessage = "Could not undo: \(error.localizedDescription)" }
            }
        }
        manager?.setActionName(name)
    }

    /// Latest local time used by a split solve's analysis; its range must keep covering it.
    private func analysisExtent(_ solve: Solve) -> Double? {
        let times = solve.segments.map(\.end) + solve.annotations.map { $0.timing.end ?? $0.timing.start }
            + [solve.pendingSegment?.start, solve.pendingAnnotation?.start].compactMap { $0 }
        return times.max()
    }

    @discardableResult
    func resizeExtraction(_ solve: Solve, start: Double, end: Double, commit: Bool = true) -> Bool {
        guard isExtracting, let index = solves.firstIndex(where: { $0.id == solve.id }),
              solves[index].sourceRecordingID == selectedSolveID, let original = solves[index].sourceRange else { return false }
        let range = RecordingRange(start: start, end: end)
        guard range.isValid(duration: duration, excluding: extractedSolves.filter { $0.id != solve.id }.compactMap(\.sourceRange))
        else { return false }
        // Analysis uses local time from the range start, so once it exists only the end may move,
        // and never before the last thing analyzed.
        if let extent = analysisExtent(solves[index]) {
            guard abs(start - original.start) < 0.0005, end - start >= extent else {
                extractionMessage = "This solve has analysis: only its end can move, and not before \(PlaybackModel.timestamp(original.start + extent))."
                return false
            }
        }
        guard commit else { return true }
        let before = solves[index]
        var updated = before
        updated.sourceRange = range
        if abs(start - original.start) >= 0.0005 { updated.lastPosition = nil }
        updated.recordedAt = (selectedSolve?.recordedAt ?? before.recordedAt).addingTimeInterval(start)
        do {
            try analysisStore.save(updated)
            insert(updated)
            registerExtractionUndo(updated, replacement: before, name: "Resize Solve")
            extractionMessage = nil
        } catch { extractionMessage = "Could not resize solve: \(error.localizedDescription)" }
        return true
    }

    func deleteExtraction(_ solve: Solve) {
        guard isExtracting, solve.sourceRecordingID == selectedSolveID,
              let current = solves.first(where: { $0.id == solve.id }) else { return }
        do {
            try analysisStore.delete(current)
            solves.removeAll { $0.id == current.id }
            registerExtractionUndo(nil, replacement: current, name: "Delete Solve")
            if selectedExtractionID == current.id { selectedExtractionID = nil }
            extractionMessage = "Solve deleted. ⌘Z restores it with its analysis."
        } catch { extractionMessage = "Could not delete solve: \(error.localizedDescription)" }
    }

    func selectExtraction(_ solve: Solve?, preview: Bool = false) {
        selectedExtractionID = solve?.id
        previewEnd = nil
        guard let range = solve?.sourceRange else { return }
        player.pause()
        playAfterSeek = false
        seek(to: range.start)
        if preview {
            previewEnd = range.end
            playAfterSeek = true
        }
        refresh()
    }

    /// Plays only the selected solve's range (P).
    func previewSelectedExtraction() {
        selectExtraction(selectedExtraction ?? extractedSolves.first { $0.sourceRange!.start <= position && position < $0.sourceRange!.end },
                         preview: true)
    }

    func adjacentExtraction(_ offset: Int) {
        let ranges = extractedSolves
        guard !ranges.isEmpty else { return }
        let current = ranges.firstIndex { $0.id == selectedExtractionID }
            ?? (offset > 0 ? (ranges.lastIndex { $0.sourceRange!.start <= position } ?? -1)
                           : (ranges.firstIndex { $0.sourceRange!.end >= position } ?? ranges.count))
        selectExtraction(ranges[min(ranges.count - 1, max(0, current + offset))])
    }

    func analyzeSelectedExtraction() {
        if let solve = selectedExtraction { openSolve(solve) }
    }

    static func timestamp(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "0:00.000" }
        let milliseconds = Int((max(0, seconds) * 1000).rounded())
        let value = milliseconds / 1000
        if value >= 3600 {
            return String(format: "%d:%02d:%02d.%03d", value / 3600, value / 60 % 60, value % 60, milliseconds % 1000)
        }
        return String(format: "%d:%02d.%03d", value / 60, value % 60, milliseconds % 1000)
    }
}

// MARK: - Reconstruction and 3D replay

extension PlaybackModel {
    /// Video time for the replay; reads the player directly while playing so the cube animates smoothly.
    var liveTime: Double {
        if isPlaying, scrubPosition == nil {
            let time = player.currentTime().seconds
            if time.isFinite { return time }
        }
        return overlayTime
    }

    var canReconstruct: Bool { isReady && !runner.isRunning && selectedSolve != nil && player.currentItem != nil }
    var isReconstructingSelected: Bool { runner.isRunning && runner.solveID == selectedSolveID }

    /// Phases, cases and events the reconstruction implies for the current method.
    var reconstructionAnalysis: ReconstructionAnalysis? {
        guard let reconstruction, let replay else { return nil }
        return ReconstructionAnalysis(reconstruction, timeline: replay, template: phaseTemplate)
    }

    /// True when applying would change phase timings or cases.
    var reconstructionDiffersFromPhases: Bool {
        guard let analysis = reconstructionAnalysis, !analysis.segments.isEmpty else { return false }
        guard analysis.segments.count == segments.count else { return true }
        return zip(analysis.segments, segments).contains { a, b in
            a.type.id != b.type.id || abs(a.start - b.start) > 0.02 || abs(a.end - b.end) > 0.02 || a.caseSelection != b.caseSelection
        }
    }

    func reconstruct() {
        guard canReconstruct, let solve = selectedSolve, let asset = player.currentItem?.asset else { return }
        let range: ClosedRange<Double>
        if let first = segments.first, let last = segments.last, last.end > first.start {
            range = max(0, first.start - 1.5)...min(duration, last.end + 1)
        } else {
            range = 0...duration
        }
        let id = solve.id
        let input = ReconstructionRunner.Input(
            solveID: id, asset: asset, duration: duration, range: range, crop: cubeFrame,
            scramble: solve.scramble, method: phaseTemplate, markedPhases: segments)
        runner.start(input) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let reconstruction):
                self.store(reconstruction, for: id, applyIfEmpty: true)
            case .failure(let error):
                if self.selectedSolveID == id, !(error is CancellationError) {
                    self.segmentMessage = "Reconstruction failed: \(error.localizedDescription)"
                }
            }
        }
    }

    /// Saves a reconstruction on its solve, whether or not that solve is still open.
    func store(_ value: CubeReconstruction?, for id: UUID, applyIfEmpty: Bool) {
        guard let index = solves.firstIndex(where: { $0.id == id }) else { return }
        if selectedSolveID == id { cancelPendingSave(); saveNow() }
        var solve = solves[index]
        solve.reconstruction = value
        if solve.cubeFrame == nil, let region = value?.cubeRegion { solve.cubeFrame = region }
        do {
            try analysisStore.save(solve)
            solves[index] = solve
        } catch { saveMessage = "Could not save reconstruction: \(error.localizedDescription)" }
        guard selectedSolveID == id else { return }
        reconstruction = solve.reconstruction
        cubeFrame = solve.cubeFrame
        guard let value else { return }
        let status = replay?.status
        segmentMessage = {
            switch status {
            case .verified: return "Reconstruction verified against the scramble."
            case .partial(let from): return "Partial reconstruction from \(Self.timestamp(from))."
            case .mismatch: return "Reconstruction does not solve the entered scramble. Review it before applying."
            default: return "Reconstruction ready (\(replay?.turnCount ?? 0) turns)."
            }
        }()
        if applyIfEmpty, segments.isEmpty, pendingSegment == nil, value.turns.isEmpty == false { applyReconstruction() }
        if !showsCubeReplay { showsCubeReplay = true }
    }

    /// Replaces phases and cases with the reconstruction's, and its generated events with fresh ones.
    func applyReconstruction() {
        guard let analysis = reconstructionAnalysis, !analysis.segments.isEmpty else {
            segmentMessage = "The reconstruction does not cover any phase of \(phaseTemplate.title) yet."
            return
        }
        recordUndo("Apply Reconstruction")
        segments = analysis.segments
        pendingSegment = analysis.pendingSegment
        let generated = { (annotation: VideoAnnotation) in
            annotation.note.hasPrefix(ReconstructionAnalysis.eventNote) || annotation.note.hasPrefix("Suggested by")
        }
        annotations = annotations.filter { !generated($0) } + analysis.events.filter { event in
            // Keep hand-marked events; skip generated ones that duplicate them.
            !annotations.contains { !generated($0) && $0.category == event.category && abs($0.timing.start - event.timing.start) < 0.3 }
        }
        annotations.sort { $0.timing.start < $1.timing.start }
        clearSelection()
        let proven = analysis.provenPhaseIDs.count
        segmentMessage = "Applied \(analysis.segments.count) phases (\(proven) from moves) and \(analysis.events.count) events."
        scheduleSave()
    }

    func clearReconstruction() {
        guard let id = selectedSolveID else { return }
        store(nil, for: id, applyIfEmpty: false)
        segmentMessage = "Reconstruction removed. Phases and events were kept."
    }

    func importReconstruction() {
        guard let id = selectedSolveID else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.message = "Choose a reconstruction (Cube Solve Replay v1 JSON or a Cubelyze export)"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            var value: CubeReconstruction
            if let native = try? JSONDecoder().decode(CubeReconstruction.self, from: data) {
                value = native
            } else {
                value = try CubeReconstruction.importReplayJSON(data)
            }
            if value.startScramble == nil, value.startFacelets == nil, let scramble = selectedSolve?.scramble, !scramble.isEmpty {
                value.startScramble = scramble
            }
            store(value, for: id, applyIfEmpty: true)
        } catch {
            segmentMessage = "Could not import: \(error.localizedDescription)"
        }
    }

    func exportReconstruction() {
        guard let reconstruction, let solve = selectedSolve else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = solve.displayName + " reconstruction.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try reconstruction.exportReplayJSON().write(to: url, options: .atomic) }
        catch { segmentMessage = "Could not export: \(error.localizedDescription)" }
    }

    /// Typing a scramble re-verifies the reconstruction against it (saved with the scramble).
    func syncScrambleIntoReconstruction() {
        guard var value = reconstruction, value.startFacelets == nil,
              let index = solves.firstIndex(where: { $0.id == selectedSolveID }) else { return }
        let scramble = solves[index].scramble
        guard value.startScramble != scramble else { return }
        value.startScramble = scramble
        solves[index].reconstruction = value
        reconstruction = value
    }

    func setCubeFrame(_ region: CubeRegion?, commit: Bool) {
        cubeFrame = region
        guard commit, let index = solves.firstIndex(where: { $0.id == selectedSolveID }) else { return }
        solves[index].cubeFrame = region
        scheduleSave()
    }

    /// Seeks to the start of the next (1) or previous (-1) reconstructed move.
    func seekMove(_ offset: Int) {
        guard let replay, !replay.steps.isEmpty else { return }
        // Step from a seek still in flight, so quick presses keep advancing.
        let time = seekTarget?.seconds ?? overlayTime
        if offset > 0 {
            if let step = replay.steps.first(where: { $0.start > time + 0.01 }) { seek(to: step.start) }
        } else if let step = replay.steps.last(where: { $0.start < time - 0.01 }) {
            seek(to: step.start)
        }
    }
}
