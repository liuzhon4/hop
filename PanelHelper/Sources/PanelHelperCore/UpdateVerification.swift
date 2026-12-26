import CryptoKit
import Foundation

public enum PayloadVerifier {
    public static func sha256Hex(of data: Data) -> String {
        hexString(SHA256.hash(data: data))
    }

    public static func sha256Hex(ofFileAt url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 1024 * 1024) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hexString(hasher.finalize())
    }

    public static func verifyEd25519(signature: Data, payload: Data, publicKeyBase64: String) -> Bool {
        guard let rawKey = Data(base64Encoded: publicKeyBase64),
              rawKey.count == 32,
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: rawKey) else {
            return false
        }
        return key.isValidSignature(signature, for: payload)
    }

    private static func hexString<D: Sequence>(_ digest: D) -> String where D.Element == UInt8 {
        digest.map { String(format: "%02x", $0) }.joined()
    }
}

public enum ArchivePathValidator {
    public static func isSafeEntry(_ entry: String) -> Bool {
        guard !entry.isEmpty, !entry.hasPrefix("/"), !entry.contains("\\") else { return false }
        let components = entry.split(separator: "/", omittingEmptySubsequences: false)
        return !components.contains("..")
    }
}

public struct AppBundleExpectation: Equatable, Sendable {
    public let bundleIdentifier: String
    public let version: String
    public let architecture: String

    public init(bundleIdentifier: String, version: String, architecture: String) {
        self.bundleIdentifier = bundleIdentifier
        self.version = version
        self.architecture = architecture
    }
}

public enum AppBundleValidationError: Error, Equatable, Sendable {
    case appNotFound
    case multipleApps
    case symlinkedAppBundle
    case appOutsideExtractionRoot
    case invalidBundleIdentifier(String)
    case versionMismatch(expected: String, actual: String)
    case architectureMismatch(expected: String, actual: String)
    case symlinkEscapesBundle(String)
    case codeSignatureInvalid(String)
}

public enum SystemCodeSignatureVerifier {
    public static func verify(_ appURL: URL) throws {
        let result = try ProcessRunner.run(
            executable: "/usr/bin/codesign",
            arguments: ["--verify", "--deep", "--strict", appURL.path]
        )
        guard result.status == 0 else {
            let output = String(data: result.output, encoding: .utf8) ?? "codesign failed"
            throw AppBundleValidationError.codeSignatureInvalid(output)
        }
    }
}

public enum SystemArchitectureProvider {
    public static func architecture(ofExecutableAt url: URL) -> String? {
        let result = try? ProcessRunner.run(executable: "/usr/bin/lipo", arguments: ["-archs", url.path])
        guard let result, result.status == 0,
              let output = String(data: result.output, encoding: .utf8) else {
            return nil
        }
        let tokens = output.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        #if arch(arm64)
        let current = "arm64"
        #elseif arch(x86_64)
        let current = "x86_64"
        #else
        let current = ""
        #endif
        if tokens.contains(current) { return current }
        return tokens.first
    }
}

public enum AppBundleValidator {
    public static func locateApp(in extractionRoot: URL) throws -> URL {
        let manager = FileManager.default
        let topLevel = try manager.contentsOfDirectory(
            at: extractionRoot,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: []
        ).filter { $0.lastPathComponent != "__MACOSX" && !$0.lastPathComponent.hasPrefix("._") }

        if topLevel.contains(where: { $0.pathExtension == "app" && isSymbolicLink($0) }) {
            throw AppBundleValidationError.symlinkedAppBundle
        }
        let topLevelApps = topLevel.filter { isAppBundle($0, manager: manager) }
        if topLevelApps.count > 1 {
            throw AppBundleValidationError.multipleApps
        }
        if let app = topLevelApps.first {
            let located = try validateContainment(app, in: extractionRoot)
            return located
        }

        let wrappers = topLevel.filter { url in
            guard !isSymbolicLink(url) else { return false }
            var isDirectory = ObjCBool(false)
            return manager.fileExists(atPath: url.path, isDirectory: &isDirectory)
                && isDirectory.boolValue
                && !isAppBundle(url, manager: manager)
        }
        guard wrappers.count == 1, let wrapper = wrappers.first else {
            throw AppBundleValidationError.appNotFound
        }
        let nested = try manager.contentsOfDirectory(
            at: wrapper,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: []
        ).filter { $0.lastPathComponent != "__MACOSX" && !$0.lastPathComponent.hasPrefix("._") }
        if nested.contains(where: { $0.pathExtension == "app" && isSymbolicLink($0) }) {
            throw AppBundleValidationError.symlinkedAppBundle
        }
        let nestedApps = nested.filter { isAppBundle($0, manager: manager) }
        if nestedApps.count > 1 {
            throw AppBundleValidationError.multipleApps
        }
        guard let app = nestedApps.first else {
            throw AppBundleValidationError.appNotFound
        }
        return try validateContainment(app, in: extractionRoot)
    }

