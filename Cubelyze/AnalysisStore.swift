import Foundation

struct AnalysisStore {
    /// Tests pass a temporary folder; the app uses Application Support.
    private let directory: URL?
    init(directory: URL? = nil) { self.directory = directory }

    private var solvesDirectory: URL {
        if let directory { return directory }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("Cubelyze/Solves", isDirectory: true)
    }

    func allSolves() throws -> [Solve] {
        guard FileManager.default.fileExists(atPath: solvesDirectory.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: solvesDirectory,
                                                           includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .map { try JSONDecoder().decode(Solve.self, from: Data(contentsOf: $0)) }
            .sorted { $0.recordedAt > $1.recordedAt }
    }

    func save(_ solve: Solve) throws {
        try FileManager.default.createDirectory(at: solvesDirectory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(solve).write(
            to: solvesDirectory.appendingPathComponent("\(solve.id.uuidString).json"), options: .atomic)
    }

    func delete(_ solve: Solve) throws {
        let file = solvesDirectory.appendingPathComponent("\(solve.id.uuidString).json")
        if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
    }

    func resolveVideoURL(for solve: Solve) -> URL {
        resolveURL(path: solve.videoPath, bookmark: solve.videoBookmark)
    }

    func resolveURL(path: String, bookmark: Data?) -> URL {
        var stale = false
        let bookmarked = bookmark.flatMap {
            try? URL(resolvingBookmarkData: $0, options: .withSecurityScope,
                    relativeTo: nil, bookmarkDataIsStale: &stale)
        }
        return bookmarked ?? URL(fileURLWithPath: path)
    }

    func videoExists(for solve: Solve) -> Bool {
        FileManager.default.fileExists(atPath: resolveVideoURL(for: solve).path)
    }

    func bookmark(for videoURL: URL) -> Data? {
        try? videoURL.bookmarkData(options: .withSecurityScope,
                                   includingResourceValuesForKeys: nil, relativeTo: nil)
    }
}
