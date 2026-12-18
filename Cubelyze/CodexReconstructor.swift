import AppKit
import AVFoundation
import CoreText
import ImageIO
import UniformTypeIdentifiers

/// Runs a reconstruction through the user's own Codex install (`codex app-server`) and ChatGPT sign-in.
/// The model sees sampled frames and a cube simulator; nothing leaves the Mac except what Codex sends
/// to OpenAI on the user's plan.
@MainActor
final class ReconstructionRunner: ObservableObject {
    @Published private(set) var isRunning = false
    @Published private(set) var status: String?
    @Published private(set) var activity: [String] = []
    @Published private(set) var startedAt: Date?
    @Published private(set) var solveID: UUID?
    @Published var lastError: String?

    nonisolated static let model = "gpt-6.3-astra"
    nonisolated static let effort = "low"

    private var client: AppServerClient?
    private var task: Task<Void, Never>?
    private var threadID: String?
    private var turnID: String?

    struct Input {
        let solveID: UUID
        let asset: AVAsset
        let duration: Double
        let range: ClosedRange<Double>
        let crop: CubeRegion?
        let scramble: String?
        let method: SolveMethodTemplate
        let markedPhases: [SolveSegment]
    }

    func start(_ input: Input, completion: @escaping @MainActor (Result<CubeReconstruction, Error>) -> Void) {
        guard !isRunning else { return }
        isRunning = true
        lastError = nil
        activity = []
        startedAt = Date()
        solveID = input.solveID
        status = "Preparing frames…"
        task = Task { [weak self] in
            guard let self else { return }
            let result: Result<CubeReconstruction, Error>
            do { result = .success(try await self.run(input)) }
            catch { result = .failure(error) }
            self.client?.terminate()
            self.client = nil
            self.isRunning = false
            self.threadID = nil
            self.turnID = nil
            if case .failure(let error) = result, !(error is CancellationError) {
                self.lastError = error.localizedDescription
            }
            self.status = nil
            completion(result)
        }
    }

    func cancel() {
        guard isRunning else { return }
        status = "Stopping…"
        if let client, let threadID, let turnID {
            Task { _ = try? await client.request("turn/interrupt", ["threadId": threadID, "turnId": turnID]) }
        }
        task?.cancel()
        client?.terminate()
    }

    private func log(_ line: String) {
        activity.append(line)
        if activity.count > 200 { activity.removeFirst(activity.count - 200) }
    }

    // MARK: Run

    private func run(_ input: Input) async throws -> CubeReconstruction {
        let workspace = try ReconstructionWorkspace(solveID: input.solveID)
        status = "Extracting frames…"
        let frames = try await FrameExtractor.extract(asset: input.asset, range: input.range, crop: input.crop,
                                                      into: workspace.directory) { [weak self] done, total in
            Task { @MainActor in self?.status = "Extracting frames \(done)/\(total)…" }
        }
        try Task.checkCancellation()
        try workspace.writeTool()
        log("\(frames.frameCount) frames at \(frames.fps) fps, \(frames.sheets.count) overview and \(frames.details.count) detail sheets")

        status = "Starting Codex…"
        let executable = try CodexLocator.executable()
        let client = try AppServerClient(executable: executable, environment: CodexLocator.environment(),
                                         logURL: workspace.directory.appendingPathComponent("app-server.log"))
        self.client = client
        client.onNotification = { [weak self] method, params in
            Task { @MainActor in self?.handle(method, params) }
        }
        try client.start()
        _ = try await client.request("initialize", ["clientInfo": ["name": "cubelyze", "title": "Cubelyze", "version": "0.2.0"]])
        client.notify("initialized", [:])

        try await ensureSignedIn(client)
        try Task.checkCancellation()

        let models = try await client.request("model/list", ["includeHidden": true])
        let ids = (models["data"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
        guard ids.contains(Self.model) else {
            throw RunnerError("\(Self.model) is not available to this account. Available: \(ids.prefix(6).joined(separator: ", ")).")
        }

        status = "Astra is reconstructing…"
        let thread = try await client.request("thread/start", [
            "model": Self.model,
            "cwd": workspace.directory.path,
            "approvalPolicy": "never",
            "sandbox": "read-only",
            "ephemeral": true,
            "developerInstructions": ReconstructionPrompt.developerInstructions,
        ])
        guard let threadID = (thread["thread"] as? [String: Any])?["id"] as? String else { throw RunnerError("Codex did not start a thread.") }
        self.threadID = threadID

        let outcome = try await ReconstructionConversation.run(
            client: client, threadID: threadID, input: input, frames: frames, directory: workspace.directory
        ) { [weak self] turnID, attempt in
            Task { @MainActor in
                self?.turnID = turnID
                if attempt > 0 {
                    self?.status = "Fixing what the simulator rejected (check \(attempt) of \(ReconstructionConversation.maxChecks))…"
                    self?.log("Simulator check \(attempt): sent the failing spot back to Astra")
                }
            }
        }
        log("Answers: " + outcome.attempts.joined(separator: " → "))
        workspace.removeFrames()
        return outcome.reconstruction
    }

    private func ensureSignedIn(_ client: AppServerClient) async throws {
        let account = try await client.request("account/read", [:])
        if account["account"] is [String: Any] { return }
        status = "Sign in with ChatGPT in your browser…"
        client.watch("account/login/completed")
        let login = try await client.request("account/login/start", ["type": "chatgpt"])
        guard let url = (login["authUrl"] as? String).flatMap(URL.init(string:)) else { throw RunnerError("Codex did not return a sign-in link.") }
        NSWorkspace.shared.open(url)
        let result = try await client.next("account/login/completed")
        guard result["success"] as? Bool == true else {
            throw RunnerError((result["error"] as? String) ?? "ChatGPT sign-in did not complete.")
        }
    }

    private func handle(_ method: String, _ params: [String: Any]) {
        guard method == "item/started" || method == "item/completed",
              let item = params["item"] as? [String: Any], let type = item["type"] as? String else { return }
        switch (method, type) {
        case ("item/started", "commandExecution"):
            let command = (item["command"] as? String ?? "").replacingOccurrences(of: "/bin/zsh -lc ", with: "")
            log("$ " + command.trimmingCharacters(in: CharacterSet(charactersIn: "'\"")))
            status = "Astra is checking moves in the simulator…"
        case ("item/started", "imageView"):
            let name = URL(fileURLWithPath: item["path"] as? String ?? "").lastPathComponent
            log("viewed \(name)")
            status = "Astra is reading frames…"
        case ("item/completed", "agentMessage"):
            if (item["phase"] as? String) != "final_answer", let text = item["text"] as? String, !text.isEmpty { log(text) }
        default: break
        }
    }
}

struct RunnerError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

// MARK: - Locating Codex

enum CodexLocator {
    /// A Finder-launched app has a minimal PATH, so ask the login shell once.
    private static let shell: (path: String?, codex: String?) = {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-lc", "printf '%s\\n' \"$PATH\"; command -v codex"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return (nil, nil) }
        process.waitUntilExit()
        let lines = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .split(separator: "\n").map(String.init)
        return (lines.first, lines.dropFirst().first { $0.hasPrefix("/") })
    }()

    static func executable() throws -> URL {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = [UserDefaults.standard.string(forKey: "CodexPath"), shell.codex,
                          "\(home)/.local/bin/codex", "/opt/homebrew/bin/codex", "/usr/local/bin/codex",
                          "\(home)/.npm-global/bin/codex", "\(home)/.bun/bin/codex"].compactMap { $0 }
        guard let path = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw RunnerError("Codex CLI not found. Install it (see the README), sign in once with `codex`, then try again.")
        }
        return URL(fileURLWithPath: path)
    }

