import Foundation
import PanelProbeCore

@MainActor
enum NavigationAuditTests {
    static let tests: [TestCase] = [
        ("require matching canonical targets", requireMatchingTargets),
        ("record attempt before confirmed mutation", recordMutationOrder),
        ("omit confirmed event after thrown mutation", omitConfirmedAfterError),
        ("validate advancing heartbeat samples", validateHeartbeatSamples),
        ("verify CLI exit codes", verifyCLIExitCodes)
    ]

    static func requireMatchingTargets() throws {
        try NavigationTargetConsistency.validate(driverTarget: "/tmp", requestTarget: "/private/tmp")
        for (driver, request) in [("", "/tmp"), ("/Users", "/tmp")] {
            do {
                try NavigationTargetConsistency.validate(driverTarget: driver, requestTarget: request)
                throw TestFailure(description: "mismatched target must fail")
            } catch is NavigationTargetError {}
        }
    }

    static func recordMutationOrder() throws {
        let log = NavigationAuditLog()
        log.record(NavigationAuditEvent(phase: .attempted, mutation: .returnDown, experimentID: "exp-1"))
        log.record(NavigationAuditEvent(phase: .confirmed, mutation: .returnDown, experimentID: "exp-1"))
        try expectEqual(log.events.map(\.phase), [.attempted, .confirmed], "attempt precedes confirmed")
        try expect(log.events.allSatisfy { $0.experimentID == "exp-1" }, "experiment identity is recorded")
    }

    static func omitConfirmedAfterError() throws {
        let log = NavigationAuditLog()
        log.record(NavigationAuditEvent(phase: .attempted, mutation: .returnUp, experimentID: "exp-2"))
        try expectEqual(log.events.map(\.phase), [.attempted], "thrown call has no confirmed event")
    }

    static func validateHeartbeatSamples() throws {
        var first = OracleStatusTests.validStatus()
        var second = first
        first.writeSequence = 10
        first.updatedAtUptime = 100
        second.writeSequence = 11
        second.updatedAtUptime = 100.2
        let evidence = try HeartbeatEvidence.compare(
            first: first, second: second, observedAtUptime: 100.3, maximumAge: 0.5
        )
        try expectEqual(evidence.sequenceDelta, 1, "heartbeat sequence delta")
        try expectEqual(evidence.statusAge, 0.09999999999999987, accuracy: 0.0001, "actual status age")
        second.writeSequence = 10
        do {
            _ = try HeartbeatEvidence.compare(
                first: first, second: second, observedAtUptime: 100.3, maximumAge: 0.5
            )
            throw TestFailure(description: "stopped heartbeat must fail")
        } catch is HeartbeatError {}
    }

    static func verifyCLIExitCodes() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("audit-cli-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let executable = Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("axprobe")
        let invalid = Process()
        invalid.executableURL = executable
        invalid.arguments = [
            "inspect-panel", "--pid", "999999", "--status-file",
            directory.appendingPathComponent("missing.json").path,
            "--target-path", "/tmp",
            "--output", directory.appendingPathComponent("invalid.json").path
        ]
        try invalid.run(); invalid.waitUntilExit()
        try expectEqual(Int(invalid.terminationStatus), 1, "invalid inspect PID exit")
        let navigate = Process()
        navigate.executableURL = executable
        navigate.arguments = ["navigate", "--pid", "999999", "--path", "/tmp", "--expected-bundle-id", "com.liuzhon4.hop.panelhost"]
        try navigate.run(); navigate.waitUntilExit()
        try expectEqual(Int(navigate.terminationStatus), 2, "unknown navigate exit")
    }
}

func expectEqual(_ actual: Double, _ expected: Double, accuracy: Double, _ message: String) throws {
    if abs(actual - expected) > accuracy {
        throw TestFailure(description: "\(message): got \(actual), expected \(expected)")
    }
}
