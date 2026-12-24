import AppKit
import Foundation
import PanelProbeCore

struct ProbeSample: Codable {
    let timestamp: Date
    let processIdentifier: Int32
    let frontmostProcessIdentifier: Int32?
    let elapsedMilliseconds: Double
    let snapshot: PanelSnapshot?
    let evidence: ClassificationEvidence?
    let error: String?
}

struct DetectionReport: Codable {
    let command: String
    let samples: [ProbeSample]
}

struct InspectMutationCounts: Encodable {
    let pathWrites = 0
    let focusWrites = 0
    let goToPosts = 0
    let returnDownPosts = 0
    let returnUpPosts = 0
}

struct InspectPanelReport: Encodable {
    let processIdentifier: Int32
    let axPanelNonce: String?
    let status: PanelHostStatus?
    let axRoles: [String]
    let identityComparison: String
    let hasUniqueOpenPanel: Bool?
    let isTruncated: Bool?
    let hasStableGenerationToken: Bool?
    let targetExists: Bool?
    let targetIsDirectory: Bool?
    let mutationCounts: InspectMutationCounts
    let error: String?
}

struct ExperimentErrorReport: Encodable {
    let error: String
}

struct ExternalInspectReport: Encodable {
    let processIdentifier: Int32
    let bundleIdentifier: String?
    let token: GenerationToken?
    let windowNumber: Int?
    let bootSessionUUID: String?
    let directory: ExternalDirectoryEvidence?
    let hasUniqueOpenPanel: Bool?
    let isTruncated: Bool?
    let targetExists: Bool?
    let targetIsDirectory: Bool?
    let isTrusted: Bool
    let frontmostProcessIdentifier: Int32?
    let isSecureInput: Bool
    let error: String?
}

@main
@MainActor
enum AXProbeMain {
    static func main() {
        do {
            try run()
        } catch {
            fputs("axprobe: \(error)\n", stderr)
            exit(2)
        }
    }

