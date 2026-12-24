import Foundation

public final class ManifestConsumptionLedger {
    private let directory: URL
    private let recordURL: URL

    public init(directory: URL) {
        self.directory = directory
        self.recordURL = directory.appendingPathComponent("manifest-consumed.json")
    }

    public func consumeIfAbsent(_ digest: String) throws -> Bool {
        let lock = try CrossProcessNavigationLock.acquire(
            directory: directory, blocking: true, name: "manifest.lock"
        )
        defer { lock.close() }
        var records = try readRecords()
        guard !records.contains(digest) else { return false }
        records.append(digest)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(records)
        try data.write(to: recordURL, options: .atomic)
        let handle = try FileHandle(forWritingTo: recordURL)
        try handle.synchronize()
        try handle.close()
        return true
    }

    private func readRecords() throws -> [String] {
        guard FileManager.default.fileExists(atPath: recordURL.path) else { return [] }
        return try JSONDecoder().decode([String].self, from: Data(contentsOf: recordURL))
    }
}