    static func environment() -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        if let path = shell.path, !path.isEmpty { environment["PATH"] = path }
        return environment
    }
}

// MARK: - JSON-RPC over stdio

/// Minimal `codex app-server` client: newline-delimited JSON-RPC on stdin/stdout.
final class AppServerClient: @unchecked Sendable {
    private let process = Process()
    private let stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
    private let lock = NSLock()
    private var nextID = 1
    private var buffer = Data()
    private var pending: [Int: CheckedContinuation<[String: Any], Error>] = [:]
    private var waiters: [String: [CheckedContinuation<[String: Any], Error>]] = [:]
    private var watched: Set<String> = []
    private var mailbox: [String: [String: Any]] = [:]
    private var log: FileHandle?
    private var finished = false
    var onNotification: (@Sendable (String, [String: Any]) -> Void)?

    init(executable: URL, environment: [String: String], logURL: URL) throws {
        process.executableURL = executable
        process.arguments = ["app-server"]
        process.environment = environment
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        log = try? FileHandle(forWritingTo: logURL)
    }

    func start() throws {
        stdout.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard let self else { return }
            if data.isEmpty { self.fail(RunnerError("Codex app-server stopped.")); handle.readabilityHandler = nil; return }
            self.receive(data)
        }
        stderr.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil } else { self?.write(log: data) }
        }
        process.terminationHandler = { [weak self] _ in self?.fail(RunnerError("Codex app-server exited.")) }
        try process.run()
    }

    func terminate() {
        fail(CancellationError())
        if process.isRunning { process.terminate() }
    }

    private func write(log data: Data) {
        lock.lock(); defer { lock.unlock() }
        log?.write(data)
    }

    private func send(_ message: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: message) else { return }
        write(log: Data("→ ".utf8) + data.prefix(4000) + Data("\n".utf8))
        stdin.fileHandleForWriting.write(data + Data("\n".utf8))
    }

    func request(_ method: String, _ params: [String: Any]) async throws -> [String: Any] {
        try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            if finished { lock.unlock(); continuation.resume(throwing: RunnerError("Codex app-server is not running.")); return }
            let id = nextID
            nextID += 1
            pending[id] = continuation
            lock.unlock()
            send(["id": id, "method": method, "params": params])
        }
    }

    func notify(_ method: String, _ params: [String: Any]) {
        send(["method": method, "params": params])
    }

    /// Keep the next `method` notification even if it arrives before anyone awaits it.
    func watch(_ method: String) {
        lock.lock(); watched.insert(method); lock.unlock()
    }

    func next(_ method: String) async throws -> [String: Any] {
        try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            if let params = mailbox.removeValue(forKey: method) { lock.unlock(); continuation.resume(returning: params); return }
            if finished { lock.unlock(); continuation.resume(throwing: CancellationError()); return }
            waiters[method, default: []].append(continuation)
            lock.unlock()
        }
    }

    private func receive(_ data: Data) {
        lock.lock()
        buffer.append(data)
        var lines: [Data] = []
        while let newline = buffer.firstIndex(of: 0x0A) {
            lines.append(buffer[buffer.startIndex..<newline])
            buffer.removeSubrange(buffer.startIndex...newline)
        }
        lock.unlock()
        for line in lines where !line.isEmpty {
            write(log: Data("← ".utf8) + line.prefix(4000) + Data("\n".utf8))
            guard let message = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { continue }
            dispatch(message)
        }
    }

    private func dispatch(_ message: [String: Any]) {
        let method = message["method"] as? String
        if let method, let id = message["id"] {
            // Server-initiated request (approvals etc.). The thread runs read-only with no approvals, so decline.
            send(["id": id, "error": ["code": -32601, "message": "Cubelyze does not handle \(method)"]])
            return
        }
        if let method {
            let params = message["params"] as? [String: Any] ?? [:]
            lock.lock()
            let waiting = waiters.removeValue(forKey: method) ?? []
            if waiting.isEmpty, watched.contains(method) { mailbox[method] = params }
            lock.unlock()
            waiting.forEach { $0.resume(returning: params) }
            onNotification?(method, params)
            return
        }
        guard let id = (message["id"] as? NSNumber)?.intValue else { return }
        lock.lock()
        let continuation = pending.removeValue(forKey: id)
        lock.unlock()
        if let error = message["error"] as? [String: Any] {
            continuation?.resume(throwing: RunnerError(error["message"] as? String ?? "Codex returned an error."))
        } else {
            continuation?.resume(returning: message["result"] as? [String: Any] ?? [:])
        }
    }

    private func fail(_ error: Error) {
        lock.lock()
        guard !finished else { lock.unlock(); return }
        finished = true
        let continuations = Array(pending.values) + waiters.values.flatMap { $0 }
        pending = [:]
        waiters = [:]
        lock.unlock()
        continuations.forEach { $0.resume(throwing: error) }
    }
}

