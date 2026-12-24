import Darwin
import Foundation
import PanelProbeCore

@MainActor
enum LedgerTests {
    static let tests: [TestCase] = [
        ("persist consumed generation token", persistConsumedToken),
        ("exclude cross-process navigation lock", excludeNavigationLock),
        ("expire lease at deadline", expireLeaseAtDeadline),
        ("reject duplicate lease issue and consume", rejectDuplicateLease),
        ("fail ledger write without consumption", failLedgerWrite),
        ("allow only one consuming process", allowOnlyOneConsumingProcess),
        ("create private PanelHost status locations", createPrivateStatusLocations)
    ]

    static func token() -> GenerationToken {
        GenerationToken(
            hostInstanceID: "host-ledger", processIdentifier: 42,
            generation: 7, panelNonce: "nonce-ledger"
        )
    }

    static func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ledger-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func persistConsumedToken() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = GenerationTokenLedger(directory: directory)
        try expect(try first.consumeIfAbsent(token()), "first consume should succeed")
        try expect(!(try first.consumeIfAbsent(token())), "same ledger must reject replay")
        let reopened = GenerationTokenLedger(directory: directory)
        try expect(!(try reopened.consumeIfAbsent(token())), "reopened ledger must retain consumption")
    }

    static func excludeNavigationLock() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = try CrossProcessNavigationLock.acquire(directory: directory)
        do {
            _ = try CrossProcessNavigationLock.acquire(directory: directory)
            first.close()
            throw TestFailure(description: "second lock must fail while first is held")
        } catch is NavigationLockError {
            // Expected contention.
        }
        first.close()
        let second = try CrossProcessNavigationLock.acquire(directory: directory)
        second.close()
    }

    static func expireLeaseAtDeadline() throws {
        var lease = ReturnLease.issue(token: token(), nowUptime: 100)
        do {
            _ = try lease.consume(nowUptime: 100 + ReturnLease.lifetime)
            throw TestFailure(description: "lease must expire at exactly its lifetime")
        } catch ReturnLeaseError.expired {}
    }

    static func rejectDuplicateLease() throws {
        let issuer = ReturnLeaseIssuer()
        var lease = try issuer.issue(token: token(), nowUptime: 100)
        do {
            _ = try issuer.issue(token: token(), nowUptime: 100.01)
            throw TestFailure(description: "issuer cannot issue twice")
        } catch ReturnLeaseError.alreadyIssued {}
        try expect(try lease.consume(nowUptime: 100.2), "first lease consume within tuned budget")
        do {
            _ = try lease.consume(nowUptime: 100.06)
            throw TestFailure(description: "lease cannot be consumed twice")
        } catch ReturnLeaseError.alreadyConsumed {}
    }

    static func failLedgerWrite() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let blocked = directory.appendingPathComponent("not-a-directory")
        try Data("file".utf8).write(to: blocked)
        let ledger = GenerationTokenLedger(directory: blocked)
        do {
            _ = try ledger.consumeIfAbsent(token())
            throw TestFailure(description: "invalid ledger directory must fail")
        } catch {
            // Expected file-system failure without consumption.
        }
        try expect(!FileManager.default.fileExists(atPath: blocked.appendingPathComponent("consumed.json").path), "failed write cannot create a consumed record")
    }

    static func allowOnlyOneConsumingProcess() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let executable = Bundle.main.executableURL!
        let tokenJSON = String(data: try JSONEncoder().encode(token()), encoding: .utf8)!
        let first = Process(), second = Process()
        for process in [first, second] {
            process.executableURL = executable
            process.arguments = ["--ledger-child", directory.path, tokenJSON]
        }
        try first.run()
        try second.run()
        first.waitUntilExit()
        second.waitUntilExit()
        try expectEqual(Int(first.terminationStatus) + Int(second.terminationStatus), 10, "exactly one process must consume")
    }

    static func createPrivateStatusLocations() throws {
        let first = try PanelHostStatusLocation.makeDefault()
        let second = try PanelHostStatusLocation.makeDefault()
        defer {
            try? FileManager.default.removeItem(at: first.deletingLastPathComponent())
            try? FileManager.default.removeItem(at: second.deletingLastPathComponent())
        }
        try expect(first != second, "default status paths must be unique")
        let attributes = try FileManager.default.attributesOfItem(
            atPath: first.deletingLastPathComponent().path
        )
        let permissions = attributes[.posixPermissions] as? NSNumber
        try expectEqual(permissions?.intValue ?? 0, 0o700, "private status directory permissions")
    }

    static func runChildIfRequested() {
        guard CommandLine.arguments.count == 4, CommandLine.arguments[1] == "--ledger-child" else { return }
        do {
            let directory = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
            let token = try JSONDecoder().decode(GenerationToken.self, from: Data(CommandLine.arguments[3].utf8))
            let consumed = try GenerationTokenLedger(directory: directory).consumeIfAbsent(token)
            exit(consumed ? 0 : 10)
        } catch {
            exit(20)
        }
    }
}
