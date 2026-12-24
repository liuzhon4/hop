import Darwin
import Foundation

public enum NavigationLockError: Error {
    case alreadyLocked
    case openFailed(String)
}

public final class ScopedNavigationLock {
    private var descriptor: Int32?

    init(descriptor: Int32) {
        self.descriptor = descriptor
    }

    public func close() {
        guard let descriptor else { return }
        self.descriptor = nil
        flock(descriptor, LOCK_UN)
        Darwin.close(descriptor)
    }

    deinit {
        close()
    }
}

public enum CrossProcessNavigationLock {
    public static func acquire(
        directory: URL,
        blocking: Bool = false,
        name: String = "navigation.lock"
    ) throws -> ScopedNavigationLock {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let lockURL = directory.appendingPathComponent(name)
        let descriptor = lockURL.path.withCString { path in
            Darwin.open(path, O_RDWR | O_CREAT, S_IRUSR | S_IWUSR)
        }
        guard descriptor >= 0 else { throw NavigationLockError.openFailed(lockURL.path) }
        let operation = blocking ? LOCK_EX : (LOCK_EX | LOCK_NB)
        guard flock(descriptor, operation) == 0 else {
            Darwin.close(descriptor)
            throw NavigationLockError.alreadyLocked
        }
        return ScopedNavigationLock(descriptor: descriptor)
    }
}

public final class GenerationTokenLedger {
    private let directory: URL
    private let recordURL: URL

    public init(directory: URL) {
        self.directory = directory
        self.recordURL = directory.appendingPathComponent("consumed.json")
    }

    public func consumeIfAbsent(_ token: GenerationToken) throws -> Bool {
        let lock = try CrossProcessNavigationLock.acquire(
            directory: directory, blocking: true, name: "ledger.lock"
        )
        defer { lock.close() }
        var consumed = try readRecords()
        guard !consumed.contains(token) else { return false }
        consumed.append(token)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(consumed)
        try data.write(to: recordURL, options: .atomic)
        let handle = try FileHandle(forWritingTo: recordURL)
        try handle.synchronize()
        try handle.close()
        return true
    }

    public func contains(_ token: GenerationToken) throws -> Bool {
        let lock = try CrossProcessNavigationLock.acquire(
            directory: directory, blocking: true, name: "ledger.lock"
        )
        defer { lock.close() }
        return try readRecords().contains(token)
    }

    private func readRecords() throws -> [GenerationToken] {
        guard FileManager.default.fileExists(atPath: recordURL.path) else { return [] }
        return try JSONDecoder().decode([GenerationToken].self, from: Data(contentsOf: recordURL))
    }
}