// MARK: - Workspace and frames

struct ReconstructionWorkspace {
    let directory: URL

    init(solveID: UUID) throws {
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("Cubelyze/Reconstructions/\(solveID.uuidString)/\(stamp)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("frames"), withIntermediateDirectories: true)
    }

    /// `./cube` runs this app's own simulator, so the model checks hypotheses with the same rules as the replay.
    func writeTool() throws {
        let binary = Bundle.main.executablePath ?? CommandLine.arguments[0]
        let script = "#!/bin/sh\nexec '\(binary.replacingOccurrences(of: "'", with: "'\\''"))' cube \"$@\"\n"
        let url = directory.appendingPathComponent("cube")
        try script.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    func removeFrames() {
        try? FileManager.default.removeItem(at: directory.appendingPathComponent("frames"))
        try? FileManager.default.removeItem(at: directory.appendingPathComponent("sheets"))
    }
}

struct ExtractedFrames {
    struct DetailSheet { let url: URL; let start: Double; let end: Double }
    let fps: Double
    let frameCount: Int
    let range: ClosedRange<Double>
    /// One uncropped frame per second.
    let sheets: [URL]
    /// Every frame, cropped around the cube, 16 to a sheet.
    let details: [DetailSheet]
    /// The files in frames/ are cropped (a region was known before the run).
    let cropped: Bool
    /// Where the detail sheets are cropped: the known region, or one found from motion.
    let region: CubeRegion?
}

enum FrameExtractor {
    static func name(_ seconds: Double) -> String { String(format: "t%06d.jpg", Int((seconds * 1000).rounded())) }
    static let detailCell = 256
    static let detailPerSheet = 16

    /// `fps` defaults to 10, fewer for long clips; `maxSide` caps each frame's longer side in pixels.
    static func extract(asset: AVAsset, range: ClosedRange<Double>, crop: CubeRegion?, into directory: URL,
                        fps requestedFPS: Double? = nil, maxSide: Int = 640,
                        progress: @escaping @Sendable (Int, Int) -> Void) async throws -> ExtractedFrames {
        let duration = range.upperBound - range.lowerBound
        let fps = requestedFPS ?? min(10, max(2, 900 / max(1, duration)))
        let times = stride(from: range.lowerBound, through: range.upperBound, by: 1 / fps).map { $0 }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 60)
        let framesURL = directory.appendingPathComponent("frames")
        var overview: [(Double, CGImage)] = []
        var motion = MotionMap()
        for (index, time) in times.enumerated() {
            try Task.checkCancellation()
            let image = try await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image
            if crop == nil { motion.add(image) }
            let output = cropped(image, to: crop).scaled(maxSide: maxSide)
            try write(output, to: framesURL.appendingPathComponent(name(time)))
            // About one overview cell per second, whatever the frame rate.
            if overview.last.map({ time - $0.0 >= 0.999 }) ?? true { overview.append((time, output.scaled(maxSide: 320))) }
            if index % 10 == 0 { progress(index, times.count * 2) }
        }
        let sheetsURL = directory.appendingPathComponent("sheets")
        try FileManager.default.createDirectory(at: sheetsURL, withIntermediateDirectories: true)
        var sheets: [URL] = []
        for (number, chunk) in stride(from: 0, to: overview.count, by: 12).map({ Array(overview[$0..<min($0 + 12, overview.count)]) }).enumerated() {
            let url = sheetsURL.appendingPathComponent(String(format: "overview-%02d.jpg", number + 1))
            try write(contactSheet(chunk), to: url)
            sheets.append(url)
        }

        // Second pass from the source video, so the crop keeps full detail.
        let region = crop ?? motion.region()
        var details: [ExtractedFrames.DetailSheet] = []
        var cells: [(Double, CGImage)] = []
        func flush() throws {
            guard let first = cells.first, let last = cells.last else { return }
            let url = sheetsURL.appendingPathComponent(String(format: "detail-%02d.jpg", details.count + 1))
            try write(contactSheet(cells), to: url)
            details.append(.init(url: url, start: first.0, end: last.0))
            cells = []
        }
        for (index, time) in times.enumerated() {
            try Task.checkCancellation()
            let image = try await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image
            cells.append((time, cropped(image, to: region).scaled(maxSide: detailCell)))
            if cells.count == detailPerSheet { try flush() }
            if index % 10 == 0 { progress(times.count + index, times.count * 2) }
        }
        try flush()
        return ExtractedFrames(fps: fps, frameCount: times.count, range: range, sheets: sheets, details: details,
                               cropped: crop != nil, region: region)
    }

    /// Where things move across the clip: the cube and the hands turning it.
    struct MotionMap {
        static let width = 96
        private var height = 0
        private var previous: [UInt8]?
        private var energy: [Double] = []

        mutating func add(_ image: CGImage) {
            height = max(1, Int((Double(Self.width) * Double(image.height) / Double(max(1, image.width))).rounded()))
            var pixels = [UInt8](repeating: 0, count: Self.width * height)
            let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
                guard let context = CGContext(data: buffer.baseAddress, width: Self.width, height: height, bitsPerComponent: 8,
                                              bytesPerRow: Self.width, space: CGColorSpaceCreateDeviceGray(),
                                              bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
                context.interpolationQuality = .low
                context.draw(image, in: CGRect(x: 0, y: 0, width: Self.width, height: height))
                return true
            }
            guard drawn else { return }
            if let previous, previous.count == pixels.count {
                if energy.count != pixels.count { energy = [Double](repeating: 0, count: pixels.count) }
                for index in pixels.indices {
                    let change = abs(Int(pixels[index]) - Int(previous[index]))
                    if change > 12 { energy[index] += Double(change) }   // ignore sensor noise
                }
            }
            previous = pixels
        }

        /// The smallest square holding `share` of all motion, placed where motion is densest, grown by
        /// `margin`, as a cube region (see `cropped`). Hands move around the cube, so the densest square is on it.
        func region(share: Double = 0.5, margin: Double = 1.25) -> CubeRegion? {
            let width = Self.width
            let total = energy.reduce(0, +)
            guard total > 0, height > 0 else { return nil }
            // Summed-area table: sum over [x0, x1) × [y0, y1) in O(1).
            var table = [Double](repeating: 0, count: (width + 1) * (height + 1))
            for y in 0..<height {
                var row = 0.0
                for x in 0..<width {
                    row += energy[y * width + x]
                    table[(y + 1) * (width + 1) + x + 1] = table[y * (width + 1) + x + 1] + row
                }
            }
            func sum(_ x: Int, _ y: Int, _ side: Int) -> Double {
                let w = width + 1
                return table[(y + side) * w + x + side] - table[y * w + x + side] - table[(y + side) * w + x] + table[y * w + x]
            }
            let limit = min(width, height)
            for side in max(4, limit / 5)...limit {
                var best: (value: Double, x: Int, y: Int) = (0, 0, 0)
                for y in 0...(height - side) {
                    for x in 0...(width - side) {
                        let value = sum(x, y, side)
                        if value > best.value { best = (value, x, y) }
                    }
                }
                if best.value >= total * share {
                    let grown = min(Double(limit), Double(side) * margin)
                    let cx = Double(best.x) + Double(side) / 2, cy = Double(best.y) + Double(side) / 2
                    return CubeRegion(x: cx / Double(width), y: cy / Double(height), size: grown / Double(height) / 1.3)
                }
            }
            return nil
        }
    }

    private static func cropped(_ image: CGImage, to region: CubeRegion?) -> CGImage {
        guard let region else { return image }
        let width = Double(image.width), height = Double(image.height)
        let side = min(min(width, height), region.size * height * 1.3)
        let x = min(max(0, region.x * width - side / 2), width - side)
        let y = min(max(0, region.y * height - side / 2), height - side)
        return image.cropping(to: CGRect(x: x, y: y, width: side, height: side).integral) ?? image
    }

    private static func write(_ image: CGImage, to url: URL) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw RunnerError("Could not write \(url.lastPathComponent).")
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw RunnerError("Could not write \(url.lastPathComponent).") }
    }

    /// 4×3 grid of frames with their timestamps, for a whole-solve overview.
    private static func contactSheet(_ frames: [(Double, CGImage)]) throws -> CGImage {
        let cellWidth = min(320, frames.map(\.1.width).max() ?? 320)
        let cellHeight = frames.map { $0.1.height * cellWidth / max(1, $0.1.width) }.max() ?? 240
        let columns = 4, rows = Int(ceil(Double(frames.count) / 4))
        guard let context = CGContext(data: nil, width: cellWidth * columns, height: cellHeight * rows, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw RunnerError("Could not draw frames.") }
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, max(10, CGFloat(cellWidth) * 22 / 320), nil)
        for (index, (time, image)) in frames.enumerated() {
            let column = index % columns, row = index / columns
            let origin = CGPoint(x: column * cellWidth, y: (rows - 1 - row) * cellHeight)
            let height = image.height * cellWidth / max(1, image.width)
            context.draw(image, in: CGRect(x: origin.x, y: origin.y + CGFloat(cellHeight - height), width: CGFloat(cellWidth), height: CGFloat(height)))
            let label = NSAttributedString(string: " \(Int((time * 1000).rounded())) ms ", attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 1, green: 0.9, blue: 0.1, alpha: 1),
            ])
            let line = CTLineCreateWithAttributedString(label)
            context.setFillColor(CGColor(gray: 0, alpha: 0.7))
            context.fill(CGRect(x: origin.x, y: origin.y + CGFloat(cellHeight) - 28, width: CTLineGetTypographicBounds(line, nil, nil, nil), height: 28))
            context.textPosition = CGPoint(x: origin.x, y: origin.y + CGFloat(cellHeight) - 22)
            CTLineDraw(line, context)
        }
        guard let image = context.makeImage() else { throw RunnerError("Could not draw frames.") }
        return image
    }
}