    public static func validate(
        appURL: URL,
        expectation: AppBundleExpectation,
        verifyCodeSignature: (URL) throws -> Void = SystemCodeSignatureVerifier.verify,
        architectureProvider: (URL) -> String? = SystemArchitectureProvider.architecture
    ) throws {
        guard !isSymbolicLink(appURL) else {
            throw AppBundleValidationError.symlinkedAppBundle
        }
        let manager = FileManager.default
        let bundleRoot = appURL.standardizedFileURL.resolvingSymlinksInPath()
        guard isAppBundle(appURL, manager: manager),
              let plistData = try? Data(contentsOf: appURL.appendingPathComponent("Contents/Info.plist")),
              let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any] else {
            throw AppBundleValidationError.appNotFound
        }
        let bundleID = plist["CFBundleIdentifier"] as? String ?? ""
        guard bundleID == expectation.bundleIdentifier else {
            throw AppBundleValidationError.invalidBundleIdentifier(bundleID)
        }
        let version = plist["CFBundleShortVersionString"] as? String ?? ""
        guard version == expectation.version else {
            throw AppBundleValidationError.versionMismatch(expected: expectation.version, actual: version)
        }
        guard let executableName = plist["CFBundleExecutable"] as? String, !executableName.isEmpty else {
            throw AppBundleValidationError.appNotFound
        }
        let executableURL = appURL.appendingPathComponent("Contents/MacOS/\(executableName)")
        let actualArchitecture = architectureProvider(executableURL)
        guard actualArchitecture == expectation.architecture else {
            throw AppBundleValidationError.architectureMismatch(
                expected: expectation.architecture,
                actual: actualArchitecture ?? "unknown"
            )
        }
        try validateSymlinks(in: appURL, bundleRoot: bundleRoot, manager: manager)
        do {
            try verifyCodeSignature(appURL)
        } catch let error as AppBundleValidationError {
            throw error
        } catch {
            throw AppBundleValidationError.codeSignatureInvalid(String(describing: error))
        }
    }

    private static func isAppBundle(_ url: URL, manager: FileManager) -> Bool {
        guard url.pathExtension == "app", !isSymbolicLink(url) else { return false }
        var isDirectory = ObjCBool(false)
        return manager.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    private static func isSymbolicLink(_ url: URL) -> Bool {
        if let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey]), values.isSymbolicLink == true {
            return true
        }
        return (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil
    }

    private static func validateContainment(_ url: URL, in extractionRoot: URL) throws -> URL {
        let resolvedRoot = extractionRoot.standardizedFileURL.resolvingSymlinksInPath().path
        let resolvedURL = url.standardizedFileURL.resolvingSymlinksInPath().path
        let prefix = resolvedRoot.hasSuffix("/") ? resolvedRoot : resolvedRoot + "/"
        guard resolvedURL.hasPrefix(prefix), resolvedURL != resolvedRoot else {
            throw AppBundleValidationError.appOutsideExtractionRoot
        }
        return url
    }

    private static func validateSymlinks(in appURL: URL, bundleRoot: URL, manager: FileManager) throws {
        let rootPath = bundleRoot.path
        guard let enumerator = manager.enumerator(
            at: appURL,
            includingPropertiesForKeys: [.isSymbolicLinkKey],
            options: [],
            errorHandler: nil
        ) else {
            return
        }
        for case let item as URL in enumerator {
            let values = try? item.resourceValues(forKeys: [.isSymbolicLinkKey])
            guard values?.isSymbolicLink == true else { continue }
            let rawDestination = try manager.destinationOfSymbolicLink(atPath: item.path)
            let target: URL
            if rawDestination.hasPrefix("/") {
                target = URL(fileURLWithPath: rawDestination)
            } else {
                target = item.deletingLastPathComponent().appendingPathComponent(rawDestination)
            }
            let resolved = target.standardizedFileURL.resolvingSymlinksInPath().path
            guard resolved == rootPath || resolved.hasPrefix(rootPath + "/") else {
                throw AppBundleValidationError.symlinkEscapesBundle(item.path)
            }
        }
    }
}

enum ProcessRunner {
    struct Result {
        let status: Int32
        let output: Data
    }

    static func run(executable: String, arguments: [String]) throws -> Result {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return Result(status: process.terminationStatus, output: data)
    }
}
