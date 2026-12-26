import Foundation
import PanelHelperCore

@main
struct UpdateHarness {
    static func main() {
        do {
            try run()
        } catch {
            FileHandle.standardError.write(Data("ERROR: \(describe(error))\n".utf8))
            exit(1)
        }
    }

    private static func run() throws {
        let args = Array(CommandLine.arguments.dropFirst())
        guard let command = args.first else {
            usage()
            exit(2)
        }
        switch command {
        case "verify":
            guard args.count == 8 else { usage(); exit(2) }
            try verify(
                zipPath: args[1],
                signaturePath: args[2],
                releaseVersion: args[3],
                publicKeyBase64: args[4],
                expectedBundleID: args[5],
                expectedVersion: args[6],
                expectedArchitecture: args[7]
            )
            print("VERIFY OK")
        case "install":
            guard args.count == 9 else { usage(); exit(2) }
            try install(
                zipPath: args[1],
                signaturePath: args[2],
                releaseVersion: args[3],
                publicKeyBase64: args[4],
                expectedBundleID: args[5],
                expectedVersion: args[6],
                expectedArchitecture: args[7],
                installedAppPath: args[8]
            )
            print("HELPER LAUNCHED")
        default:
            usage()
            exit(2)
        }
    }

    private static func usage() {
        FileHandle.standardError.write(Data("""
        usage:
          UpdateHarness verify <zip> <sig-or--> <release-version> <public-key-base64> <expected-bundle-id> <expected-version> <expected-arch>
          UpdateHarness install <zip> <sig-or--> <release-version> <public-key-base64> <expected-bundle-id> <expected-version> <expected-arch> <installed-app-path>

        """.utf8))
    }

    private static func verify(
        zipPath: String,
        signaturePath: String,
        releaseVersion: String,
        publicKeyBase64: String,
        expectedBundleID: String,
        expectedVersion: String,
        expectedArchitecture: String
    ) throws {
        let manager = FileManager.default
        let zipURL = URL(fileURLWithPath: zipPath)
        let signatureURL = signaturePath == "-" ? nil : URL(fileURLWithPath: signaturePath)
        let digest = try PayloadVerifier.sha256Hex(ofFileAt: zipURL)
        let release = try makeRelease(
            zipURL: zipURL,
            signatureURL: signatureURL,
            releaseVersion: releaseVersion,
            digest: digest
        )

        if !publicKeyBase64.isEmpty {
            guard let signatureURL else {
                throw UpdateInstallError.missingSignature
            }
            let signature = try Data(contentsOf: signatureURL)
            let payload = try Data(contentsOf: zipURL)
            guard PayloadVerifier.verifyEd25519(signature: signature, payload: payload, publicKeyBase64: publicKeyBase64) else {
                throw UpdateInstallError.signatureInvalid
            }
        }

        let (listStatus, listOutput) = try runProcess("/usr/bin/unzip", ["-Z1", zipURL.path])
        guard listStatus == 0 else {
            throw UpdateInstallError.extractionFailed("unzip -Z1 failed")
        }
        let entries = String(data: listOutput, encoding: .utf8)?
            .split(whereSeparator: { $0.isNewline })
            .map(String.init)
            .filter { !$0.isEmpty } ?? []
        if let unsafeEntry = entries.first(where: { !ArchivePathValidator.isSafeEntry($0) }) {
            throw UpdateInstallError.unsafeArchiveEntry(unsafeEntry)
        }

        let extractionRoot = manager.temporaryDirectory
            .appendingPathComponent("HopUpdateVerify-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: extractionRoot, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: extractionRoot) }
        let (dittoStatus, dittoOutput) = try runProcess("/usr/bin/ditto", ["-x", "-k", zipURL.path, extractionRoot.path])
        guard dittoStatus == 0 else {
            throw UpdateInstallError.extractionFailed(String(data: dittoOutput, encoding: .utf8) ?? "ditto failed")
        }

        let appURL = try AppBundleValidator.locateApp(in: extractionRoot)
        let expectation = AppBundleExpectation(
            bundleIdentifier: expectedBundleID,
            version: expectedVersion,
            architecture: expectedArchitecture
        )
        try AppBundleValidator.validate(appURL: appURL, expectation: expectation)
        _ = release
    }

    private static func install(
        zipPath: String,
        signaturePath: String,
        releaseVersion: String,
        publicKeyBase64: String,
        expectedBundleID: String,
        expectedVersion: String,
        expectedArchitecture: String,
        installedAppPath: String
    ) throws {
        let zipURL = URL(fileURLWithPath: zipPath)
        let signatureURL = signaturePath == "-" ? nil : URL(fileURLWithPath: signaturePath)
        let digest = try PayloadVerifier.sha256Hex(ofFileAt: zipURL)
        let release = try makeRelease(
            zipURL: zipURL,
            signatureURL: signatureURL,
            releaseVersion: releaseVersion,
            digest: digest
        )
        let downloaded = DownloadedUpdate(zipURL: zipURL, signatureFileURL: signatureURL)
        let plan = InstallPlan.make(
            appURL: URL(fileURLWithPath: installedAppPath),
            parentPID: getpid()
        )
        let expectation = AppBundleExpectation(
            bundleIdentifier: expectedBundleID,
            version: expectedVersion,
            architecture: expectedArchitecture
        )
        try UpdateInstaller().install(
            downloaded: downloaded,
            release: release,
            plan: plan,
            expectation: expectation,
            publicKeyBase64: publicKeyBase64
        )
    }

    private static func makeRelease(
        zipURL: URL,
        signatureURL: URL?,
        releaseVersion: String,
        digest: String
    ) throws -> ReleaseInfo {
        guard let version = SemanticVersion(releaseVersion) else {
            throw UpdateInstallError.verificationFailed("invalid release version \(releaseVersion)")
        }
        let attributes = try FileManager.default.attributesOfItem(atPath: zipURL.path)
        let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
        let versionText = version.description
        guard let downloadURL = URL(string: "https://github.com/liuzhon4/hop/releases/download/v\(versionText)/Hop-\(versionText).zip"),
              let pageURL = URL(string: "https://github.com/liuzhon4/hop/releases/tag/v\(versionText)") else {
            throw UpdateInstallError.verificationFailed("invalid release URL")
        }
        let asset = ReleaseAsset(
            name: "Hop-\(versionText).zip",
            size: size,
            downloadURL: downloadURL,
            sha256: digest,
            signatureURL: signatureURL
        )
        return ReleaseInfo(
            version: version,
            tagName: "v\(versionText)",
            title: "轻跳 Hop v\(versionText)",
            notes: "",
            releasePageURL: pageURL,
            publishedAt: nil,
            asset: asset
        )
    }

    private static func runProcess(_ executable: String, _ arguments: [String]) throws -> (Int32, Data) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, data)
    }

    private static func describe(_ error: Error) -> String {
        if let installError = error as? UpdateInstallError {
            switch installError {
            case .unsafeArchiveEntry(let entry): return "unsafe archive entry: \(entry)"
            case .digestMismatch: return "digest mismatch"
            case .missingSignature: return "missing signature"
            case .signatureInvalid: return "signature invalid"
            case .verificationFailed(let detail): return "verification failed: \(detail)"
            case .extractionFailed(let detail): return "extraction failed: \(detail)"
            case .helperLaunchFailed(let detail): return "helper launch failed: \(detail)"
            }
        }
        return String(describing: error)
    }
}