private extension CGImage {
    func scaled(maxSide: Int) -> CGImage {
        let scale = Double(maxSide) / Double(max(width, height))
        guard scale < 1 else { return self }
        let size = CGSize(width: (Double(width) * scale).rounded(), height: (Double(height) * scale).rounded())
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return self }
        context.interpolationQuality = .high
        context.draw(self, in: CGRect(origin: .zero, size: size))
        return context.makeImage() ?? self
    }
}

// MARK: - Prompt and result

enum ReconstructionPrompt {
    static let developerInstructions = """
    You reconstruct Rubik's Cube (3×3) speedsolves from video frames for Cubelyze, a local app for cubers.
    The frames you need are attached; the working directory also holds full frames and a cube simulator.
    Use the shell only to run ./cube. Never modify files. Work only from the footage and the simulator:
    report what you could not resolve rather than inventing moves.
    """

    static func task(_ input: ReconstructionRunner.Input, frames: ExtractedFrames) -> String {
        let ms = { (seconds: Double) in Int((seconds * 1000).rounded()) }
        var known: [String] = []
        if let scramble = input.scramble, !scramble.isEmpty {
            known.append("Scramble (applied with white up, green front, before inspection): \(scramble)")
        }
        if !input.markedPhases.isEmpty {
            known.append("The solver marked these phase ends by hand: "
                         + input.markedPhases.map { "\($0.type.id) ends \(ms($0.end)) ms" }.joined(separator: ", "))
        }
        known.append("Method: \(input.method.title) (phases \(input.method.phases.map(\.id).joined(separator: ", "))).")
        return """
        Reconstruct the solve in this video as timestamped moves.

        Images (times are milliseconds from the start of this solve's video; every cell is labelled with its time):
        - Attached first: \(min(6, frames.sheets.count)) overview sheets, one uncropped frame per second, to see the whole solve and how the cube is held.
        - Attached next: \(frames.details.count) detail sheets with every frame at \(String(format: "%.1f", frames.fps)) fps\(frames.region != nil ? ", cropped around the cube" : ""), \(FrameExtractor.detailPerSheet) per sheet, read left to right then top to bottom. \(detailRanges(frames)). Read the moves from these.
        - frames/tNNNNNN.jpg: the same frames uncropped at 640 px (t012300.jpg = 12300 ms), only to zoom into a moment the sheets leave unclear.
        - ./cube: simulator. Run `./cube help`. Useful: `./cube before --up yellow --front orange "R U R' U R U2 R'"` shows the state before a candidate ending; `./cube check --scramble "…" "…"` verifies a full solution.

        Known:
        \(known.map { "- " + $0 }.joined(separator: "\n"))

        Method:
        1. Find when the solve starts (first turn after inspection) and ends (cube solved, hands stop).
        2. Note how the cube is held at the end (up and front center colors).
        3. Go through every detail sheet in order and write down each turn as you see it happen: which face, which direction, how far. Don't skip a stretch because it is hard; that is where solves go wrong. Where the scramble is known, track the cube forward with `./cube after --scramble "…" "moves so far"` and compare with the stickers in the frames; recognize the last-layer algorithms and confirm them with ./cube before against earlier frames. Finish with ./cube check.
        4. Write moves in the solver's grip at that moment. Record whole-cube rotations (x, y, z) as their own moves when the solver regrips the whole cube. Each move gets its start and end time.
        5. Mark moves you inferred without seeing them as "inferred". Where you cannot determine the moves, leave that time span out of turns and list it in unresolved with a reason. Partial answers are useful: a verified ending beats a guessed solve.
        6. In phases, give the end time of each phase you could see finish (ids from the method above) and the case name when you recognize it (e.g. "T perm", "Sune", "OLL 45").
        7. In events, list regrips (the solver repositions hands without turning) and other notable moments; tagIds may use these ids: \(IssueTag.builtIn.map(\.id).joined(separator: ", ")).
        8. cubeRegion: where the cube usually is in the full video frame (center x, y as fractions of width/height; size as a fraction of frame height)\(frames.cropped ? ", or null since frames are cropped" : "").
        9. poses: how the cube is angled toward the camera, about one keyframe per second and wherever it changes clearly, judged from the overview sheets. Angles in degrees, applied as roll, then tilt, then turn, to the cube held in its grip at that moment (up face up, front face toward the camera): tiltDeg tips the top toward the camera (about 60 when the camera looks down on the top face), turnDeg is positive when the front face turns toward the camera's right (so a negative value shows more of the right face), rollDeg is counterclockwise as the camera sees it. Rough angles are fine.

        Answer with JSON matching the output schema only.
        """
    }

