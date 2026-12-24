import Foundation

public enum OracleValidationError: Error, Equatable {
    case unsupportedSchema
    case processMismatch
    case hostMismatch
    case generationMismatch
    case panelNonceMismatch
    case staleStatus
    case nonOpenStatus
    case nonIncreasingHeartbeat
}

public enum OracleStatusValidator {
    public static func validate(
        status: PanelHostStatus,
        panelNonce: String,
        expectedPID: Int32,
        hostInstanceID: String,
        generation: Int,
        previousWriteSequence: UInt64?,
        nowUptime: Double,
        maximumAge: Double
    ) throws -> GenerationToken {
        guard status.schemaVersion == 1 else { throw OracleValidationError.unsupportedSchema }
        guard status.processIdentifier == expectedPID else { throw OracleValidationError.processMismatch }
        guard status.hostInstanceID == hostInstanceID else { throw OracleValidationError.hostMismatch }
        guard status.generation == generation else { throw OracleValidationError.generationMismatch }
        guard status.panelNonce == panelNonce, !panelNonce.isEmpty else {
            throw OracleValidationError.panelNonceMismatch
        }
        let age = nowUptime - status.updatedAtUptime
        guard age >= 0, age <= maximumAge else { throw OracleValidationError.staleStatus }
        guard status.state == "open" else { throw OracleValidationError.nonOpenStatus }
        if let previousWriteSequence, status.writeSequence < previousWriteSequence {
            throw OracleValidationError.nonIncreasingHeartbeat
        }
        return GenerationToken(
            hostInstanceID: status.hostInstanceID,
            processIdentifier: status.processIdentifier,
            generation: status.generation,
            panelNonce: status.panelNonce
        )
    }
}
