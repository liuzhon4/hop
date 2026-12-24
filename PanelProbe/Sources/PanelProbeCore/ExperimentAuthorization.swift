import CryptoKit
import Foundation

public enum ExperimentAuthorizationError: Error {
    case missingApproval
    case stageMismatch
    case expired
    case bundleMismatch
    case processMismatch
    case tokenMismatch
    case targetMismatch
    case reusedManifest
    case reusedMutation
    case insufficientCapability
    case authorizationDenied
}

public final class ExperimentAuthorization {
    public let experimentID: String
    public let stage: ExperimentStage
    public let token: GenerationToken
    public let targetPath: String
    public let expectedBundleID: String
    public let expectedProcessIdentifier: Int32
    private let lock = NSLock()
    private var consumedMutations: Set<NavigationAuditMutation> = []

    init(
        experimentID: String,
        stage: ExperimentStage,
        token: GenerationToken,
        targetPath: String,
        expectedBundleID: String,
        expectedProcessIdentifier: Int32
    ) {
        self.experimentID = experimentID
        self.stage = stage
        self.token = token
        self.targetPath = targetPath
        self.expectedBundleID = expectedBundleID
        self.expectedProcessIdentifier = expectedProcessIdentifier
    }

    public func require(_ mutation: NavigationAuditMutation) throws {
        let allowed: Bool
        switch mutation {
        case .goTo:
            allowed = stage == .goTo || stage == .prepare || stage == .confirm
        case .pathWrite, .focus:
            allowed = stage == .prepare || stage == .confirm
        case .returnCreate, .returnDown, .returnUp:
            allowed = stage == .confirm
        }
        guard allowed else { throw ExperimentAuthorizationError.insufficientCapability }
    }

    public func require(_ context: ExperimentAuthorizationContext) throws {
        guard context.bundleIdentifier == expectedBundleID else {
            throw ExperimentAuthorizationError.bundleMismatch
        }
        guard context.processIdentifier == expectedProcessIdentifier else {
            throw ExperimentAuthorizationError.processMismatch
        }
        guard context.token == token else { throw ExperimentAuthorizationError.tokenMismatch }
        guard context.targetPath == targetPath else { throw ExperimentAuthorizationError.targetMismatch }
    }

    func consume(_ mutation: NavigationAuditMutation, context: ExperimentAuthorizationContext) throws {
        try require(mutation)
        try require(context)
        lock.lock()
        defer { lock.unlock() }
        guard !consumedMutations.contains(mutation) else {
            throw ExperimentAuthorizationError.reusedMutation
        }
        consumedMutations.insert(mutation)
    }
}

public protocol ExperimentAuthorizing: AnyObject {
    func authorize(
        manifest: ExperimentManifest,
        stage: ExperimentStage,
        context: ExperimentAuthorizationContext,
        nowUptime: Double
    ) throws -> ExperimentAuthorization
}

public final class ManifestExperimentAuthorizing: ExperimentAuthorizing {
    private let directory: URL

    public init(directory: URL = SafetyStore.defaultDirectory) {
        self.directory = directory
    }

    public func authorize(
        manifest: ExperimentManifest,
        stage: ExperimentStage,
        context: ExperimentAuthorizationContext,
        nowUptime: Double
    ) throws -> ExperimentAuthorization {
        guard !manifest.experimentID.isEmpty,
              manifest.expiresAtUptime > manifest.createdAtUptime,
              manifest.approvalRecord == "user-approved:\(Self.digest(manifest))" else {
            throw ExperimentAuthorizationError.missingApproval
        }
        guard manifest.stage == stage else { throw ExperimentAuthorizationError.stageMismatch }
        guard nowUptime >= manifest.createdAtUptime, nowUptime < manifest.expiresAtUptime else {
            throw ExperimentAuthorizationError.expired
        }
        guard manifest.expectedBundleID == "com.liuzhon4.hop.panelhost",
              context.bundleIdentifier == manifest.expectedBundleID else {
            throw ExperimentAuthorizationError.bundleMismatch
        }
        guard context.processIdentifier == manifest.expectedProcessIdentifier else {
            throw ExperimentAuthorizationError.processMismatch
        }
        guard context.token == manifest.token else { throw ExperimentAuthorizationError.tokenMismatch }
        let fixedTarget = canonical(manifest.targetPath)
        var isDirectory = ObjCBool(false)
        guard FileManager.default.fileExists(atPath: fixedTarget, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            throw ExperimentAuthorizationError.targetMismatch
        }
        guard canonical(context.targetPath) == fixedTarget else {
            throw ExperimentAuthorizationError.targetMismatch
        }
        let digest = Self.digest(manifest)
        guard try ManifestConsumptionLedger(directory: directory).consumeIfAbsent(digest) else {
            throw ExperimentAuthorizationError.reusedManifest
        }
        return ExperimentAuthorization(
            experimentID: manifest.experimentID,
            stage: stage,
            token: manifest.token,
            targetPath: fixedTarget,
            expectedBundleID: manifest.expectedBundleID,
            expectedProcessIdentifier: manifest.expectedProcessIdentifier
        )
    }

    public static func digest(_ manifest: ExperimentManifest) -> String {
        struct Content: Codable {
            let experimentID: String
            let stage: String
            let bundle: String
            let pid: Int32
            let token: GenerationToken
            let target: String
            let created: Double
            let expires: Double
            let statusFile: String
        }
        let content = Content(
            experimentID: manifest.experimentID,
            stage: manifest.stage.rawValue,
            bundle: manifest.expectedBundleID,
            pid: manifest.expectedProcessIdentifier,
            token: manifest.token,
            target: manifest.targetPath,
            created: manifest.createdAtUptime,
            expires: manifest.expiresAtUptime,
            statusFile: manifest.statusFilePath
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try! encoder.encode(content)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func canonical(_ path: String) -> String {
        URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
    }
}

public final class DenyAllExperimentAuthorization: ExperimentAuthorizing {
    public init() {}

    public func authorize(
        manifest: ExperimentManifest,
        stage: ExperimentStage,
        context: ExperimentAuthorizationContext,
        nowUptime: Double
    ) throws -> ExperimentAuthorization {
        throw ExperimentAuthorizationError.authorizationDenied
    }
}