    static func detailRanges(_ frames: ExtractedFrames) -> String {
        let ms = { (seconds: Double) in Int((seconds * 1000).rounded()) }
        return "Sheet times: " + frames.details.enumerated()
            .map { "\($0.offset + 1): \(ms($0.element.start))–\(ms($0.element.end))" }.joined(separator: ", ")
    }

    static let phaseIDs = ["cross", "xcross", "f2l.1", "f2l.2", "f2l.3", "f2l.4", "oll", "oll.1", "oll.2", "pll", "pll.1", "pll.2"]

    static var outputSchema: [String: Any] {
        let colors = CubeColor.allCases.map(\.name)
        let nullableString: [String: Any] = ["type": ["string", "null"]]
        func object(_ properties: [String: Any]) -> [String: Any] {
            ["type": "object", "additionalProperties": false, "required": Array(properties.keys).sorted(), "properties": properties]
        }
        let orientation = object(["up": ["type": "string", "enum": colors], "front": ["type": "string", "enum": colors]])
        return object([
            "status": ["type": "string", "enum": ["complete", "partial", "failed"]],
            "solveStartMs": ["type": ["integer", "null"]],
            "solveEndMs": ["type": ["integer", "null"]],
            "finalOrientation": ["anyOf": [orientation, ["type": "null"]]],
            "turns": ["type": "array", "items": object([
                "move": ["type": "string"], "startMs": ["type": "integer"], "endMs": ["type": "integer"],
                "confidence": ["type": "string", "enum": ["observed", "inferred"]], "note": nullableString])],
            "unresolved": ["type": "array", "items": object([
                "startMs": ["type": "integer"], "endMs": ["type": "integer"], "reason": ["type": "string"]])],
            "phases": ["type": "array", "items": object([
                "phase": ["type": "string", "enum": phaseIDs], "endMs": ["type": "integer"], "caseName": nullableString])],
            "events": ["type": "array", "items": object([
                "kind": ["type": "string", "enum": ["regrip", "other"]], "timeMs": ["type": "integer"], "note": nullableString,
                "tagIds": ["type": "array", "items": ["type": "string", "enum": IssueTag.builtIn.map(\.id)]]])],
            "cubeRegion": ["anyOf": [object(["x": ["type": "number"], "y": ["type": "number"], "size": ["type": "number"]]), ["type": "null"]]],
            "poses": ["type": "array", "items": object([
                "timeMs": ["type": "integer"], "tiltDeg": ["type": "number"], "turnDeg": ["type": "number"], "rollDeg": ["type": "number"]])],
            "notes": ["type": "string"],
        ])
    }

