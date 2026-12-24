import Foundation
import PanelProbeCore

@MainActor
enum OracleStatusTests {
    static let tests: [TestCase] = [
        ("validate bound fresh oracle", validateBoundFreshOracle),
        ("reject wrong oracle PID", rejectWrongPID),
        ("reject wrong host instance", rejectWrongHost),
        ("reject wrong generation", rejectWrongGeneration),
        ("reject wrong AX panel nonce", rejectWrongNonce),
        ("reject stale oracle", rejectStaleOracle),
        ("reject non-open oracle", rejectNonOpenOracle),
        ("reject backwards heartbeat", rejectBackwardsHeartbeat),
        ("accept equal fresh heartbeat", acceptEqualFreshHeartbeat),
        ("accept heartbeat progress", acceptHeartbeatProgress),
        ("reject unsupported schema", rejectUnsupportedSchema)
    ]

    static func validStatus() -> PanelHostStatus {
        PanelHostStatus(
            schemaVersion: 1,
            hostInstanceID: "host-1",
            processIdentifier: 42,
            generation: 7,
            panelNonce: "nonce-1",
            writeSequence: 10,
            updatedAtUptime: 1_000,
            state: "open",
            directoryPath: "/tmp",
            selectedPaths: []
        )
    }

    static func validateBoundFreshOracle() throws {
        let token = try OracleStatusValidator.validate(
            status: validStatus(), panelNonce: "nonce-1", expectedPID: 42,
            hostInstanceID: "host-1", generation: 7, previousWriteSequence: 9,
            nowUptime: 1_000.25, maximumAge: 0.5
        )
        try expectEqual(
            token,
            GenerationToken(
                hostInstanceID: "host-1", processIdentifier: 42,
                generation: 7, panelNonce: "nonce-1"
            ),
            "generation token binding"
        )
    }

    static func rejectWrongPID() throws {
        try expectValidationFailure(panelNonce: "nonce-1", expectedPID: 99)
    }

    static func rejectWrongHost() throws {
        try expectValidationFailure(hostInstanceID: "host-2")
    }

    static func rejectWrongGeneration() throws {
        try expectValidationFailure(generation: 8)
    }

    static func rejectWrongNonce() throws {
        try expectValidationFailure(panelNonce: "nonce-2")
    }

    static func rejectStaleOracle() throws {
        try expectValidationFailure(nowUptime: 1_000.51)
    }

    static func rejectNonOpenOracle() throws {
        var status = validStatus()
        status.state = "closed"
        do {
            _ = try OracleStatusValidator.validate(
                status: status, panelNonce: "nonce-1", expectedPID: 42,
                hostInstanceID: "host-1", generation: 7, previousWriteSequence: nil,
                nowUptime: 1_000.1, maximumAge: 0.5
            )
            throw TestFailure(description: "closed oracle must fail")
        } catch is OracleValidationError {}
    }

    static func rejectBackwardsHeartbeat() throws {
        try expectValidationFailure(previousWriteSequence: 11)
    }

    static func acceptEqualFreshHeartbeat() throws {
        let token = try OracleStatusValidator.validate(
            status: validStatus(), panelNonce: "nonce-1", expectedPID: 42,
            hostInstanceID: "host-1", generation: 7, previousWriteSequence: 10,
            nowUptime: 1_000.1, maximumAge: 0.5
        )
        try expectEqual(token.panelNonce, "nonce-1", "equal fresh heartbeat is valid")
    }

    static func acceptHeartbeatProgress() throws {
        _ = try OracleStatusValidator.validate(
            status: validStatus(), panelNonce: "nonce-1", expectedPID: 42,
            hostInstanceID: "host-1", generation: 7, previousWriteSequence: 9,
            nowUptime: 1_000.1, maximumAge: 0.5
        )
    }

    static func rejectUnsupportedSchema() throws {
        var status = validStatus()
        status.schemaVersion = 2
        do {
            _ = try OracleStatusValidator.validate(
                status: status, panelNonce: "nonce-1", expectedPID: 42,
                hostInstanceID: "host-1", generation: 7, previousWriteSequence: nil,
                nowUptime: 1_000.1, maximumAge: 0.5
            )
            throw TestFailure(description: "unsupported schema must fail")
        } catch is OracleValidationError {}
    }

    static func expectValidationFailure(
        panelNonce: String = "nonce-1",
        expectedPID: Int32 = 42,
        hostInstanceID: String = "host-1",
        generation: Int = 7,
        previousWriteSequence: UInt64? = nil,
        nowUptime: Double = 1_000.1
    ) throws {
        do {
            _ = try OracleStatusValidator.validate(
                status: validStatus(), panelNonce: panelNonce, expectedPID: expectedPID,
                hostInstanceID: hostInstanceID, generation: generation,
                previousWriteSequence: previousWriteSequence,
                nowUptime: nowUptime, maximumAge: 0.5
            )
            throw TestFailure(description: "invalid oracle must be rejected")
        } catch is OracleValidationError {}
    }
}