    static func run() throws {
        var arguments = Array(CommandLine.arguments.dropFirst())
        guard let command = arguments.first else {
            throw ProbeError.usage
        }
        arguments.removeFirst()
        let pid: Int32
        if command == "panelhost-experiment" || command == "external-experiment" {
            pid = -1
        } else {
            guard let pidValue = option("--pid", in: arguments), let parsedPID = Int32(pidValue) else {
                throw ProbeError.usage
            }
            pid = parsedPID
        }
        let output = option("--output", in: arguments).map { URL(fileURLWithPath: $0) }
        let snapshotter = LiveAXSnapshotter()

        switch command {
        case "snapshot":
            let sample = capture(snapshotter: snapshotter, pid: pid)
            try write(DetectionReport(command: command, samples: [sample]), to: output)
            if sample.error != nil { exit(1) }
        case "detect":
            let iterations = option("--iterations", in: arguments).flatMap(Int.init) ?? 30
            let interval = option("--interval-ms", in: arguments).flatMap(Double.init) ?? 250
            guard iterations > 0, iterations <= 1_000, interval >= 0 else { throw ProbeError.usage }
            var samples: [ProbeSample] = []
            for index in 0..<iterations {
                samples.append(capture(snapshotter: snapshotter, pid: pid))
                if index + 1 < iterations {
                    Thread.sleep(forTimeInterval: interval / 1_000)
                }
            }
            try write(DetectionReport(command: command, samples: samples), to: output)
        case "inspect-panel":
            guard let statusValue = option("--status-file", in: arguments),
                  let targetPath = option("--target-path", in: arguments) else {
                throw ProbeError.usage
            }
            let statusURL = URL(fileURLWithPath: statusValue)
            let driver = SystemNavigationDriver(
                processIdentifier: pid,
                statusURL: statusURL,
                targetPath: targetPath
            )
            do {
                let evidence = try driver.panel()
                let snapshot = try driver.readOpenPanelSnapshot()
                let roots = snapshot.windows + [snapshot.focusedWindow].compactMap { $0 }
                let roles = roots.filter { $0.identifier == "open-panel" }.map { $0.role ?? "unknown" }
                try write(InspectPanelReport(
                    processIdentifier: pid,
                    axPanelNonce: evidence.axPanelNonce,
                    status: evidence.status,
                    axRoles: roles,
                    identityComparison: "CFEqual",
                    hasUniqueOpenPanel: evidence.hasUniqueOpenPanel,
                    isTruncated: evidence.isTruncated,
                    hasStableGenerationToken: evidence.hasStableGenerationToken,
                    targetExists: evidence.targetExists,
                    targetIsDirectory: evidence.targetIsDirectory,
                    mutationCounts: InspectMutationCounts(),
                    error: nil
                ), to: output)
            } catch {
                try write(InspectPanelReport(
                    processIdentifier: pid,
                    axPanelNonce: nil,
                    status: nil,
                    axRoles: [],
                    identityComparison: "CFEqual",
                    hasUniqueOpenPanel: nil,
                    isTruncated: nil,
                    hasStableGenerationToken: nil,
                    targetExists: nil,
                    targetIsDirectory: nil,
                    mutationCounts: InspectMutationCounts(),
                    error: String(describing: error)
                ), to: output)
                exit(1)
            }
        case "panelhost-experiment":
            guard let manifestValue = option("--manifest", in: arguments) else {
                throw ProbeError.usage
            }
            do {
                let manifest = try JSONDecoder().decode(
                    ExperimentManifest.self,
                    from: Data(contentsOf: URL(fileURLWithPath: manifestValue))
                )
                guard !manifest.statusFilePath.isEmpty else {
                    throw ProbeError.missingStatusFile
                }
                let context = ExperimentAuthorizationContext(
                    bundleIdentifier: manifest.expectedBundleID,
                    processIdentifier: manifest.expectedProcessIdentifier,
                    token: manifest.token,
                    targetPath: manifest.targetPath
                )
                let controller = PanelHostExperimentController(
                    reader: AXReadClient(
                        processIdentifier: manifest.expectedProcessIdentifier,
                        allowsMessageFallback: true
                    ),
                    statusURL: URL(fileURLWithPath: manifest.statusFilePath),
                    targetPath: manifest.targetPath,
                    authorizer: ManifestExperimentAuthorizing()
                )
                let result = try controller.run(
                    manifest: manifest,
                    context: context,
                    nowUptime: ProcessInfo.processInfo.systemUptime
                )
                try write(result, to: output)
                if result.outcome.state != .succeeded { exit(1) }
            } catch {
                try write(ExperimentErrorReport(error: String(describing: error)), to: output)
                exit(1)
            }
        case "external-inspect":
            guard let targetPath = option("--target-path", in: arguments) else {
                throw ProbeError.usage
            }
            let reader = ExternalAXReadClient(processIdentifier: pid)
            let driver = SystemExternalNavigationDriver(processIdentifier: pid, reader: reader, targetPath: targetPath)
            let context = driver.hostContext()
            do {
                let evidence = try driver.panel()
                try write(ExternalInspectReport(
                    processIdentifier: pid,
                    bundleIdentifier: evidence.bundleIdentifier,
                    token: evidence.token,
                    windowNumber: evidence.windowNumber,
                    bootSessionUUID: evidence.bootSessionUUID,
                    directory: evidence.directory,
                    hasUniqueOpenPanel: evidence.hasUniqueOpenPanel,
                    isTruncated: evidence.isTruncated,
                    targetExists: evidence.targetExists,
                    targetIsDirectory: evidence.targetIsDirectory,
                    isTrusted: context.isTrusted,
                    frontmostProcessIdentifier: context.frontmostProcessIdentifier,
                    isSecureInput: context.isSecureInput,
                    error: nil
                ), to: output)
            } catch {
                try write(ExternalInspectReport(
                    processIdentifier: pid,
                    bundleIdentifier: nil,
                    token: nil,
                    windowNumber: nil,
                    bootSessionUUID: nil,
                    directory: nil,
                    hasUniqueOpenPanel: nil,
                    isTruncated: nil,
                    targetExists: nil,
                    targetIsDirectory: nil,
                    isTrusted: context.isTrusted,
                    frontmostProcessIdentifier: context.frontmostProcessIdentifier,
                    isSecureInput: context.isSecureInput,
                    error: String(describing: error)
                ), to: output)
                exit(1)
            }
        case "external-experiment":
            guard let manifestValue = option("--manifest", in: arguments) else {
                throw ProbeError.usage
            }
            do {
                let manifest = try JSONDecoder().decode(
                    ExperimentManifest.self,
                    from: Data(contentsOf: URL(fileURLWithPath: manifestValue))
                )
                let context = ExperimentAuthorizationContext(
                    bundleIdentifier: manifest.expectedBundleID,
                    processIdentifier: manifest.expectedProcessIdentifier,
                    token: manifest.token,
                    targetPath: manifest.targetPath
                )
                let controller = ExternalExperimentController(
                    reader: ExternalAXReadClient(processIdentifier: manifest.expectedProcessIdentifier),
                    targetPath: manifest.targetPath,
                    authorizer: ExternalManifestExperimentAuthorizing()
                )
                let result = try controller.run(
                    manifest: manifest,
                    context: context,
                    nowUptime: ProcessInfo.processInfo.systemUptime
                )
                try write(result, to: output)
                if result.outcome.state != .succeeded { exit(1) }
            } catch {
                try write(ExperimentErrorReport(error: String(describing: error)), to: output)
                exit(1)
            }
        default:
            throw ProbeError.usage
        }
    }

    static func capture(snapshotter: LiveAXSnapshotter, pid: Int32) -> ProbeSample {
        let start = Date()
        do {
            let snapshot = try snapshotter.snapshot(processIdentifier: pid)
            let evidence = PanelClassifier.classify(snapshot)
            return ProbeSample(
                timestamp: start,
                processIdentifier: pid,
                frontmostProcessIdentifier: NSWorkspace.shared.frontmostApplication?.processIdentifier,
                elapsedMilliseconds: Date().timeIntervalSince(start) * 1_000,
                snapshot: snapshot,
                evidence: evidence,
                error: nil
            )
        } catch {
            return ProbeSample(
                timestamp: start,
                processIdentifier: pid,
                frontmostProcessIdentifier: NSWorkspace.shared.frontmostApplication?.processIdentifier,
                elapsedMilliseconds: Date().timeIntervalSince(start) * 1_000,
                snapshot: nil,
                evidence: nil,
                error: String(describing: error)
            )
        }
    }

    static func option(_ name: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    static func write<T: Encodable>(_ value: T, to output: URL?) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(value)
        if let output {
            try FileManager.default.createDirectory(
                at: output.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try data.write(to: output, options: .atomic)
        } else {
            FileHandle.standardOutput.write(data)
            FileHandle.standardOutput.write(Data("\n".utf8))
        }
    }
}

enum ProbeError: Error {
    case usage
    case missingStatusFile
}