    static func parse(_ data: Data, input: ReconstructionRunner.Input) throws -> CubeReconstruction {
        struct Output: Decodable {
            struct Orientation: Decodable { let up: String; let front: String }
            struct Turn: Decodable { let move: String; let startMs: Double; let endMs: Double; let confidence: String; let note: String? }
            struct Gap: Decodable { let startMs: Double; let endMs: Double; let reason: String }
            struct Phase: Decodable { let phase: String; let endMs: Double; let caseName: String? }
            struct Event: Decodable { let kind: String; let timeMs: Double; let note: String?; let tagIds: [String] }
            struct Region: Decodable { let x: Double; let y: Double; let size: Double }
            struct Pose: Decodable { let timeMs: Double; let tiltDeg: Double; let turnDeg: Double; let rollDeg: Double }
            let status: String
            let solveStartMs: Double?
            let solveEndMs: Double?
            let finalOrientation: Orientation?
            let turns: [Turn]
            let unresolved: [Gap]
            let phases: [Phase]
            let events: [Event]
            let cubeRegion: Region?
            let poses: [Pose]?
            let notes: String
        }
        let output = try JSONDecoder().decode(Output.self, from: data)
        var result = CubeReconstruction(
            turns: output.turns.filter { (try? CubeMove.sequence($0.move)) != nil }.map {
                ReconstructedTurn(move: $0.move, start: $0.startMs / 1000, end: max($0.startMs + 1, $0.endMs) / 1000,
                                  source: $0.confidence == "inferred" ? "inferred" : "observed", note: $0.note)
            }.sorted { $0.start < $1.start },
            origin: .init(kind: "astra", model: ReconstructionRunner.model, effort: ReconstructionRunner.effort, createdAt: Date()))
        result.unresolved = output.unresolved.map { TimeSpan(start: $0.startMs / 1000, end: $0.endMs / 1000, reason: $0.reason) }
        if output.status != "complete" && result.unresolved.isEmpty && !result.turns.isEmpty {
            // A partial answer without stated gaps: everything before its first turn is unresolved.
            result.unresolved = [TimeSpan(start: input.range.lowerBound, end: result.turns[0].start, reason: "Not reconstructed")]
        }
        result.reportedPhases = output.phases.map { ReportedPhase(phase: $0.phase, end: $0.endMs / 1000, caseName: $0.caseName) }
        result.reportedEvents = output.events.map { ReportedEvent(kind: $0.kind, time: $0.timeMs / 1000, note: $0.note, tagIDs: $0.tagIds) }
        if let orientation = output.finalOrientation,
           let up = CubeColor(name: orientation.up), let front = CubeColor(name: orientation.front),
           CubeOrientation(up: up, front: front).isValid {
            result.finalOrientation = CubeOrientation(up: up, front: front)
        }
        result.solveStart = output.solveStartMs.map { $0 / 1000 }
        result.solveEnd = output.solveEndMs.map { $0 / 1000 }
        if let region = output.cubeRegion, input.crop == nil, region.size > 0.05, region.size <= 1.5 {
            result.cubeRegion = CubeRegion(x: min(1, max(0, region.x)), y: min(1, max(0, region.y)), size: region.size)
        }
        result.poseKeyframes = (output.poses ?? [])
            .filter { [$0.timeMs, $0.tiltDeg, $0.turnDeg, $0.rollDeg].allSatisfy(\.isFinite) }
            .sorted { $0.timeMs < $1.timeMs }
            .map { PoseKeyframe(time: $0.timeMs / 1000, tilt: $0.tiltDeg, turn: $0.turnDeg, roll: $0.rollDeg) }
        if let scramble = input.scramble, !scramble.isEmpty { result.startScramble = scramble }
        result.notes = output.notes
        return result
    }
}

