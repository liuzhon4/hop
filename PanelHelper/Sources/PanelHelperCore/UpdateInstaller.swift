import Foundation

public enum InstallObstacle: Equatable, Sendable {
    case translocated
    case notWritable(String)

    public var message: String {
        switch self {
        case .translocated:
            return "轻跳正从 App Translocation 运行（例如直接从“下载”打开）。请先把 轻跳.app 移到“应用程序”文件夹，再重新打开后更新。"
        case .notWritable(let path):
            return "无法自动替换：轻跳所在位置不可写（\(path)）。请把 轻跳.app 移到“应用程序”文件夹，或在 Finder 中手动替换。"
        }
    }
}

public enum InstallObstacleDetector {
    public static func detect(
        appURL: URL,
        isWritable: (URL) -> Bool,
        isReadOnlyVolume: (URL) -> Bool
    ) -> InstallObstacle? {
        if appURL.path.contains("/AppTranslocation/") {
            return .translocated
        }
        let parent = appURL.deletingLastPathComponent()
        if isReadOnlyVolume(parent) || !isWritable(parent) {
            return .notWritable(parent.path)
        }
        return nil
    }
}

public enum ShellQuote {
    public static func quote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

public final class InstallCancellation: @unchecked Sendable {
    private enum State {
        case active
        case cancelled
        case committed
    }

    private let lock = NSLock()
    private var state: State = .active

    public init() {}

    @discardableResult
    public func cancel() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard state == .active else { return false }
        state = .cancelled
        return true
    }

    public var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return state == .cancelled
    }

    func commit() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard state == .active else { return false }
        state = .committed
        return true
    }
}

public struct InstallPlan: Equatable, Sendable {
    public let appURL: URL
    public let stagingDirectory: URL
    public let stagedAppURL: URL
    public let backupURL: URL
    public let scriptURL: URL
    public let parentPID: Int32

    private init(
        appURL: URL,
        stagingDirectory: URL,
        stagedAppURL: URL,
        backupURL: URL,
        scriptURL: URL,
        parentPID: Int32
    ) {
        self.appURL = appURL
        self.stagingDirectory = stagingDirectory
        self.stagedAppURL = stagedAppURL
        self.backupURL = backupURL
        self.scriptURL = scriptURL
        self.parentPID = parentPID
    }

    public static func make(appURL: URL, parentPID: Int32, uuid: UUID = UUID()) -> InstallPlan {
        let parent = appURL.deletingLastPathComponent()
        let token = uuid.uuidString.lowercased()
        let staging = parent.appendingPathComponent(".hop-update-\(token)", isDirectory: true)
        return InstallPlan(
            appURL: appURL,
            stagingDirectory: staging,
            stagedAppURL: staging.appendingPathComponent("轻跳.app", isDirectory: true),
            backupURL: parent.appendingPathComponent(".hop-update-backup-\(token).app", isDirectory: true),
            scriptURL: staging.appendingPathComponent("install.sh"),
            parentPID: parentPID
        )
    }

    public func withStagedAppURL(_ url: URL) -> InstallPlan {
        InstallPlan(
            appURL: appURL,
            stagingDirectory: stagingDirectory,
            stagedAppURL: url,
            backupURL: backupURL,
            scriptURL: scriptURL,
            parentPID: parentPID
        )
    }

    public static func script(for plan: InstallPlan) -> String {
        """
        #!/bin/sh
        # args: parentPID app stagedApp backup stagingDir
        OPEN_CMD="${HOP_OPEN_CMD:-/usr/bin/open}"
        MAX_TICKS="${HOP_WAIT_TICKS:-300}"
        pid="$1"
        app="$2"
        staged="$3"
        backup="$4"
        staging="$5"
        i=0
        while kill -0 "$pid" 2>/dev/null; do
          i=$((i+1))
          [ "$i" -gt "$MAX_TICKS" ] && exit 1
          sleep 0.1
        done
        rm -rf "$backup"
        mv "$app" "$backup" || exit 1
        if mv "$staged" "$app"; then
          xattr -dr com.apple.quarantine "$app" >/dev/null 2>&1 || true
          "$OPEN_CMD" -n "$app"
          rm -rf "$backup" "$staging" >/dev/null 2>&1 || true
        else
          mv "$backup" "$app" >/dev/null 2>&1 || true
          "$OPEN_CMD" -n "$app" >/dev/null 2>&1 || true
          rm -rf "$staging" >/dev/null 2>&1 || true
          exit 1
        fi

        """
    }
}

public enum UpdateInstallError: Error, Equatable, Sendable {
    case unsafeArchiveEntry(String)
    case digestMismatch
    case missingSignature
    case signatureInvalid
    case verificationFailed(String)
    case extractionFailed(String)
    case helperLaunchFailed(String)
}

public struct UpdateInstallerDependencies: Sendable {
    public var listArchiveEntries: @Sendable (URL) throws -> [String]
    public var extract: @Sendable (URL, URL) throws -> Void
    public var verifyCodeSignature: @Sendable (URL) throws -> Void
    public var architecture: @Sendable (URL) -> String?
    public var launchHelper: @Sendable (URL, [String]) throws -> Void

