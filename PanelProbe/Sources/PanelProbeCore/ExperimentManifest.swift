import Foundation

public enum ExperimentStage: String, Codable {
    case inspect
    case goTo
    case prepare
    case confirm
}

public struct ExperimentManifest: Codable {
    public let experimentID: String
    public let stage: ExperimentStage
    public let expectedBundleID: String
    public let expectedProcessIdentifier: Int32
    public let token: GenerationToken
    public let targetPath: String
    public let createdAtUptime: Double
    public let expiresAtUptime: Double
    public var approvalRecord: String
    public let statusFilePath: String

    public init(
        experimentID: String,
        stage: ExperimentStage,
        expectedBundleID: String,
        expectedProcessIdentifier: Int32,
        token: GenerationToken,
        targetPath: String,
        createdAtUptime: Double,
        expiresAtUptime: Double,
        approvalRecord: String,
        statusFilePath: String = ""
    ) {
        self.experimentID = experimentID
        self.stage = stage
        self.expectedBundleID = expectedBundleID
        self.expectedProcessIdentifier = expectedProcessIdentifier
        self.token = token
        self.targetPath = targetPath
        self.createdAtUptime = createdAtUptime
        self.expiresAtUptime = expiresAtUptime
        self.approvalRecord = approvalRecord
        self.statusFilePath = statusFilePath
    }
}

public struct ExperimentAuthorizationContext {
    public var bundleIdentifier: String
    public var processIdentifier: Int32
    public var token: GenerationToken
    public var targetPath: String

    public init(bundleIdentifier: String, processIdentifier: Int32, token: GenerationToken, targetPath: String) {
        self.bundleIdentifier = bundleIdentifier
        self.processIdentifier = processIdentifier
        self.token = token
        self.targetPath = targetPath
    }
}