// MARK: - Turns with checking

/// Runs the reconstruction turn, checks each answer in the simulator, and sends what failed back
/// to the same thread so the model fixes the exact spot instead of starting over.
enum ReconstructionConversation {
    static let maxChecks = 2

    struct Outcome {
        let reconstruction: CubeReconstruction
        /// Simulator status of each answer, in order.
        let attempts: [String]
    }

    static func run(client: AppServerClient, threadID: String, input: ReconstructionRunner.Input, frames: ExtractedFrames,
                    directory: URL, onTurn: @escaping @Sendable (_ turnID: String?, _ attempt: Int) -> Void) async throws -> Outcome {
        var items: [[String: Any]] = [["type": "text", "text": ReconstructionPrompt.task(input, frames: frames)]]
        for sheet in frames.sheets.prefix(6) { items.append(["type": "localImage", "path": sheet.path]) }
        for sheet in frames.details { items.append(["type": "localImage", "path": sheet.url.path]) }
        var best: (rank: Double, reconstruction: CubeReconstruction)?
        var attempts: [String] = []
        for attempt in 0...maxChecks {
            try Task.checkCancellation()
            client.watch("turn/completed")
            let turn = try await client.request("turn/start", [
                "threadId": threadID, "input": items, "effort": ReconstructionRunner.effort,
                "outputSchema": ReconstructionPrompt.outputSchema,
            ])
            onTurn((turn["turn"] as? [String: Any])?["id"] as? String, attempt)
            let finished = try await client.next("turn/completed")
            let info = finished["turn"] as? [String: Any] ?? [:]
            let text = (info["items"] as? [[String: Any]] ?? []).last { ($0["type"] as? String) == "agentMessage" }?["text"] as? String
            guard (info["status"] as? String) == "completed", let text, let data = text.data(using: .utf8),
                  let reconstruction = try? ReconstructionPrompt.parse(data, input: input) else {
                if best != nil { break }
                let message = ((info["error"] as? [String: Any])?["message"] as? String) ?? "Astra returned no usable result."
                throw RunnerError(message)
            }
            try? data.write(to: directory.appendingPathComponent("result-\(attempt + 1).json"))
            let timeline = ReplayTimeline(reconstruction)
            attempts.append("\(timeline.status)")
            let rank = rank(timeline, attempt: attempt)
            if best == nil || rank >= best!.rank { best = (rank, reconstruction) }
            if timeline.status == .verified || attempt == maxChecks { break }
            guard let feedback = ReconstructionCheck.feedback(reconstruction, timeline: timeline, input: input,
                                                               check: attempt + 1, of: maxChecks) else { break }
            items = [["type": "text", "text": feedback]]
        }
        return Outcome(reconstruction: best!.reconstruction, attempts: attempts)
    }

    /// Verified beats a partial answer anchored to the solved finish, which beats one that does not solve.
    private static func rank(_ timeline: ReplayTimeline, attempt: Int) -> Double {
        switch timeline.status {
        case .verified: return 4_000
        case .partial(let from): return 3_000 - from
        case .derived: return 2_000 + Double(attempt)
        case .mismatch: return 1_000 + Double(attempt)
        case .empty: return Double(attempt)
        }
    }
}