    public init(
        listArchiveEntries: @escaping @Sendable (URL) throws -> [String],
        extract: @escaping @Sendable (URL, URL) throws -> Void,
        verifyCodeSignature: @escaping @Sendable (URL) throws -> Void,
        architecture: @escaping @Sendable (URL) -> String?,
        launchHelper: @escaping @Sendable (URL, [String]) throws -> Void
    ) {
        self.listArchiveEntries = listArchiveEntries
        self.extract = extract
        self.verifyCodeSignature = verifyCodeSignature
        self.architecture = architecture
        self.launchHelper = launchHelper
    }

    public static let live = UpdateInstallerDependencies(
        listArchiveEntries: { zipURL in
            let result = try ProcessRunner.run(executable: "/usr/bin/unzip", arguments: ["-Z1", zipURL.path])
            guard result.status == 0 else {
                let output = String(data: result.output, encoding: .utf8) ?? "unzip failed"
                throw UpdateInstallError.extractionFailed(output)
            }
            let output = String(data: result.output, encoding: .utf8) ?? ""
            return output.split(whereSeparator: { $0.isNewline }).map(String.init).filter { !$0.isEmpty }
        },
        extract: { zipURL, stagingURL in
            let result = try ProcessRunner.run(
                executable: "/usr/bin/ditto",
                arguments: ["-x", "-k", zipURL.path, stagingURL.path]
            )
            guard result.status == 0 else {
                let output = String(data: result.output, encoding: .utf8) ?? "ditto failed"
                throw UpdateInstallError.extractionFailed(output)
            }
        },
        verifyCodeSignature: { appURL in
            try SystemCodeSignatureVerifier.verify(appURL)
        },
        architecture: { executableURL in
            SystemArchitectureProvider.architecture(ofExecutableAt: executableURL)
        },
        launchHelper: { scriptURL, arguments in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = [scriptURL.path] + arguments
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
        }
    )
}

public final class UpdateInstaller: Sendable {
    private let dependencies: UpdateInstallerDependencies

    public init(dependencies: UpdateInstallerDependencies = .live) {
        self.dependencies = dependencies
    }

    public func install(
        downloaded: DownloadedUpdate,
        release: ReleaseInfo,
        plan: InstallPlan,
        expectation: AppBundleExpectation,
        publicKeyBase64: String?,
        cancellation: InstallCancellation? = nil
    ) throws {
        let manager = FileManager.default
        let zipURL = downloaded.zipURL

        if cancellation?.isCancelled == true {
            throw CancellationError()
        }

        let actualDigest = try PayloadVerifier.sha256Hex(ofFileAt: zipURL)
        guard actualDigest.lowercased() == release.asset.sha256.lowercased() else {
            throw UpdateInstallError.digestMismatch
        }

        if let publicKeyBase64, !publicKeyBase64.isEmpty {
            guard let signatureFileURL = downloaded.signatureFileURL else {
                throw UpdateInstallError.missingSignature
            }
            let signature = try Data(contentsOf: signatureFileURL)
            let payload = try Data(contentsOf: zipURL)
            guard PayloadVerifier.verifyEd25519(signature: signature, payload: payload, publicKeyBase64: publicKeyBase64) else {
                throw UpdateInstallError.signatureInvalid
            }
        }

        let entries = try dependencies.listArchiveEntries(zipURL)
        if let unsafeEntry = entries.first(where: { !ArchivePathValidator.isSafeEntry($0) }) {
            throw UpdateInstallError.unsafeArchiveEntry(unsafeEntry)
        }
        if cancellation?.isCancelled == true {
            throw CancellationError()
        }

        try? manager.removeItem(at: plan.stagingDirectory)
        try manager.createDirectory(
            at: plan.stagingDirectory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )

        do {
            do {
                try dependencies.extract(zipURL, plan.stagingDirectory)
            } catch {
                throw UpdateInstallError.extractionFailed(String(describing: error))
            }

            let locatedApp: URL
            do {
                locatedApp = try AppBundleValidator.locateApp(in: plan.stagingDirectory)
            } catch {
                throw UpdateInstallError.verificationFailed(String(describing: error))
            }

            do {
                try AppBundleValidator.validate(
                    appURL: locatedApp,
                    expectation: expectation,
                    verifyCodeSignature: dependencies.verifyCodeSignature,
                    architectureProvider: dependencies.architecture
                )
            } catch {
                throw UpdateInstallError.verificationFailed(String(describing: error))
            }

            let finalPlan = plan.withStagedAppURL(locatedApp)
            let script = InstallPlan.script(for: finalPlan)
            try script.write(to: finalPlan.scriptURL, atomically: true, encoding: .utf8)
            try? manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: finalPlan.scriptURL.path)

            if let cancellation, !cancellation.commit() {
                throw CancellationError()
            }

            let arguments = [
                "\(finalPlan.parentPID)",
                finalPlan.appURL.path,
                locatedApp.path,
                finalPlan.backupURL.path,
                finalPlan.stagingDirectory.path
            ]
            do {
                try dependencies.launchHelper(finalPlan.scriptURL, arguments)
            } catch {
                throw UpdateInstallError.helperLaunchFailed(String(describing: error))
            }
        } catch {
            try? manager.removeItem(at: plan.stagingDirectory)
            throw error
        }
    }
}