/// What the simulator says about an answer, phrased so the model can fix it.
enum ReconstructionCheck {
    static func feedback(_ reconstruction: CubeReconstruction, timeline: ReplayTimeline, input: ReconstructionRunner.Input,
                         check: Int, of total: Int) -> String? {
        guard let scramble = input.scramble, let scrambleMoves = try? CubeMove.sequence(scramble), !scrambleMoves.isEmpty else { return nil }
        let ms = { (seconds: Double) in Int((seconds * 1000).rounded()) }
        var lines = ["Cubelyze checked your answer in its simulator (check \(check) of \(total)); it does not solve the cube from the scramble yet."]
        if reconstruction.turns.isEmpty {
            lines.append("You returned no turns. The detail sheets cover the whole solve: read them in order and reconstruct the turns.")
            return lines.joined(separator: "\n") + "\n\nAnswer again with the complete JSON."
        }

        // Forward from the scramble through the turns before the first unresolved span.
        let firstGap = reconstruction.unresolved.map(\.start).min()
        var prefix: [(move: CubeMove, end: Double)] = []
        for turn in reconstruction.turns.sorted(by: { $0.start < $1.start }) where firstGap.map({ turn.start < $0 - 0.0005 }) ?? true {
            for move in (try? CubeMove.sequence(turn.move)) ?? [] { prefix.append((move, turn.end)) }
        }
        let progress = forwardProgress(from: CubeState.solved().applying(scrambleMoves), moves: prefix, phases: input.method.phases.map(\.id))
        if let progress {
            let grip = CubeMove.notation(progress.grip)
            let done = progress.phases.map { phase in
                "\(phase.phaseID) after turn \(phase.endIndex) (\(ms(prefix[phase.endIndex - 1].end)) ms)"
            }
            if done.isEmpty, let firstGap {
                lines.append("Your turns before \(ms(firstGap)) ms do not complete the cross yet.")
            } else if done.isEmpty {
                lines.append("Forward from the scramble\(grip.isEmpty ? "" : " (inspection rotation \(grip))"), your turns never complete the cross. Recheck the first seconds of the solve.")
            } else {
                let lastEnd = progress.phases.last.map { prefix[$0.endIndex - 1].end } ?? 0
                lines.append("Forward from the scramble\(grip.isEmpty ? "" : " (inspection rotation \(grip))"), your turns complete: \(done.joined(separator: "; ")). Nothing after \(ms(lastEnd)) ms completes another phase, so the error is most likely in the turns right after \(ms(lastEnd)) ms.")
            }
        }

        if case .partial(let from) = timeline.status, let backward = timeline.states.first {
            lines.append("You left \(reconstruction.unresolved.map { "\(ms($0.start))–\(ms($0.end)) ms" }.joined(separator: ", ")) unresolved.")
            if let progress, let forward = progress.state {
                lines.append("State at \(ms(firstGap ?? from)) ms, forward from the scramble through your earlier turns (\(summary(forward))): \(forward.facelets)")
            }
            lines.append("State at \(ms(from)) ms, backward from the solved finish through your later turns (\(summary(backward))): \(backward.facelets)")
            lines.append("Find the turns in between that take the first state to the second. Test with ./cube after --facelets <first> \"turns\" and compare the facelets with the second. If the second state looks wrong (for example its cross is not solved when the frames at \(ms(from)) ms show a finished F2L), your later turns are wrong instead.")
        } else if case .mismatch = timeline.status {
            let end = CubeState.solved().applying(scrambleMoves).applying(progress?.grip ?? []).applying(timeline.steps.map(\.move))
            lines.append("After the scramble and all your turns the cube is not solved (\(summary(end))).")
        }
        lines.append("Fix the turns where the check fails, using the detail sheets for those times; keep the parts that check out. Use ./cube check --scramble before answering. Answer again with the complete JSON.")
        return lines.joined(separator: "\n")
    }

    struct Progress { let grip: [CubeMove]; let phases: [DetectedPhase]; let state: CubeState? }

    /// The inspection grip and cross color under which the turns complete the most phases.
    static func forwardProgress(from start: CubeState, moves: [(move: CubeMove, end: Double)], phases: [String]) -> Progress? {
        var best: Progress?
        for grip in ReplayTimeline.inspectionGrips {
            var states = [start.applying(grip)]
            for item in moves { states.append(states.last!.applying(item.move)) }
            for color in CubeColor.allCases {
                let detected = CFOPAnalyzer.detect(states: states, phases: phases, crossColor: color).filter { $0.endIndex > 0 }
                let better = best == nil || detected.count > best!.phases.count
                    || (detected.count == best!.phases.count && (detected.last?.endIndex ?? .max) < (best!.phases.last?.endIndex ?? .max))
                if better { best = Progress(grip: grip, phases: detected, state: states.last) }
            }
        }
        return best
    }

    static func summary(_ state: CubeState) -> String {
        if state.isSolved { return "solved" }
        let parts = CubeColor.allCases.filter { state.crossSolved($0) }.map { "\($0.name) cross with \(state.solvedPairs($0).count)/4 pairs" }
        return parts.isEmpty ? "no cross solved" : parts.joined(separator: ", ")
    }
}
