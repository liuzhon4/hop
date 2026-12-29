import CryptoKit
import Foundation
import PanelHelperCore
import PanelProbeCore

func expect(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
    if try !condition() { throw TestFailure(description: message) }
}

func expectEqual<T: Equatable>(_ actual: T, _ expected: T, _ message: String) throws {
    if actual != expected {
        throw TestFailure(description: "\(message): got \(actual), expected \(expected)")
    }
}

func expectThrows(_ message: String, _ body: () throws -> Void) throws {
    do {
        try body()
        throw TestFailure(description: "\(message): expected error")
    } catch is TestFailure {
        throw TestFailure(description: "\(message): expected error")
    } catch {}
}

struct TestFailure: Error, CustomStringConvertible {
    let description: String
}

final class StubURLProtocol: URLProtocol {
    static let lock = NSLock()
    nonisolated(unsafe) static var responses: [String: (status: Int, headers: [String: String], body: Data)] = [:]

    static func set(_ value: [String: (status: Int, headers: [String: String], body: Data)]) {
        lock.lock()
        responses = value
        lock.unlock()
    }

    static func response(for url: String) -> (status: Int, headers: [String: String], body: Data)? {
        lock.lock()
        defer { lock.unlock() }
        return responses[url]
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url?.absoluteString, let entry = Self.response(for: url) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: entry.status,
            httpVersion: "HTTP/1.1",
            headerFields: entry.headers
        )!
        if (300..<400).contains(entry.status), let location = entry.headers["Location"], let newURL = URL(string: location) {
            var newRequest = request
            newRequest.url = newURL
            client?.urlProtocol(self, wasRedirectedTo: newRequest, redirectResponse: response)
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: entry.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

final class ProgressRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Double] = []

    func record(_ value: Double) {
        lock.lock()
        values.append(value)
        lock.unlock()
    }

    var last: Double? {
        lock.lock()
        defer { lock.unlock() }
        return values.last
    }
}

final class AsyncResultBox<T>: @unchecked Sendable {
    var value: T?
    var error: Error?
}

final class MutableBox<T>: @unchecked Sendable {
    var value: T
    init(_ value: T) { self.value = value }
}

final class FakeFrontmostProvider: FrontmostProviding {
    var app: FrontmostApplication?
    func frontmost() -> FrontmostApplication? { app }
}

final class FakePanelObserver: PanelObserving {
    var observation: PanelObservation?
    var observedCount = 0
    func observe(frontmostProcessIdentifier: Int32, bundleIdentifier: String) -> PanelObservation? {
        observedCount += 1
        return observation
    }
}

final class FakeExecutor: NavigationExecuting {
    var calls: [(observation: PanelObservation, folder: URL)] = []
    var outcomes: [NavigationOutcome] = []
    func navigate(observation: PanelObservation, targetFolder: URL) -> NavigationOutcome {
        calls.append((observation, targetFolder))
        return outcomes.removeFirst()
    }
}

func sampleDirectory(_ path: String, selectedRows: Int = 0) -> ExternalDirectoryEvidence {
    ExternalDirectoryEvidence.derive(
        itemURLs: ["\(path)/item.txt"],
        selectedItemURLs: [],
        selectedRowCount: selectedRows,
        rowCount: 1,
        listViewPresent: true,
        wherePopupValue: URL(fileURLWithPath: path).lastPathComponent
    )
}

func sampleObservation(directoryPath: String = "/tmp/start", tokenNonce: String = "n1") -> PanelObservation {
    PanelObservation(
        token: GenerationToken(
            hostInstanceID: "external:com.apple.TextEdit:boot",
            processIdentifier: 42,
            generation: 100,
            panelNonce: tokenNonce
        ),
        bundleIdentifier: "com.apple.TextEdit",
        processIdentifier: 42,
        appName: "TextEdit",
        windowNumber: 100,
        frame: CGRect(x: 300, y: 200, width: 400, height: 300),
        directory: sampleDirectory(directoryPath)
    )
}

func outcome(_ state: NavigationOutcomeState, _ reason: String = "r") -> NavigationOutcome {
    NavigationOutcome(
        state: state,
        reason: reason,
        goToPostCount: state == .succeeded || state == .unverified ? 1 : 0,
        returnDownPostCount: state == .succeeded || state == .unverified ? 1 : 0,
        returnUpPostCount: state == .succeeded || state == .unverified ? 1 : 0
    )
}

@main
enum PanelHelperCoreTests {
    static func main() {
        let tests: [(String, () throws -> Void)] = [
            ("settings store persists and env overrides folder", testSettings),
            ("folder inspector distinguishes ok empty missing", testFolderInspector),
            ("log redactor hides full paths by default", testRedactor),
            ("floating layout places below and clamps", testLayoutBelow),
            ("floating layout flips above near bottom", testLayoutAbove),
            ("floating layout clamps horizontally", testLayoutClamp),
            ("floating content states", testFloatingContent),
            ("detector observes arbitrary bundles structurally and deduplicates", testDetector),
            ("coordinator guards permission folder and target", testCoordinatorGuards),
            ("coordinator runs executor once and logs redacted", testCoordinatorRun),
            ("coordinator blocks consumed token with zero execution", testCoordinatorConsumedToken),
            ("state snapshot round trips and writes", testStateSnapshot),
            ("settings decode legacy and toggle auto disabled", testSettingsP2),
            ("detector filters disabled bundles", testDetectorFilter),
            ("auto locate policy decisions", testAutoPolicy),
            ("attempted token store persists and caps", testAttemptedStore),
            ("stats store records and persists", testStatsStore),
            ("floating layout secondary display and fullscreen", testLayoutMultiScreen),
            ("symlink and readonly folder handling", testSymlinkReadOnly),
            ("settings p3 defaults and source/onboarding toggles", testSettingsP3),
            ("finder path resolver selects deepest directory chain", testFinderPathResolver),
            ("shared folder bridge publishes and validates directories", testSharedFolderBridge),
            ("folder source resolver modes and fallback", testFolderSourceResolver),
            ("login item coordinator toggles and handles failure", testLoginItemCoordinator),
            ("state snapshot round trips p3 fields", testStateSnapshotP3),
            ("confirm prompt states and dynamic target", testConfirmPrompt),
            ("finder target resolution returns all windows", testFinderTargets),
            ("accessibility permission targets stay per app", testAccessibilityPermissionTargets),
            ("accessibility status and launch guide policy", testAccessibilityStatusAndLaunchGuidePolicy),
            ("settings update fields default and migrate", testHelperSettingsUpdateFields),
            ("semantic version parses and compares", testSemanticVersion),
            ("github release decoder validates metadata", testGitHubReleaseDecoder),
            ("github release asset decoding", testGitHubReleaseAssetDecoding),
            ("release notes markdown and link policy", testReleaseNotesMarkdown),
            ("payload verifier sha256 and ed25519", testPayloadVerifier),
            ("archive path and app bundle validation", testArchivePathAndBundleValidation),
            ("update state policy and launch presentation", testUpdateStatePolicyAndLaunchPresentation),
            ("install obstacle shell quote and script", testInstallObstacleShellQuoteAndScript),
            ("install script execution swap rollback timeout", testInstallScriptExecution),
            ("download host policy and downloader", testDownloadHostPolicyAndDownloader),
            ("update installer pipeline", testUpdateInstallerPipeline),
            ("app signature classification", testAppSignatureClassification),
            ("system settings launch always opens pane", testSystemSettingsLaunchAlwaysOpensPane),
            ("update evaluator schedule and alert policy", testUpdateEvaluatorScheduleAndAlertPolicy),
            ("state snapshot round trips prompt fields", testStateSnapshotPrompt)
        ]
        var failures = 0
        for (name, test) in tests {
            do {
                try test()
                print("PASS \(name)")
            } catch {
                failures += 1
                print("FAIL \(name): \(error)")
            }
        }
        if failures > 0 {
            print("\(failures) test(s) failed")
            exit(1)
        }
        print("\(tests.count) tests passed")
    }

    static func testSettings() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("helper-settings-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SettingsStore(directory: root)
        var settings = store.load()
        try expect(settings.currentFolderPath == nil, "new settings empty")
        try expect(!settings.logDetailedPaths, "detailed logging off by default")
        let target = root.appendingPathComponent("target", isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        settings = try store.setCurrentFolder(target)
        try expectEqual(settings.currentFolderPath, target.standardizedFileURL.resolvingSymlinksInPath().path, "saved folder")
        try expectEqual(store.load().currentFolderPath, settings.currentFolderPath, "reloaded folder")
        let override = try store.folderURL(environment: ["PANEL_HELPER_FOLDER": "/tmp/override-folder"])
        try expectEqual(override?.path, URL(fileURLWithPath: "/tmp/override-folder").standardizedFileURL.resolvingSymlinksInPath().path, "env override")
        let stored = try store.folderURL(environment: [:])
        try expectEqual(stored?.path, target.standardizedFileURL.resolvingSymlinksInPath().path, "stored folder")
    }

    static func testFolderInspector() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("helper-folder-\(UUID().uuidString)", isDirectory: true)
        let unreadable = root.appendingPathComponent("unreadable", isDirectory: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: unreadable.path)
            try? FileManager.default.removeItem(at: root)
        }
        try expectEqual(FolderInspector.inspect(root), .missing, "missing folder")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try expectEqual(FolderInspector.inspect(root), .empty, "empty folder")
        FileManager.default.createFile(atPath: root.appendingPathComponent("file.txt").path, contents: Data("x".utf8))
        try expectEqual(FolderInspector.inspect(root), .ok, "non-empty folder")

        try FileManager.default.createDirectory(at: unreadable, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: unreadable.path)
        try expectEqual(FolderInspector.inspect(unreadable), .missing, "unreadable folder is not treated as empty")
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: unreadable.path)
    }

    static func testRedactor() throws {
        let redacted = LogRedactor.path("/Users/alice/Documents/Project", detailed: false, homeDirectory: "/Users/alice")
        try expectEqual(redacted, "…/Project", "redacted path keeps only last component")
        let detailed = LogRedactor.path("/Users/alice/Documents/Project", detailed: true, homeDirectory: "/Users/alice")
        try expectEqual(detailed, "/Users/alice/Documents/Project", "detailed path unchanged")
        let logURL = FileManager.default.temporaryDirectory.appendingPathComponent("helper-log-\(UUID().uuidString).log")
        defer { try? FileManager.default.removeItem(at: logURL) }
        let logger = DiagnosticLogger(fileURL: logURL)
        logger.log("panel_detected", detail: "dir=\(LogRedactor.path("/Users/alice/Documents/Project", detailed: false, homeDirectory: "/Users/alice"))")
        let content = try String(contentsOf: logURL, encoding: .utf8)
        try expect(content.contains("panel_detected"), "log event written")
        try expect(content.contains("…/Project"), "redacted path logged")
        try expect(!content.contains("/Users/alice/Documents/Project"), "full path not logged by default")
    }

    static func testLayoutBelow() throws {
        let result = FloatingLayout.place(
            panelTopLeftFrame: CGRect(x: 300, y: 200, width: 400, height: 300),
            primaryHeight: 1000,
            screenFrames: [CGRect(x: 0, y: 0, width: 1000, height: 1000)],
            visibleFrames: [CGRect(x: 0, y: 0, width: 1000, height: 950)]
        )
        let topLeft = FloatingLayout.topLeftFrame(forAppKit: result, primaryHeight: 1000)
        try expectEqual(topLeft.origin.y, 508, "placed below panel with 8pt gap")
        try expectEqual(topLeft.origin.x, 304, "centered horizontally")
        try expectEqual(topLeft.size, FloatingLayout.defaultSize, "default size")
        try expectEqual(FloatingLayout.multiSize(targetCount: 1), FloatingLayout.defaultSize, "single target uses default size")
        try expectEqual(FloatingLayout.multiSize(targetCount: 2), CGSize(width: 392, height: 208), "two rows height")
        try expectEqual(FloatingLayout.multiSize(targetCount: 3), CGSize(width: 392, height: 250), "three rows height")
        try expectEqual(FloatingLayout.multiSize(targetCount: 5), CGSize(width: 392, height: 334), "five rows height")
        try expectEqual(FloatingLayout.multiSize(targetCount: 6), CGSize(width: 392, height: 334), "caps visible rows at five")
    }

    static func testLayoutAbove() throws {
        let result = FloatingLayout.place(
            panelTopLeftFrame: CGRect(x: 300, y: 700, width: 400, height: 280),
            primaryHeight: 1000,
            screenFrames: [CGRect(x: 0, y: 0, width: 1000, height: 1000)],
            visibleFrames: [CGRect(x: 0, y: 0, width: 1000, height: 950)]
        )
        let topLeft = FloatingLayout.topLeftFrame(forAppKit: result, primaryHeight: 1000)
        try expectEqual(topLeft.origin.y, 588, "flipped above panel when no room below")
    }

    static func testLayoutClamp() throws {
        let result = FloatingLayout.place(
            panelTopLeftFrame: CGRect(x: 800, y: 200, width: 150, height: 300),
            primaryHeight: 1000,
            screenFrames: [CGRect(x: 0, y: 0, width: 1000, height: 1000)],
            visibleFrames: [CGRect(x: 0, y: 0, width: 1000, height: 950)]
        )
        let topLeft = FloatingLayout.topLeftFrame(forAppKit: result, primaryHeight: 1000)
        try expectEqual(topLeft.origin.x, 600, "clamped to visible right margin")
    }

    static func testFloatingContent() throws {
        let observation = sampleObservation(directoryPath: "/tmp/start")
        let target = URL(fileURLWithPath: "/tmp/target")
        let hidden = FloatingContentBuilder.make(
            observation: nil, folderURL: target, folderCheck: .ok, axTrusted: true, isNavigating: false, message: nil
        )
        try expect(!hidden.visible, "no observation hides floating panel")

        let permission = FloatingContentBuilder.make(
            observation: observation, folderURL: target, folderCheck: .ok, axTrusted: false, isNavigating: false, message: nil
        )
        try expectEqual(permission.statusText, "需要辅助功能权限", "permission guidance")
        try expect(!permission.canLocate, "cannot locate without permission")

        let noFolder = FloatingContentBuilder.make(
            observation: observation, folderURL: nil, folderCheck: .missing, axTrusted: true, isNavigating: false, message: nil
        )
        try expectEqual(noFolder.statusText, "请先选择当前目录", "no folder status")
        try expect(!noFolder.canLocate, "cannot locate without folder")

        let empty = FloatingContentBuilder.make(
            observation: observation, folderURL: target, folderCheck: .empty, axTrusted: true, isNavigating: false, message: nil
        )
        try expectEqual(empty.statusText, "目录为空，仍可跳转", "empty folder status")
        try expect(empty.canLocate, "empty folder can locate")
        try expect(empty.canCopy, "empty folder can still copy path")

        let ready = FloatingContentBuilder.make(
            observation: observation, folderURL: target, folderCheck: .ok, axTrusted: true, isNavigating: false, message: nil
        )
        try expectEqual(ready.statusText, "可定位", "ready status")
        try expect(ready.canLocate && ready.canCopy, "ready actions available")

        let atTarget = FloatingContentBuilder.make(
            observation: sampleObservation(directoryPath: "/tmp/target"),
            folderURL: target, folderCheck: .ok, axTrusted: true, isNavigating: false, message: nil
        )
        try expectEqual(atTarget.statusText, "已在该目录", "already at target status")
        try expect(!atTarget.canLocate, "already at target disables locate")

        let navigating = FloatingContentBuilder.make(
            observation: observation, folderURL: target, folderCheck: .ok, axTrusted: true, isNavigating: true, message: nil
        )
        try expectEqual(navigating.statusText, "定位中…", "navigating status")
        try expect(!navigating.canLocate && !navigating.canCopy, "actions disabled while navigating")

        let failed = FloatingContentBuilder.make(
            observation: observation, folderURL: target, folderCheck: .ok, axTrusted: true, isNavigating: false, message: "定位未执行"
        )
        try expectEqual(failed.statusText, "定位未执行", "failure message shown")
        try expect(failed.canLocate, "manual retry still allowed after failure")

        let suppressed = FloatingContentBuilder.make(
            observation: observation, folderURL: target, folderCheck: .ok, axTrusted: true, isNavigating: false, message: "已定位到此目录", locateSuppressed: true
        )
        try expectEqual(suppressed.statusText, "已定位到此目录", "success message shown")
        try expect(!suppressed.canLocate, "locate suppressed after success for same token")
    }

    static func testDetector() throws {
        let frontmost = FakeFrontmostProvider()
        let observer = FakePanelObserver()
        let detector = PanelDetector(frontmostProvider: frontmost, observer: observer, helperBundleIdentifier: "com.liuzhon4.hop")
        var changes: [PanelObservation?] = []
        detector.onChange = { changes.append($0) }
        let observation = sampleObservation()

        frontmost.app = FrontmostApplication(processIdentifier: 42, bundleIdentifier: "com.anthropic.claudefordesktop", localizedName: "Claude")
        observer.observation = observation
        try expectEqual(detector.poll(), observation, "arbitrary app observation captured structurally")
        try expectEqual(detector.lastFrontmost?.bundleIdentifier, "com.anthropic.claudefordesktop", "frontmost app exposed for per-app permission checks")
        try expectEqual(observer.observedCount, 1, "observer called for arbitrary app")
        try expectEqual(changes.count, 1, "one change callback")
        try expectEqual(detector.poll(), observation, "same observation repeated")
        try expectEqual(changes.count, 1, "duplicate observation does not notify")
        try expectEqual(observer.observedCount, 2, "observer polls again but change is deduplicated")

        frontmost.app = FrontmostApplication(processIdentifier: 42, bundleIdentifier: "com.liuzhon4.hop", localizedName: "PanelHelper")
        try expect(detector.poll() == nil, "helper itself ignored")
        try expectEqual(detector.lastFrontmost?.bundleIdentifier, "com.liuzhon4.hop", "frontmost updates even when helper itself is ignored")
        try expectEqual(observer.observedCount, 2, "observer not called for helper")
        try expectEqual(changes.count, 2, "hide notifies for helper self")

        frontmost.app = FrontmostApplication(processIdentifier: 42, bundleIdentifier: "com.apple.TextEdit", localizedName: "TextEdit")
        observer.observation = sampleObservation(tokenNonce: "n2")
        try expectEqual(detector.poll()?.token, sampleObservation(tokenNonce: "n2").token, "new token observation captured")
        try expectEqual(changes.count, 3, "new token notifies")

        observer.observation = nil
        try expect(detector.poll() == nil, "panel disappearance clears observation")
        try expectEqual(changes.count, 4, "hide notifies")
    }

    static func testCoordinatorGuards() throws {
        let observation = sampleObservation(directoryPath: "/tmp/start")
        let target = URL(fileURLWithPath: "/tmp/target")

        let executor = FakeExecutor()
        var trusted = false
        let denied = NavigationCoordinator(executor: executor, axTrusted: { _ in trusted })
        let permission = denied.handleLocateClick(observation: observation, folderURL: target)
        try expectEqual(permission, .blockedPermission, "permission gate")
        try expectEqual(executor.calls.count, 0, "no execution without permission")

        trusted = true
        let noFolder = denied.handleLocateClick(observation: observation, folderURL: nil)
        try expectEqual(noFolder, .blockedNoFolder, "folder required")
        try expectEqual(executor.calls.count, 0, "no execution without folder")

        let emptyExecutor = FakeExecutor()
        emptyExecutor.outcomes = [outcome(.succeeded, "ok")]
        let empty = NavigationCoordinator(executor: emptyExecutor, axTrusted: { _ in true }, folderChecker: { _ in .empty })
        let emptyResult = empty.handleLocateClick(observation: observation, folderURL: target)
        guard case .completed(let emptyOutcome) = emptyResult else {
            throw TestFailure(description: "expected empty folder navigation to complete")
        }
        try expectEqual(emptyOutcome.state, .succeeded, "empty folder navigation succeeds")
        try expectEqual(emptyExecutor.calls.count, 1, "executor called once for empty folder")
        try expectEqual(emptyExecutor.calls[0].folder.path, target.standardizedFileURL.resolvingSymlinksInPath().path, "empty folder target passed")

        let missing = NavigationCoordinator(executor: executor, axTrusted: { _ in true }, folderChecker: { _ in .missing })
        let missingResult = missing.handleLocateClick(observation: observation, folderURL: target)
        try expectEqual(missingResult, .blockedNoFolder, "missing folder still blocked")
        try expectEqual(executor.calls.count, 0, "no execution for missing folder")

        let atTargetObservation = sampleObservation(directoryPath: "/tmp/target")
        let atTarget = NavigationCoordinator(executor: executor, axTrusted: { _ in true }, folderChecker: { _ in .ok })
        let atTargetResult = atTarget.handleLocateClick(observation: atTargetObservation, folderURL: target)
        try expectEqual(atTargetResult, .blockedAlreadyAtTarget, "alreadyAtTarget blocked")
        try expectEqual(executor.calls.count, 0, "no execution when already at target")

        let noPanel = atTarget.handleLocateClick(observation: nil, folderURL: target)
        try expectEqual(noPanel, .blockedNoPanel, "panel required")
        try expectEqual(executor.calls.count, 0, "no execution without panel")
    }

    static func testCoordinatorRun() throws {
        let observation = sampleObservation(directoryPath: "/tmp/start")
        let target = URL(fileURLWithPath: "/tmp/target")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("helper-coordinator-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let logURL = root.appendingPathComponent("log.txt")
        let logger = DiagnosticLogger(fileURL: logURL)
        let executor = FakeExecutor()
        executor.outcomes = [outcome(.succeeded, "ok")]
        let coordinator = NavigationCoordinator(
            executor: executor,
            axTrusted: { _ in true },
            folderChecker: { _ in .ok },
            logger: logger,
            detailedPaths: { false }
        )
        var stateChanges = 0
        coordinator.onStateChange = { stateChanges += 1 }
        let result = coordinator.handleLocateClick(observation: observation, folderURL: target)
        guard case .completed(let navOutcome) = result else {
            throw TestFailure(description: "expected completed result")
        }
        try expectEqual(navOutcome.state, .succeeded, "executor outcome returned")
        try expectEqual(executor.calls.count, 1, "executor called exactly once")
        try expectEqual(executor.calls[0].folder.path, target.standardizedFileURL.resolvingSymlinksInPath().path, "canonical target passed")
        try expectEqual(coordinator.lastOutcomeMessage, "已定位到此目录", "success message")
        try expect(stateChanges >= 2, "state changes for navigating and completion")
        try expect(!coordinator.isNavigating, "navigation finished")
        let logContent = (try? String(contentsOf: logURL, encoding: .utf8)) ?? ""
        try expect(logContent.contains("locate_start"), "start logged")
        try expect(logContent.contains("locate_result"), "result logged")
        try expect(!logContent.contains("/tmp/target"), "full path redacted by default")

        let failureExecutor = FakeExecutor()
        failureExecutor.outcomes = [outcome(.unverified, "uncertain")]
        let failureCoordinator = NavigationCoordinator(executor: failureExecutor, axTrusted: { _ in true }, folderChecker: { _ in .ok })
        let failureResult = failureCoordinator.handleLocateClick(observation: observation, folderURL: target)
        guard case .completed = failureResult else {
            throw TestFailure(description: "expected completed failure outcome")
        }
        try expectEqual(failureExecutor.calls.count, 1, "no automatic retry")
        try expectEqual(failureCoordinator.lastOutcomeMessage, "定位结果无法验证", "unverified message")
    }

    static func testSettingsP2() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("helper-settings-p2-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let legacy = "{\"currentFolderPath\":\"/tmp/x\",\"logDetailedPaths\":false}"
        try legacy.write(to: root.appendingPathComponent("settings.json"), atomically: true, encoding: .utf8)
        let store = SettingsStore(directory: root)
        let decoded = store.load()
        try expectEqual(decoded.currentFolderPath, "/tmp/x", "legacy folder decoded")
        try expect(decoded.autoLocateBundleIDs.isEmpty, "auto defaults empty")
        try expect(decoded.disabledBundleIDs.isEmpty, "disabled defaults empty")
        _ = try store.setAutoLocate(bundleIdentifier: "com.apple.TextEdit", enabled: true)
        var updated = try store.setAutoLocate(bundleIdentifier: "com.google.Chrome", enabled: true)
        try expectEqual(updated.autoLocateBundleIDs, ["com.apple.TextEdit", "com.google.Chrome"], "auto list persisted")
        updated = try store.setDisabled(bundleIdentifier: "com.apple.Safari", disabled: true)
        try expectEqual(updated.disabledBundleIDs, ["com.apple.Safari"], "disabled list persisted")
        updated = try store.clearAutoLocate()
        try expect(updated.autoLocateBundleIDs.isEmpty, "auto cleared")
        try expectEqual(updated.disabledBundleIDs, ["com.apple.Safari"], "disabled preserved after clear")
        try expectEqual(updated.currentFolderPath, "/tmp/x", "folder preserved")
    }

    static func testDetectorFilter() throws {
        let frontmost = FakeFrontmostProvider()
        let observer = FakePanelObserver()
        let detector = PanelDetector(frontmostProvider: frontmost, observer: observer, helperBundleIdentifier: "com.liuzhon4.hop")
        frontmost.app = FrontmostApplication(processIdentifier: 42, bundleIdentifier: "com.apple.TextEdit", localizedName: "TextEdit")
        observer.observation = sampleObservation()
        detector.bundleFilter = { $0 != "com.apple.TextEdit" }
        try expect(detector.poll() == nil, "disabled bundle ignored")
        try expectEqual(observer.observedCount, 0, "observer not called for disabled bundle")
        detector.bundleFilter = { _ in true }
        try expect(detector.poll() == sampleObservation(), "enabled bundle observed")
        try expectEqual(observer.observedCount, 1, "observer called once enabled")
    }

    static func testAutoPolicy() throws {
        let observation = sampleObservation(directoryPath: "/tmp/start")
        let folder = URL(fileURLWithPath: "/tmp/target")
        let tokenKey = AutoLocatePolicy.tokenKey(observation.token)
        var settings = HelperSettings(autoLocateBundleIDs: ["com.apple.TextEdit"])
        try expectEqual(AutoLocatePolicy.decide(observation: observation, folderURL: folder, folderCheck: .ok, axTrusted: true, settings: settings, attemptedTokenKeys: []), .trigger, "ready triggers")
        try expectEqual(AutoLocatePolicy.decide(observation: observation, folderURL: folder, folderCheck: .ok, axTrusted: true, settings: settings, attemptedTokenKeys: [tokenKey]), .skipAlreadyAttempted, "token attempted once")
        try expectEqual(AutoLocatePolicy.decide(observation: observation, folderURL: folder, folderCheck: .ok, axTrusted: true, settings: HelperSettings(), attemptedTokenKeys: []), .skipNotEnabled, "auto opt-in required")
        settings.disabledBundleIDs = ["com.apple.TextEdit"]
        try expectEqual(AutoLocatePolicy.decide(observation: observation, folderURL: folder, folderCheck: .ok, axTrusted: true, settings: settings, attemptedTokenKeys: []), .skipAppDisabled, "disabled app skipped")
        settings.disabledBundleIDs = []
        try expectEqual(AutoLocatePolicy.decide(observation: observation, folderURL: folder, folderCheck: .ok, axTrusted: false, settings: settings, attemptedTokenKeys: []), .skipPermission, "permission skip")
        try expectEqual(AutoLocatePolicy.decide(observation: observation, folderURL: nil, folderCheck: .missing, axTrusted: true, settings: settings, attemptedTokenKeys: []), .skipFolderMissing, "missing folder skip")
        try expectEqual(AutoLocatePolicy.decide(observation: observation, folderURL: folder, folderCheck: .empty, axTrusted: true, settings: settings, attemptedTokenKeys: []), .trigger, "empty folder triggers")
        let atTarget = sampleObservation(directoryPath: "/tmp/target")
        try expectEqual(AutoLocatePolicy.decide(observation: atTarget, folderURL: folder, folderCheck: .ok, axTrusted: true, settings: settings, attemptedTokenKeys: []), .skipAlreadyAtTarget, "already at target skip")
        try expectEqual(AutoLocatePolicy.decide(observation: atTarget, folderURL: folder, folderCheck: .empty, axTrusted: true, settings: settings, attemptedTokenKeys: []), .skipAlreadyAtTarget, "empty current folder still skips")
        try expectEqual(AutoLocatePolicy.decide(observation: nil, folderURL: folder, folderCheck: .ok, axTrusted: true, settings: settings, attemptedTokenKeys: []), .skipNoPanel, "no panel skip")
    }

    static func testAttemptedStore() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("helper-attempted-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AttemptedTokenStore(directory: root, maximumCount: 3)
        let token = sampleObservation().token
        try expect(!store.contains(token), "token starts unattempted")
        store.record(token)
        try expect(store.contains(token), "recorded token found")
        let reloaded = AttemptedTokenStore(directory: root, maximumCount: 3)
        try expect(reloaded.contains(token), "persisted across reload")
        for index in 0..<4 {
            _ = index
            let extra = GenerationToken(hostInstanceID: "external:com.apple.TextEdit:boot", processIdentifier: 42, generation: 100 + index, panelNonce: "extra-\(index)")
            store.record(extra)
        }
        try expectEqual(store.allKeys.count, 3, "bounded to maximum")
        try expect(!store.contains(token), "oldest token evicted")
    }

    static func testStatsStore() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("helper-stats-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = StatsStore(directory: root)
        var stats = store.load()
        try expect(stats.bundles.isEmpty, "stats start empty")
        stats.recordNavigation(bundleIdentifier: "com.apple.TextEdit", trigger: "manual", state: .succeeded)
        stats.recordNavigation(bundleIdentifier: "com.apple.TextEdit", trigger: "auto", state: .succeeded)
        stats.recordNavigation(bundleIdentifier: "com.apple.TextEdit", trigger: "auto", state: .aborted)
        stats.recordAutoSkip(bundleIdentifier: "com.apple.TextEdit", reason: "already_at_target")
        stats.recordCopy(bundleIdentifier: "com.apple.TextEdit")
        store.save(stats)
        let loaded = store.load()
        let text = loaded.summaryText()
        try expect(text.contains("com.apple.TextEdit"), "summary names bundle")
        try expect(text.contains("手动: 尝试 1 成功 1"), "manual counts")
        try expect(text.contains("自动: 尝试 2 成功 1"), "auto counts")
        try expect(text.contains("already_at_target=1"), "skip reason counted")
        try expect(text.contains("复制路径: 1"), "copy counted")
    }

    static func testLayoutMultiScreen() throws {
        let primaryFrame = CGRect(x: 0, y: 0, width: 3440, height: 1440)
        let primaryVisible = CGRect(x: 0, y: 90, width: 3440, height: 1320)
        let secondaryFrame = CGRect(x: -3168, y: -93, width: 1728, height: 1117)
        let secondaryVisible = CGRect(x: -3168, y: -93, width: 1728, height: 1085)
        let result = FloatingLayout.place(
            panelTopLeftFrame: CGRect(x: -2744, y: 608, width: 880, height: 448),
            primaryHeight: 1440,
            screenFrames: [primaryFrame, secondaryFrame],
            visibleFrames: [primaryVisible, secondaryVisible]
        )
        let topLeft = FloatingLayout.topLeftFrame(forAppKit: result, primaryHeight: 1440)
        try expectEqual(topLeft.origin.x, -2500, "centered on secondary display")
        try expectEqual(topLeft.origin.y, 1064, "placed below panel on secondary display")
        try expectEqual(result.origin.y, 272, "converted to AppKit bottom-left coordinates")

        let fullscreenVisible = secondaryFrame
        let fullResult = FloatingLayout.place(
            panelTopLeftFrame: CGRect(x: -2744, y: 608, width: 880, height: 448),
            primaryHeight: 1440,
            screenFrames: [primaryFrame, secondaryFrame],
            visibleFrames: [primaryVisible, fullscreenVisible]
        )
        let fullTopLeft = FloatingLayout.topLeftFrame(forAppKit: fullResult, primaryHeight: 1440)
        try expectEqual(fullTopLeft.origin.y, 1064, "fullscreen visible frame still places below")
    }

    static func testSymlinkReadOnly() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("helper-paths-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.appendingPathComponent("readonly").path)
            try? FileManager.default.removeItem(at: root)
        }
        let realDir = root.appendingPathComponent("目标 目录", isDirectory: true)
        let readonlyDir = root.appendingPathComponent("readonly", isDirectory: true)
        let link = root.appendingPathComponent("link-target")
        try FileManager.default.createDirectory(at: realDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: readonlyDir, withIntermediateDirectories: true)
        let item = realDir.appendingPathComponent("文件.txt")
        FileManager.default.createFile(atPath: item.path, contents: Data("x".utf8))
        FileManager.default.createFile(atPath: readonlyDir.appendingPathComponent("marker.txt").path, contents: Data("x".utf8))
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: readonlyDir.path)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: realDir)
        try expectEqual(FolderInspector.inspect(link), .ok, "symlink to non-empty folder is ok")
        try expectEqual(FolderInspector.inspect(readonlyDir), .ok, "readonly non-empty folder is ok")
        let store = SettingsStore(directory: root.appendingPathComponent("settings", isDirectory: true))
        let saved = try store.setCurrentFolder(link)
        try expectEqual(saved.currentFolderPath, realDir.standardizedFileURL.resolvingSymlinksInPath().path, "symlink resolved to canonical target")
        let observation = sampleObservation(directoryPath: realDir.path)
        let content = FloatingContentBuilder.make(
            observation: observation,
            folderURL: link,
            folderCheck: .ok,
            axTrusted: true,
            isNavigating: false,
            message: nil
        )
        try expectEqual(content.statusText, "已在该目录", "symlink target matches canonical panel directory")
        try expect(!content.canLocate, "already at target via symlink")
    }

    static func testCoordinatorConsumedToken() throws {
        let observation = sampleObservation(directoryPath: "/tmp/start")
        let target = URL(fileURLWithPath: "/tmp/target")
        let executor = FakeExecutor()
        executor.outcomes = [outcome(.succeeded)]
        let coordinator = NavigationCoordinator(
            executor: executor,
            axTrusted: { _ in true },
            folderChecker: { _ in .ok },
            tokenConsumed: { _ in true }
        )
        try expect(coordinator.isTokenConsumed(observation.token), "consumed token reported")
        let result = coordinator.handleLocateClick(observation: observation, folderURL: target)
        try expectEqual(result, .blockedTokenConsumed, "consumed token blocked")
        try expectEqual(executor.calls.count, 0, "no execution for consumed token")
        try expectEqual(coordinator.lastOutcome?.state, .aborted, "blocked token outcome aborted")
        try expectEqual(coordinator.lastOutcomeMessage, "该面板已执行过定位", "blocked message")
    }

    static func testSettingsP3() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("helper-settings-p3-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try "{\"currentFolderPath\":\"/tmp/x\",\"logDetailedPaths\":false}".write(
            to: root.appendingPathComponent("settings.json"), atomically: true, encoding: .utf8
        )
        let store = SettingsStore(directory: root)
        let loaded = store.load()
        try expectEqual(loaded.folderSourceKind, .manual, "legacy source defaults manual")
        try expect(!loaded.onboardingShown, "onboarding defaults false")
        var updated = try store.setFolderSourceKind(.finder)
        try expectEqual(updated.folderSourceKind, .finder, "source persisted")
        updated = try store.setOnboardingShown(true)
        try expect(updated.onboardingShown, "onboarding persisted")
        try expectEqual(updated.currentFolderPath, "/tmp/x", "folder preserved")
        _ = try store.setAutoLocate(bundleIdentifier: "com.apple.TextEdit", enabled: true)
        let reloaded = store.load()
        try expectEqual(reloaded.folderSourceKind, .finder, "source reloaded")
        try expect(reloaded.onboardingShown, "onboarding reloaded")
        try expectEqual(reloaded.autoLocateBundleIDs, ["com.apple.TextEdit"], "auto preserved")
    }

    static func testFinderPathResolver() throws {
        let chain = ["/Users/alice", "/Users/alice/Documents", "/Users/alice/Documents/Project"]
        let deepest = FinderPathResolver.deepestDirectoryCandidate(from: chain, isDirectory: { _ in true })
        try expectEqual(deepest, "/Users/alice/Documents/Project", "deepest prefix chain selected")
        let mixed = FinderPathResolver.deepestDirectoryCandidate(from: ["/Users/alice", "/Volumes/Other/Project"], isDirectory: { _ in true })
        try expect(mixed == nil, "unrelated paths rejected")
        let sameLength = FinderPathResolver.deepestDirectoryCandidate(from: ["/Users/a/x", "/Users/a/y"], isDirectory: { _ in true })
        try expect(sameLength == nil, "ambiguous same-depth candidates rejected")
        let filtered = FinderPathResolver.deepestDirectoryCandidate(from: ["/Users/alice", "/Users/alice/file.txt"], isDirectory: { $0 != "/Users/alice/file.txt" })
        try expectEqual(filtered, "/Users/alice", "non-directory filtered")
        let empty = FinderPathResolver.deepestDirectoryCandidate(from: [], isDirectory: { _ in true })
        try expect(empty == nil, "empty list returns nil")
        let tmpDir = URL(fileURLWithPath: "/tmp/hop-resolve-\(UUID().uuidString)", isDirectory: true)
        let subDir = tmpDir.appendingPathComponent("Sub", isDirectory: true)
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let realpaths = ["/", "/private", "/tmp", tmpDir.path, subDir.path]
        let tmpChain = FinderPathResolver.deepestDirectoryCandidate(from: realpaths, isDirectory: { path in
            var isDirectory = ObjCBool(false)
            return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
        })
        try expect(tmpChain?.hasSuffix("/Sub") == true, "symlinked /tmp breadcrumb chain resolves")
    }

    static func testSharedFolderBridge() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("helper-shared-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("目标 目录", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("shared-folder.json")
        let bridge = SharedFolderBridge(fileURL: file)
        try expect(bridge.currentFolderURL() == nil, "missing bridge returns nil")
        try bridge.publish(folderPath: folder.path)
        try expectEqual(bridge.currentFolderURL()?.path, folder.standardizedFileURL.resolvingSymlinksInPath().path, "published folder read back")
        try Data("not json".utf8).write(to: file)
        try expect(bridge.currentFolderURL() == nil, "invalid json returns nil")
        let plainFile = root.appendingPathComponent("file.txt")
        FileManager.default.createFile(atPath: plainFile.path, contents: Data("x".utf8))
        try bridge.publish(folderPath: plainFile.path)
        try expect(bridge.currentFolderURL() == nil, "non-directory rejected")
        try bridge.publish(folderPath: root.appendingPathComponent("missing").path)
        try expect(bridge.currentFolderURL() == nil, "missing directory rejected")
    }

    final class FakeFinderFolderReader: FinderFolderReading {
        var urls: [URL] = []
        func folderURLs() -> [URL] { urls }
    }

    static func testFolderSourceResolver() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("helper-resolver-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let manual = root.appendingPathComponent("manual", isDirectory: true)
        let finder = root.appendingPathComponent("finder", isDirectory: true)
        let shared = root.appendingPathComponent("shared", isDirectory: true)
        for directory in [manual, finder, shared] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: directory.appendingPathComponent("marker.txt").path, contents: Data("x".utf8))
        }
        let settingsStore = SettingsStore(directory: root.appendingPathComponent("settings", isDirectory: true))
        var settings = try settingsStore.save(HelperSettings(currentFolderPath: manual.path))
        let finderReader = FakeFinderFolderReader()
        let sharedBridge = SharedFolderBridge(fileURL: root.appendingPathComponent("shared.json"))
        let resolver = FolderSourceResolver(settingsStore: settingsStore, finderReader: finderReader, sharedBridge: sharedBridge)
        let manualResolution = resolver.resolve(settings: settings, environment: [:])
        try expectEqual(manualResolution.source, .manual, "manual mode source")
        try expect(!manualResolution.fallback, "manual no fallback")
        try expectEqual(manualResolution.folderURL?.path, manual.standardizedFileURL.resolvingSymlinksInPath().path, "manual folder")
        settings.folderSourceKind = .finder
        let finderFallback = resolver.resolve(settings: settings, environment: [:])
        try expect(finderFallback.fallback, "finder missing falls back")
        try expectEqual(finderFallback.folderURL?.path, manual.standardizedFileURL.resolvingSymlinksInPath().path, "fallback manual folder")
        finderReader.urls = [finder]
        let finderResolution = resolver.resolve(settings: settings, environment: [:])
        try expectEqual(finderResolution.source, .finder, "finder source")
        try expect(!finderResolution.fallback, "finder no fallback")
        try expectEqual(finderResolution.folderURL?.path, finder.standardizedFileURL.resolvingSymlinksInPath().path, "finder folder")
        settings.folderSourceKind = .shared
        let sharedFallback = resolver.resolve(settings: settings, environment: [:])
        try expect(sharedFallback.fallback, "shared missing falls back")
        try sharedBridge.publish(folderPath: shared.path)
        let sharedResolution = resolver.resolve(settings: settings, environment: [:])
        try expectEqual(sharedResolution.source, .shared, "shared source")
        try expect(!sharedResolution.fallback, "shared no fallback")
        try expectEqual(sharedResolution.folderURL?.path, shared.standardizedFileURL.resolvingSymlinksInPath().path, "shared folder")
    }

    final class FakeLoginItemManager: LoginItemManaging {
        var isEnabled = false
        var shouldFail = false
        var registerCalls = 0
        var unregisterCalls = 0
        func register() throws {
            if shouldFail { throw NSError(domain: "test", code: 1) }
            registerCalls += 1
            isEnabled = true
        }
        func unregister() throws {
            if shouldFail { throw NSError(domain: "test", code: 1) }
            unregisterCalls += 1
            isEnabled = false
        }
    }

    static func testLoginItemCoordinator() throws {
        let manager = FakeLoginItemManager()
        let coordinator = LoginItemCoordinator(manager: manager)
        try expect(!coordinator.isEnabled, "login item defaults disabled")
        guard case .success(true) = coordinator.toggle() else {
            throw TestFailure(description: "register toggle should succeed")
        }
        try expect(coordinator.isEnabled && manager.registerCalls == 1, "register called")
        guard case .success(false) = coordinator.toggle() else {
            throw TestFailure(description: "unregister toggle should succeed")
        }
        try expect(!coordinator.isEnabled && manager.unregisterCalls == 1, "unregister called")
        manager.shouldFail = true
        guard case .failure = coordinator.toggle() else {
            throw TestFailure(description: "failed register should return failure")
        }
        try expect(!coordinator.isEnabled, "state unchanged after failure")
    }

    static func testStateSnapshotP3() throws {
        let snapshot = HelperStateSnapshot(
            helperPID: 1,
            axTrusted: true,
            screenCapturePreflight: false,
            frontmostPID: 2,
            frontmostBundle: "com.apple.TextEdit",
            helperIsFrontmost: false,
            folderPath: "/tmp/shared",
            floatingVisible: true,
            floatingFrameTopLeft: nil,
            locateButtonFrameTopLeft: nil,
            copyButtonFrameTopLeft: nil,
            statusText: "可定位",
            canLocate: true,
            isNavigating: false,
            detectedPanel: nil,
            lastOutcomeState: nil,
            lastOutcomeReason: nil,
            lastAction: nil,
            folderSourceKind: "shared",
            folderSourceDescription: "共享文件（文件管理器）",
            folderFallback: false,
            loginItemEnabled: false,
            onboardingShown: true
        )
        let decoded = try JSONDecoder().decode(HelperStateSnapshot.self, from: JSONEncoder().encode(snapshot))
        try expectEqual(decoded.folderSourceKind, "shared", "source kind roundtrip")
        try expectEqual(decoded.folderSourceDescription, "共享文件（文件管理器）", "source description")
        try expect(decoded.onboardingShown, "onboarding flag roundtrip")
        try expect(!decoded.loginItemEnabled, "login item flag roundtrip")
    }

    static func testConfirmPrompt() throws {
        func target(_ path: String, state: ConfirmTargetState = .ready) -> ConfirmTarget {
            ConfirmTarget(path: path, folderName: URL(fileURLWithPath: path).lastPathComponent, state: state)
        }
        let observation = sampleObservation(directoryPath: "/tmp/start")
        let targetPath = "/tmp/target"
        let otherPath = "/tmp/other"
        let readyOne = target(targetPath)
        let readyOther = target(otherPath)
        let question = "是否跳转到最近访问的路径？"

        let noPanel = ConfirmPromptBuilder.make(
            observation: nil, targets: [readyOne], selectedPath: targetPath, axTrusted: true, isNavigating: false,
            consumedToken: false, resolvedToken: false, dismissedTargetsSignature: nil, lastFailureMessage: nil
        )
        try expect(!noPanel.visible, "no panel hides prompt")

        let untrusted = ConfirmPromptBuilder.make(
            observation: observation, targets: [readyOne], selectedPath: targetPath, axTrusted: false, isNavigating: false,
            consumedToken: false, resolvedToken: false, dismissedTargetsSignature: nil, lastFailureMessage: nil
        )
        try expect(!untrusted.visible, "no permission hides prompt")

        let missing = ConfirmPromptBuilder.make(
            observation: observation, targets: [], selectedPath: nil, axTrusted: true, isNavigating: false,
            consumedToken: false, resolvedToken: false, dismissedTargetsSignature: nil, lastFailureMessage: nil
        )
        try expect(!missing.visible, "no targets hides prompt")

        let ready = ConfirmPromptBuilder.make(
            observation: observation, targets: [readyOne], selectedPath: targetPath, axTrusted: true, isNavigating: false,
            consumedToken: false, resolvedToken: false, dismissedTargetsSignature: nil, lastFailureMessage: nil
        )
        try expect(ready.visible, "ready prompt visible")
        try expectEqual(ready.question, question, "prompt question")
        try expectEqual(ready.targetPath, targetPath, "target path")
        try expectEqual(ready.targetFolderName, "target", "target folder name")
        try expectEqual(ready.targets, [readyOne], "single target list")
        try expectEqual(ready.statusText, "", "ready status clean")
        try expect(ready.canConfirm && ready.canDismiss, "yes and no enabled")

        let multi = ConfirmPromptBuilder.make(
            observation: observation, targets: [readyOne, readyOther], selectedPath: otherPath, axTrusted: true,
            isNavigating: false, consumedToken: false, resolvedToken: false, dismissedTargetsSignature: nil,
            lastFailureMessage: nil
        )
        try expect(multi.visible, "multi-target prompt visible")
        try expectEqual(multi.targets.count, 2, "all targets exposed")
        try expectEqual(multi.targetPath, otherPath, "selected target path")
        try expectEqual(multi.targetFolderName, "other", "selected target name")
        try expect(multi.canConfirm, "selected ready target confirmable")

        let unknownSelection = ConfirmPromptBuilder.make(
            observation: observation, targets: [readyOne, readyOther], selectedPath: "/tmp/not-in-list", axTrusted: true,
            isNavigating: false, consumedToken: false, resolvedToken: false, dismissedTargetsSignature: nil,
            lastFailureMessage: nil
        )
        try expectEqual(unknownSelection.targetPath, targetPath, "unknown selection falls back to first target")

        let signature = ConfirmPromptBuilder.candidatesSignature(for: [targetPath])
        let dismissedSame = ConfirmPromptBuilder.make(
            observation: observation, targets: [readyOne], selectedPath: targetPath, axTrusted: true, isNavigating: false,
            consumedToken: false, resolvedToken: false, dismissedTargetsSignature: signature, lastFailureMessage: nil
        )
        try expect(!dismissedSame.visible, "declined candidates stay hidden for same set")

        let dynamicTarget = ConfirmPromptBuilder.make(
            observation: observation, targets: [readyOne, readyOther], selectedPath: targetPath, axTrusted: true,
            isNavigating: false, consumedToken: false, resolvedToken: false, dismissedTargetsSignature: signature,
            lastFailureMessage: nil
        )
        try expect(dynamicTarget.visible, "changed candidate set re-prompts after dismissal")
        try expectEqual(
            ConfirmPromptBuilder.candidatesSignature(for: [targetPath, otherPath]),
            ConfirmPromptBuilder.candidatesSignature(for: [otherPath, targetPath]),
            "signature ignores order"
        )

        for (consumed, resolved) in [(true, false), (false, true)] {
            let suppressed = ConfirmPromptBuilder.make(
                observation: observation, targets: [readyOne], selectedPath: targetPath, axTrusted: true, isNavigating: false,
                consumedToken: consumed, resolvedToken: resolved, dismissedTargetsSignature: nil, lastFailureMessage: nil
            )
            try expect(!suppressed.visible, "consumed/resolved token hides prompt")
        }

        let navigating = ConfirmPromptBuilder.make(
            observation: observation, targets: [readyOne, readyOther], selectedPath: targetPath, axTrusted: true,
            isNavigating: true, consumedToken: false, resolvedToken: false, dismissedTargetsSignature: nil,
            lastFailureMessage: nil
        )
        try expect(navigating.visible && !navigating.canConfirm && !navigating.canDismiss, "navigating disables buttons")
        try expectEqual(navigating.statusText, "跳转中…", "navigating status")
        try expectEqual(navigating.targets.count, 2, "targets kept while navigating")

        let emptyFirst = ConfirmPromptBuilder.make(
            observation: observation, targets: [target(targetPath, state: .empty), readyOther], selectedPath: targetPath,
            axTrusted: true, isNavigating: false, consumedToken: false, resolvedToken: false,
            dismissedTargetsSignature: nil, lastFailureMessage: nil
        )
        try expect(emptyFirst.visible && emptyFirst.canConfirm && emptyFirst.canDismiss, "empty selected folder is confirmable")
        try expectEqual(emptyFirst.statusText, "目录为空，仍可跳转", "empty folder status")

        let emptyFirstOtherSelected = ConfirmPromptBuilder.make(
            observation: observation, targets: [target(targetPath, state: .empty), readyOther], selectedPath: otherPath,
            axTrusted: true, isNavigating: false, consumedToken: false, resolvedToken: false,
            dismissedTargetsSignature: nil, lastFailureMessage: nil
        )
        try expect(emptyFirstOtherSelected.canConfirm, "selecting another ready folder stays confirmable")

        let atTarget = ConfirmPromptBuilder.make(
            observation: observation,
            targets: [target(targetPath, state: .alreadyAtTarget), readyOther],
            selectedPath: targetPath, axTrusted: true, isNavigating: false, consumedToken: false, resolvedToken: false,
            dismissedTargetsSignature: nil, lastFailureMessage: nil
        )
        try expect(atTarget.visible && !atTarget.canConfirm && atTarget.canDismiss, "already at target non-actionable")
        try expectEqual(atTarget.statusText, "当前已在目标目录", "already at target status")

        let atTargetOtherSelected = ConfirmPromptBuilder.make(
            observation: observation,
            targets: [target(targetPath, state: .alreadyAtTarget), readyOther],
            selectedPath: otherPath, axTrusted: true, isNavigating: false, consumedToken: false, resolvedToken: false,
            dismissedTargetsSignature: nil, lastFailureMessage: nil
        )
        try expect(atTargetOtherSelected.canConfirm, "another ready folder confirmable when first is current dir")

        let failed = ConfirmPromptBuilder.make(
            observation: observation, targets: [readyOne], selectedPath: targetPath, axTrusted: true, isNavigating: false,
            consumedToken: false, resolvedToken: false, dismissedTargetsSignature: nil, lastFailureMessage: "定位未执行"
        )
        try expect(failed.visible && !failed.canConfirm && failed.canDismiss, "failure prompt non-actionable")
        try expectEqual(failed.statusText, "定位未执行", "failure status shown")

        try expectEqual(ready.displayTitle, "跳转到「target」？", "single title uses folder name")
        try expectEqual(multi.displayTitle, "跳转到哪个文件夹？", "multi title")
        try expectEqual(missing.displayTitle, "跳转到这个文件夹？", "fallback title without folder")
        try expectEqual(ready.statusKind, .none, "ready status kind")
        try expectEqual(multi.statusKind, .none, "multi status kind")
        try expectEqual(navigating.statusKind, .progress, "navigating status kind")
        try expectEqual(emptyFirst.statusKind, .warning, "empty status kind")
        try expectEqual(atTarget.statusKind, .warning, "at target status kind")
        try expectEqual(failed.statusKind, .error, "failure status kind")
    }

    static func testFinderTargets() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("helper-targets-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = root.appendingPathComponent("first", isDirectory: true)
        let second = root.appendingPathComponent("second", isDirectory: true)
        try FileManager.default.createDirectory(at: first, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
        let settingsStore = SettingsStore(directory: root.appendingPathComponent("settings", isDirectory: true))
        let finderReader = FakeFinderFolderReader()
        let resolver = FolderSourceResolver(settingsStore: settingsStore, finderReader: finderReader)
        try expect(resolver.resolveFinderTargets().isEmpty, "no Finder windows gives no targets")
        finderReader.urls = [first, second]
        try expectEqual(resolver.resolveFinderTargets(), [first, second], "all Finder windows returned in order")
    }

    static func testStateSnapshotPrompt() throws {
        let snapshot = HelperStateSnapshot(
            helperPID: 1,
            axTrusted: true,
            screenCapturePreflight: false,
            frontmostPID: 2,
            frontmostBundle: "com.apple.TextEdit",
            helperIsFrontmost: false,
            folderPath: "/tmp/visited",
            floatingVisible: true,
            floatingFrameTopLeft: [1, 2, 380, 84],
            locateButtonFrameTopLeft: [260, 60, 56, 22],
            copyButtonFrameTopLeft: [324, 60, 56, 22],
            statusText: "",
            canLocate: true,
            isNavigating: false,
            detectedPanel: nil,
            lastOutcomeState: nil,
            lastOutcomeReason: nil,
            lastAction: nil,
            promptVisible: true,
            promptQuestion: "是否跳转到最近访问的路径？",
            promptTargetPath: "/tmp/visited",
            promptTargetFolderName: "visited",
            promptStatusText: "",
            promptCanConfirm: true,
            promptCanDismiss: true,
            yesButtonFrameTopLeft: [260, 60, 56, 22],
            noButtonFrameTopLeft: [324, 60, 56, 22],
            promptTargetPaths: ["/tmp/visited", "/tmp/other"]
        )
        let decoded = try JSONDecoder().decode(HelperStateSnapshot.self, from: JSONEncoder().encode(snapshot))
        try expect(decoded.promptVisible, "prompt visible roundtrip")
        try expectEqual(decoded.promptQuestion, "是否跳转到最近访问的路径？", "prompt question roundtrip")
        try expectEqual(decoded.promptTargetPath, "/tmp/visited", "prompt target roundtrip")
        try expectEqual(decoded.yesButtonFrameTopLeft, [260, 60, 56, 22], "yes button frame roundtrip")
        try expectEqual(decoded.noButtonFrameTopLeft, [324, 60, 56, 22], "no button frame roundtrip")
        try expectEqual(decoded.promptTargetPaths, ["/tmp/visited", "/tmp/other"], "prompt targets roundtrip")
    }

    static func testAccessibilityPermissionTargets() throws {
        let helper = "com.liuzhon4.hop"
        try expectEqual(
            AccessibilityPermission.requiredTargets(frontmostBundleIdentifier: nil, excluding: helper),
            ["com.apple.finder"],
            "finder is always required"
        )
        try expectEqual(
            AccessibilityPermission.requiredTargets(frontmostBundleIdentifier: "com.apple.TextEdit", excluding: helper),
            ["com.apple.finder", "com.apple.TextEdit"],
            "frontmost app is added to required targets"
        )
        try expectEqual(
            AccessibilityPermission.requiredTargets(frontmostBundleIdentifier: helper, excluding: helper),
            ["com.apple.finder"],
            "helper itself is never requested"
        )
        try expectEqual(
            AccessibilityPermission.requestTargets(
                frontmostBundleIdentifier: "com.apple.TextEdit",
                runningRegularBundleIdentifiers: [
                    "com.apple.finder",
                    " com.apple.TextEdit ",
                    "",
                    "com.google.Chrome",
                    helper,
                    "com.google.Chrome"
                ],
                excluding: helper
            ),
            ["com.apple.finder", "com.apple.TextEdit", "com.google.Chrome"],
            "request targets are ordered, trimmed, deduplicated and exclude the helper"
        )
        try expectEqual(
            AccessibilityPermission.normalizedTargets([" a ", "a", "", "b", "b "]),
            ["a", "b"],
            "normalization trims and deduplicates"
        )
    }

    static func testAccessibilityStatusAndLaunchGuidePolicy() throws {
        func inputs(
            perTargetSupported: Bool = true,
            globalOverride: Bool = false,
            anyAccess: Bool = true,
            finderTrusted: Bool = true,
            lastExternalBundleIdentifier: String? = "com.apple.TextEdit",
            lastExternalTrusted: Bool = true,
            canPostEvents: Bool = true
        ) -> AccessibilityStatusInputs {
            AccessibilityStatusInputs(
                perTargetSupported: perTargetSupported,
                globalOverride: globalOverride,
                anyAccess: anyAccess,
                finderTrusted: finderTrusted,
                lastExternalBundleIdentifier: lastExternalBundleIdentifier,
                lastExternalTrusted: lastExternalTrusted,
                canPostEvents: canPostEvents
            )
        }
        try expectEqual(AccessibilityStatus(inputs: inputs(globalOverride: true)).mode, .globalOverride, "global override mode")
        try expectEqual(AccessibilityStatus(inputs: inputs()).mode, .perApp, "per-app mode")
        let none = inputs(anyAccess: false, finderTrusted: false, lastExternalBundleIdentifier: nil, lastExternalTrusted: true, canPostEvents: false)
        try expectEqual(AccessibilityStatus(inputs: none).mode, .notAuthorized, "not authorized mode")
        try expectEqual(AccessibilityStatus(inputs: inputs(perTargetSupported: false, globalOverride: true, anyAccess: true)).mode, .legacy, "legacy authorized ignores globalOverride")
        try expectEqual(AccessibilityStatus(inputs: inputs(perTargetSupported: false, globalOverride: true, anyAccess: false)).mode, .notAuthorized, "legacy unauthorized ignores globalOverride")
        try expect(!AccessibilityStatus(inputs: inputs(globalOverride: true)).showsPostEventWarning, "global override never warns about post events")
        try expect(AccessibilityStatus(inputs: inputs(canPostEvents: false)).showsPostEventWarning, "per-app without post events warns")
        try expect(!AccessibilityStatus(inputs: inputs(perTargetSupported: false, canPostEvents: false)).showsPostEventWarning, "legacy never shows per-app post warning")
        try expect(AccessibilityStatus(inputs: inputs(globalOverride: true)).isAuthorized, "global override is authorized")
        try expect(!AccessibilityStatus(inputs: none).isAuthorized, "none is not authorized")

        try expect(AccessibilityStatusEvaluator.isTrackableExternalBundle("com.apple.TextEdit", selfBundleIdentifier: "com.liuzhon4.hop"), "track normal app")
        try expect(AccessibilityStatusEvaluator.isTrackableExternalBundle("com.apple.finder", selfBundleIdentifier: "com.liuzhon4.hop"), "track finder")
        try expect(!AccessibilityStatusEvaluator.isTrackableExternalBundle("com.liuzhon4.hop", selfBundleIdentifier: "com.liuzhon4.hop"), "skip self")
        try expect(!AccessibilityStatusEvaluator.isTrackableExternalBundle("com.apple.systempreferences", selfBundleIdentifier: "com.liuzhon4.hop"), "skip system settings")
        try expect(!AccessibilityStatusEvaluator.isTrackableExternalBundle("", selfBundleIdentifier: "com.liuzhon4.hop"), "skip empty")
        try expect(!AccessibilityStatusEvaluator.isTrackableExternalBundle(nil, selfBundleIdentifier: "com.liuzhon4.hop"), "skip nil")

        try expect(LaunchGuidePolicy.shouldOpenSettings(firstRun: true, versionChanged: false, authorized: false), "first run unauthorized opens guide")
        try expect(LaunchGuidePolicy.shouldOpenSettings(firstRun: false, versionChanged: true, authorized: false), "version change unauthorized opens guide")
        try expect(!LaunchGuidePolicy.shouldOpenSettings(firstRun: false, versionChanged: false, authorized: false), "same version after onboarding does not reopen")
        try expect(!LaunchGuidePolicy.shouldOpenSettings(firstRun: true, versionChanged: true, authorized: true), "authorized never opens guide")
    }

    static func testHelperSettingsUpdateFields() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("helper-settings-update-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SettingsStore(directory: root)
        let defaults = store.load()
        try expect(defaults.autoCheckUpdates, "auto check defaults on")
        try expect(defaults.lastUpdateCheckAt == nil, "no last check by default")
        try expect(defaults.skippedUpdateVersion == nil && defaults.notifiedUpdateVersion == nil && defaults.lastLaunchedVersion == nil, "optional update fields default nil")
        try expect(defaults.lastUpdatedToVersion == nil, "no last updated version by default")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let legacy = "{\"onboardingShown\":true,\"logDetailedPaths\":false,\"autoLocateBundleIDs\":[],\"disabledBundleIDs\":[],\"folderSourceKind\":\"manual\"}"
        try Data(legacy.utf8).write(to: store.settingsURL)
        let decoded = store.load()
        try expect(decoded.onboardingShown, "legacy onboarding kept")
        try expect(decoded.autoCheckUpdates, "legacy JSON gets auto check default")
        try expect(decoded.lastLaunchedVersion == nil, "legacy JSON has no last version")
        try expect(decoded.lastUpdatedToVersion == nil, "legacy JSON has no last updated version")
        try store.setAutoCheckUpdates(false)
        try store.setLastUpdateCheckAt(1_800_000_000)
        try store.setSkippedUpdateVersion("0.4.0")
        try store.setNotifiedUpdateVersion("0.4.0")
        try store.setLastLaunchedVersion("0.3.0")
        try store.setLastUpdatedToVersion("0.5.0")
        let reloaded = store.load()
        try expect(!reloaded.autoCheckUpdates, "auto check persisted")
        try expectEqual(reloaded.lastUpdateCheckAt, 1_800_000_000, "last check persisted")
        try expectEqual(reloaded.skippedUpdateVersion, "0.4.0", "skipped version persisted")
        try expectEqual(reloaded.notifiedUpdateVersion, "0.4.0", "notified version persisted")
        try expectEqual(reloaded.lastLaunchedVersion, "0.3.0", "last launched version persisted")
        try expectEqual(reloaded.lastUpdatedToVersion, "0.5.0", "last updated version persisted")
        try store.setLastUpdatedToVersion(nil)
        try expect(store.load().lastUpdatedToVersion == nil, "last updated version cleared")
        try expectEqual(try JSONDecoder().decode(HelperSettings.self, from: JSONEncoder().encode(reloaded)), reloaded, "settings codable roundtrip")
    }

    static func testSemanticVersion() throws {
        try expectEqual(SemanticVersion("v1.2")?.description, "1.2.0", "v prefix and missing patch")
        try expectEqual(SemanticVersion("0.3.0")?.description, "0.3.0", "description")
        try expect(SemanticVersion("0.3.0")! < SemanticVersion("0.4.0")!, "minor bump newer")
        try expect(SemanticVersion("0.9.0")! < SemanticVersion("0.10.0")!, "numeric comparison")
        try expectEqual(SemanticVersion("1.2.0"), SemanticVersion("1.2"), "trailing zero")
        try expect(SemanticVersion("") == nil && SemanticVersion("v") == nil && SemanticVersion("1.x") == nil, "invalid numeric parts")
        try expect(SemanticVersion("1.2.3-beta") == nil && SemanticVersion("1.2.3+build") == nil, "reject pre-release/build suffixes")
        try expectEqual(SemanticVersion(" 2.0.1 "), SemanticVersion("2.0.1"), "trim whitespace")
    }

    static func testGitHubReleaseDecoder() throws {
        func json(tag: String = "v0.4.0", url: String = "https://github.com/liuzhon4/hop/releases/tag/v0.4.0", draft: Bool = false, prerelease: Bool = false) -> Data {
            let asset = "{\"name\":\"Hop-0.4.0.zip\",\"size\":1,\"digest\":\"sha256:\(String(repeating: "a", count: 64))\",\"browser_download_url\":\"https://github.com/liuzhon4/hop/releases/download/v0.4.0/Hop-0.4.0.zip\"}"
            return Data("""
            {"tag_name":"\(tag)","name":"轻跳 Hop v0.4.0","body":"- 更新说明","html_url":"\(url)","published_at":"2026-12-26T03:00:00Z","draft":\(draft),"prerelease":\(prerelease),"assets":[\(asset)]}
            """.utf8)
        }
        let release = try GitHubReleaseDecoder.decode(data: json())
        try expectEqual(release.version.description, "0.4.0", "tag parsed")
        try expectEqual(release.title, "轻跳 Hop v0.4.0", "title kept")
        try expectEqual(release.notes, "- 更新说明", "notes kept")
        try expectEqual(release.releasePageURL.absoluteString, "https://github.com/liuzhon4/hop/releases/tag/v0.4.0", "release page kept")
        try expect(release.publishedAt != nil, "published date parsed")

        func expectError(_ data: Data, _ expected: UpdateCheckError, _ message: String) throws {
            do {
                _ = try GitHubReleaseDecoder.decode(data: data)
                throw TestFailure(description: "\(message): expected error")
            } catch let error as UpdateCheckError {
                try expectEqual(error, expected, message)
            }
        }
        try expectError(json(url: "https://evil.example/liuzhon4/hop/releases/tag/v0.4.0"), .invalidReleasePageURL, "foreign host rejected")
        try expectError(json(url: "https://github.com/other/repo/releases/tag/v0.4.0"), .invalidReleasePageURL, "foreign repo rejected")
        try expectError(json(url: "http://github.com/liuzhon4/hop/releases/tag/v0.4.0"), .invalidReleasePageURL, "http rejected")
        try expectError(json(tag: "nightly"), .invalidVersion("nightly"), "non-semver tag rejected")
        try expectError(json(tag: ""), .invalidVersion(""), "empty tag rejected")
        try expectError(json(draft: true), .decodingFailed, "draft rejected")
        try expectError(json(prerelease: true), .decodingFailed, "prerelease rejected")
        try expectError(Data("not json".utf8), .decodingFailed, "invalid json rejected")
    }

    static func testGitHubReleaseAssetDecoding() throws {
        let digest = String(repeating: "a", count: 64)
        let zipName = "Hop-0.5.0.zip"
        let base = "https://github.com/liuzhon4/hop/releases/download/v0.5.0/"
        func json(assets: String) -> Data {
            Data("""
            {"tag_name":"v0.5.0","name":"轻跳 Hop v0.5.0","body":"notes","html_url":"https://github.com/liuzhon4/hop/releases/tag/v0.5.0","published_at":"2026-12-26T03:00:00Z","draft":false,"prerelease":false,"assets":[\(assets)]}
            """.utf8)
        }
        func zipAsset(digestValue: String = "sha256:\(String(repeating: "a", count: 64))", url: String = "https://github.com/liuzhon4/hop/releases/download/v0.5.0/Hop-0.5.0.zip", name: String = "Hop-0.5.0.zip") -> String {
            "{\"name\":\"\(name)\",\"size\":1234,\"digest\":\"\(digestValue)\",\"browser_download_url\":\"\(url)\"}"
        }
        func sigAsset(url: String = "https://github.com/liuzhon4/hop/releases/download/v0.5.0/Hop-0.5.0.zip.sig") -> String {
            "{\"name\":\"Hop-0.5.0.zip.sig\",\"size\":64,\"digest\":null,\"browser_download_url\":\"\(url)\"}"
        }
        func expectDecodeError(_ data: Data, _ expected: UpdateCheckError, _ message: String) throws {
            do {
                _ = try GitHubReleaseDecoder.decode(data: data)
                throw TestFailure(description: "\(message): expected error")
            } catch let error as UpdateCheckError {
                try expectEqual(error, expected, message)
            }
        }
        let withSig = try GitHubReleaseDecoder.decode(data: json(assets: zipAsset() + "," + sigAsset()))
        try expectEqual(withSig.asset.name, zipName, "zip asset selected")
        try expectEqual(withSig.asset.size, 1234, "asset size")
        try expectEqual(withSig.asset.sha256, digest, "digest hex")
        try expectEqual(withSig.asset.downloadURL.absoluteString, base + "Hop-0.5.0.zip", "download url")
        try expectEqual(withSig.asset.signatureURL?.absoluteString, base + "Hop-0.5.0.zip.sig", "signature url")
        let withoutSig = try GitHubReleaseDecoder.decode(data: json(assets: zipAsset()))
        try expect(withoutSig.asset.signatureURL == nil, "missing sig asset yields nil")
        let upper = try GitHubReleaseDecoder.decode(data: json(assets: zipAsset(digestValue: "sha256:" + String(repeating: "A", count: 64))))
        try expectEqual(upper.asset.sha256, digest, "digest normalized to lowercase")
        try expectDecodeError(json(assets: ""), .missingUpdateAsset, "empty assets")
        try expectDecodeError(json(assets: sigAsset()), .missingUpdateAsset, "only sig asset")
        try expectDecodeError(json(assets: zipAsset(name: "Other-0.5.0.zip")), .missingUpdateAsset, "wrong asset name")
        try expectDecodeError(json(assets: zipAsset(digestValue: "")), .invalidDigest, "empty digest")
        try expectDecodeError(json(assets: zipAsset(digestValue: "md5:\(digest)")), .invalidDigest, "wrong algorithm")
        try expectDecodeError(json(assets: zipAsset(digestValue: "sha256:abc")), .invalidDigest, "short digest")
        try expectDecodeError(json(assets: zipAsset(url: base.replacingOccurrences(of: "https://github.com/", with: "https://evil.example/") + "Hop-0.5.0.zip")), .invalidDownloadURL, "foreign host")
        try expectDecodeError(json(assets: zipAsset(url: base.replacingOccurrences(of: "https://", with: "http://") + "Hop-0.5.0.zip")), .invalidDownloadURL, "http url")
        try expectDecodeError(json(assets: zipAsset() + "," + sigAsset(url: "https://evil.example/Hop-0.5.0.zip.sig")), .invalidDownloadURL, "foreign sig host")
    }

    static func testUpdateEvaluatorScheduleAndAlertPolicy() throws {
        let release = ReleaseInfo(
            version: SemanticVersion("0.4.0")!,
            tagName: "v0.4.0",
            title: "轻跳 Hop v0.4.0",
            notes: "notes",
            releasePageURL: URL(string: "https://github.com/liuzhon4/hop/releases/tag/v0.4.0")!,
            publishedAt: nil,
            asset: ReleaseAsset(
                name: "Hop-0.4.0.zip",
                size: 1,
                downloadURL: URL(string: "https://github.com/liuzhon4/hop/releases/download/v0.4.0/Hop-0.4.0.zip")!,
                sha256: String(repeating: "a", count: 64),
                signatureURL: nil
            )
        )
        let current = SemanticVersion("0.3.0")!
        try expectEqual(UpdateEvaluator.evaluate(current: current, release: release, skippedVersion: nil), .available(release, skipped: false), "newer release available")
        try expectEqual(UpdateEvaluator.evaluate(current: current, release: release, skippedVersion: "0.4.0"), .available(release, skipped: true), "skipped marked")
        try expectEqual(UpdateEvaluator.evaluate(current: SemanticVersion("0.4.0")!, release: release, skippedVersion: nil), .upToDate(current: SemanticVersion("0.4.0")!), "same version up to date")
        try expectEqual(UpdateEvaluator.evaluate(current: SemanticVersion("0.5.0")!, release: release, skippedVersion: nil), .upToDate(current: SemanticVersion("0.5.0")!), "older release ignored")

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        try expect(UpdateSchedule.isDue(lastCheck: nil, now: now), "never checked is due")
        try expect(!UpdateSchedule.isDue(lastCheck: now.addingTimeInterval(-(24 * 3600 - 1)), now: now), "23:59:59 not due")
        try expect(UpdateSchedule.isDue(lastCheck: now.addingTimeInterval(-24 * 3600), now: now), "24h due")
        try expect(UpdateSchedule.isDue(lastCheck: now.addingTimeInterval(3600), now: now), "clock skew due")

        try expect(UpdateAlertPolicy.shouldAutoNotify(release: release, skippedVersion: nil, notifiedVersion: nil), "first time notifies")
        try expect(!UpdateAlertPolicy.shouldAutoNotify(release: release, skippedVersion: "0.4.0", notifiedVersion: nil), "skipped does not notify")
        try expect(!UpdateAlertPolicy.shouldAutoNotify(release: release, skippedVersion: nil, notifiedVersion: "0.4.0"), "same version notifies once")
        try expect(UpdateAlertPolicy.shouldAutoNotify(release: release, skippedVersion: nil, notifiedVersion: "0.3.0"), "newer version notifies again")
    }

    static func testSystemSettingsLaunchAlwaysOpensPane() throws {
        var opened: [URL] = []
        let trusted = SystemSettingsLaunch.openAccessibilityPane(
            requestAccess: { true },
            openURL: { opened.append($0) }
        )
        try expect(trusted, "returns request result")
        try expectEqual(opened, [SystemSettingsLaunch.accessibilityURL], "opens pane even when already authorized")
        var openedAgain: [URL] = []
        _ = SystemSettingsLaunch.openAccessibilityPane(
            requestAccess: { false },
            openURL: { openedAgain.append($0) }
        )
        try expectEqual(openedAgain, [SystemSettingsLaunch.accessibilityURL], "opens pane when unauthorized")
    }

    static func testPayloadVerifier() throws {
        let abc = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        try expectEqual(PayloadVerifier.sha256Hex(of: Data("abc".utf8)), abc, "known sha256")
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("hop-payload-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data("abc".utf8).write(to: file)
        try expectEqual(try PayloadVerifier.sha256Hex(ofFileAt: file), abc, "file sha256")
        let key = Curve25519.Signing.PrivateKey()
        let payload = Data("hop-update-payload".utf8)
        let signature = try key.signature(for: payload)
        let pub = key.publicKey.rawRepresentation.base64EncodedString()
        try expect(PayloadVerifier.verifyEd25519(signature: signature, payload: payload, publicKeyBase64: pub), "valid ed25519")
        try expect(!PayloadVerifier.verifyEd25519(signature: signature, payload: Data("tampered".utf8), publicKeyBase64: pub), "tampered payload rejected")
        try expect(!PayloadVerifier.verifyEd25519(signature: signature, payload: payload, publicKeyBase64: Curve25519.Signing.PrivateKey().publicKey.rawRepresentation.base64EncodedString()), "wrong key rejected")
        try expect(!PayloadVerifier.verifyEd25519(signature: signature, payload: payload, publicKeyBase64: "not-base64"), "invalid key rejected")
    }

    static func testArchivePathAndBundleValidation() throws {
        try expect(ArchivePathValidator.isSafeEntry("Hop.app/Contents/Info.plist"), "nested path")
        try expect(ArchivePathValidator.isSafeEntry("folder/Hop.app/Contents/MacOS/PanelHelper"), "wrapper folder")
        for bad in ["../evil", "/etc/passwd", "a/../../b", ""] {
            try expect(!ArchivePathValidator.isSafeEntry(bad), "unsafe entry rejected: \(bad)")
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("hop-bundle-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        func makeApp(_ dir: URL, bundleID: String = "com.liuzhon4.hop", version: String = "0.5.0", executable: String = "PanelHelper") throws -> URL {
            let app = dir.appendingPathComponent("轻跳.app", isDirectory: true)
            let contents = app.appendingPathComponent("Contents", isDirectory: true)
            let macos = contents.appendingPathComponent("MacOS", isDirectory: true)
            try FileManager.default.createDirectory(at: macos, withIntermediateDirectories: true)
            let plist: [String: Any] = ["CFBundleIdentifier": bundleID, "CFBundleShortVersionString": version, "CFBundleExecutable": executable, "CFBundlePackageType": "APPL"]
            try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
            try Data("bin".utf8).write(to: macos.appendingPathComponent(executable))
            return app
        }
        let extractRoot = root.appendingPathComponent("extract", isDirectory: true)
        let app = try makeApp(extractRoot)
        try expectEqual(try AppBundleValidator.locateApp(in: extractRoot).standardizedFileURL.resolvingSymlinksInPath().path, app.standardizedFileURL.resolvingSymlinksInPath().path, "locates single app")
        let ok = AppBundleExpectation(bundleIdentifier: "com.liuzhon4.hop", version: "0.5.0", architecture: "arm64")
        try AppBundleValidator.validate(appURL: app, expectation: ok, verifyCodeSignature: { _ in }, architectureProvider: { _ in "arm64" })
        try expectThrows("wrong bundle id") {
            try AppBundleValidator.validate(appURL: app, expectation: AppBundleExpectation(bundleIdentifier: "com.evil.app", version: "0.5.0", architecture: "arm64"), verifyCodeSignature: { _ in }, architectureProvider: { _ in "arm64" })
        }
        try expectThrows("wrong version") {
            try AppBundleValidator.validate(appURL: app, expectation: AppBundleExpectation(bundleIdentifier: "com.liuzhon4.hop", version: "0.6.0", architecture: "arm64"), verifyCodeSignature: { _ in }, architectureProvider: { _ in "arm64" })
        }
        try expectThrows("wrong architecture") {
            try AppBundleValidator.validate(appURL: app, expectation: AppBundleExpectation(bundleIdentifier: "com.liuzhon4.hop", version: "0.5.0", architecture: "arm64"), verifyCodeSignature: { _ in }, architectureProvider: { _ in "x86_64" })
        }
        struct SigFailure: Error {}
        try expectThrows("signature failure") {
            try AppBundleValidator.validate(appURL: app, expectation: ok, verifyCodeSignature: { _ in throw SigFailure() }, architectureProvider: { _ in "arm64" })
        }
        let escape = app.appendingPathComponent("Contents/escape")
        try FileManager.default.createSymbolicLink(at: escape, withDestinationURL: URL(fileURLWithPath: "/etc/hosts"))
        try expectThrows("symlink escape") {
            try AppBundleValidator.validate(appURL: app, expectation: ok, verifyCodeSignature: { _ in }, architectureProvider: { _ in "arm64" })
        }
        try FileManager.default.removeItem(at: escape)
        let multi = root.appendingPathComponent("multi", isDirectory: true)
        _ = try makeApp(multi)
        try FileManager.default.copyItem(at: multi.appendingPathComponent("轻跳.app"), to: multi.appendingPathComponent("Second.app"))
        try expectThrows("multiple apps") { _ = try AppBundleValidator.locateApp(in: multi) }

        let symlinkRoot = root.appendingPathComponent("symlink-root", isDirectory: true)
        let symlinkReal = try makeApp(symlinkRoot.appendingPathComponent("real", isDirectory: true))
        let topLink = symlinkRoot.appendingPathComponent("轻跳.app")
        try FileManager.default.createSymbolicLink(at: topLink, withDestinationURL: symlinkReal)
        try expectThrows("symlinked app root rejected") { _ = try AppBundleValidator.locateApp(in: symlinkRoot) }
        try expectThrows("validate rejects symlinked app root") {
            try AppBundleValidator.validate(appURL: topLink, expectation: ok, verifyCodeSignature: { _ in }, architectureProvider: { _ in "arm64" })
        }

        let wrappedLinkRoot = root.appendingPathComponent("wrapped-link", isDirectory: true)
        let wrappedWrap = wrappedLinkRoot.appendingPathComponent("wrap", isDirectory: true)
        let wrappedReal = try makeApp(wrappedWrap.appendingPathComponent("real", isDirectory: true))
        try FileManager.default.createSymbolicLink(at: wrappedWrap.appendingPathComponent("轻跳.app"), withDestinationURL: wrappedReal)
        try expectThrows("nested symlinked app rejected") { _ = try AppBundleValidator.locateApp(in: wrappedLinkRoot) }
    }

    static func testUpdateStatePolicyAndLaunchPresentation() throws {
        let release = ReleaseInfo(
            version: SemanticVersion("0.5.0")!,
            tagName: "v0.5.0",
            title: "v0.5.0",
            notes: "",
            releasePageURL: URL(string: "https://github.com/liuzhon4/hop/releases/tag/v0.5.0")!,
            publishedAt: nil,
            asset: ReleaseAsset(
                name: "Hop-0.5.0.zip",
                size: 1,
                downloadURL: URL(string: "https://github.com/liuzhon4/hop/releases/download/v0.5.0/Hop-0.5.0.zip")!,
                sha256: String(repeating: "a", count: 64),
                signatureURL: nil
            )
        )
        func state(_ phase: UpdateState.Phase) -> UpdateState {
            var s = UpdateState()
            s.phase = phase
            return s
        }
        try expect(state(.idle).canStartCheck && state(.upToDate(version: "0.4.0")).canStartCheck, "idle/upToDate can check")
        try expect(state(.available(release, skipped: true)).canStartCheck, "skipped available can re-check")
        let manualFailure = UpdateState.Phase.failed(nil, message: "x", downloadedFile: nil)
        try expect(state(manualFailure).canStartCheck && !state(manualFailure).hasPendingUpdate, "manual failure can re-check without pending update")
        try expect(!state(.checking).canStartCheck && !state(.checking).hasPendingUpdate, "checking blocks start but is not a pending update")
        let blocked: [UpdateState.Phase] = [
            .available(release, skipped: false),
            .downloading(release, progress: 0.2),
            .verifying(release),
            .installing(release),
            .failed(release, message: "x", downloadedFile: nil)
        ]
        for phase in blocked {
            try expect(!state(phase).canStartCheck, "blocked phase cannot start check: \(phase)")
            try expect(state(phase).hasPendingUpdate, "pending phase: \(phase)")
        }
        try expectEqual(state(.available(release, skipped: false)).menuTitle, "有新版本 v0.5.0…", "available title")
        try expectEqual(state(.downloading(release, progress: 0.426)).menuTitle, "正在下载更新… 42%", "download title")
        try expectEqual(state(.verifying(release)).menuTitle, "正在安装更新…", "verifying title")
        try expectEqual(state(.installing(release)).menuTitle, "正在安装更新…", "installing title")
        try expectEqual(state(.failed(release, message: "x", downloadedFile: nil)).menuTitle, "更新失败（点击查看）", "failed update title")
        try expectEqual(state(manualFailure).menuTitle, "检查更新…", "manual failure title")
        try expectEqual(state(.available(release, skipped: true)).menuTitle, "检查更新…", "skipped title")
        var cancelState = state(.downloading(release, progress: 0.3))
        cancelState.skippedVersion = "0.5.0"
        cancelState.restoreAvailableAfterCancel(release)
        try expectEqual(cancelState.phase, .available(release, skipped: true), "cancel restores skipped")
        cancelState.skippedVersion = nil
        cancelState.restoreAvailableAfterCancel(release)
        try expectEqual(cancelState.phase, .available(release, skipped: false), "cancel restores unskipped")

        try expectEqual(
            LaunchPresentationPolicy.decide(firstRun: false, versionChanged: true, authorized: false, updatedVersionMatches: true, currentVersion: "0.5.0"),
            .permissionsGuide,
            "guide wins over banner"
        )
        try expectEqual(
            LaunchPresentationPolicy.decide(firstRun: false, versionChanged: false, authorized: true, updatedVersionMatches: true, currentVersion: "0.5.0"),
            .updateSuccess(version: "0.5.0"),
            "success banner authorized"
        )
        try expectEqual(
            LaunchPresentationPolicy.decide(firstRun: false, versionChanged: false, authorized: false, updatedVersionMatches: true, currentVersion: "0.5.0"),
            .updateSuccess(version: "0.5.0"),
            "success banner same version"
        )
        try expectEqual(
            LaunchPresentationPolicy.decide(firstRun: false, versionChanged: false, authorized: true, updatedVersionMatches: false, currentVersion: "0.5.0"),
            .none,
            "no banner"
        )
        try expectEqual(
            LaunchPresentationPolicy.decide(firstRun: true, versionChanged: false, authorized: true, updatedVersionMatches: false, currentVersion: "0.5.0"),
            .none,
            "authorized first run opens nothing"
        )
    }

    static func testInstallObstacleShellQuoteAndScript() throws {
        let app = URL(fileURLWithPath: "/Applications/轻跳.app")
        try expectEqual(InstallObstacleDetector.detect(appURL: app, isWritable: { _ in true }, isReadOnlyVolume: { _ in false }), nil, "writable app has no obstacle")
        try expectEqual(InstallObstacleDetector.detect(appURL: URL(fileURLWithPath: "/private/var/folders/x/AppTranslocation/ABC/d/轻跳.app"), isWritable: { _ in true }, isReadOnlyVolume: { _ in false }), .translocated, "translocated detected")
        try expectEqual(InstallObstacleDetector.detect(appURL: app, isWritable: { _ in false }, isReadOnlyVolume: { _ in false }), .notWritable("/Applications"), "non-writable parent")
        try expectEqual(InstallObstacleDetector.detect(appURL: app, isWritable: { _ in true }, isReadOnlyVolume: { _ in true }), .notWritable("/Applications"), "read-only volume")
        try expect(InstallObstacle.translocated.message.contains("App Translocation"), "translocated message")
        try expect(InstallObstacle.notWritable("/Applications").message.contains("/Applications"), "notWritable message")

        try expectEqual(ShellQuote.quote("/Applications/轻跳.app"), "'/Applications/轻跳.app'", "plain quote")
        try expectEqual(ShellQuote.quote("a b'c"), "'a b'\\''c'", "single quote escaped")

        let plan = InstallPlan.make(
            appURL: URL(fileURLWithPath: "/Applications/轻跳.app"),
            parentPID: 4321,
            uuid: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
        )
        try expectEqual(plan.stagingDirectory.lastPathComponent, ".hop-update-11111111-1111-1111-1111-111111111111", "staging dir name")
        try expectEqual(plan.backupURL.lastPathComponent, ".hop-update-backup-11111111-1111-1111-1111-111111111111.app", "backup name")
        let script = InstallPlan.script(for: plan)
        try expect(script.contains("HOP_OPEN_CMD"), "open override hook")
        try expect(script.contains("HOP_WAIT_TICKS"), "wait tick override hook")
        try expect(script.contains("mv \"$backup\" \"$app\""), "rollback move present")
    }

    static func testInstallScriptExecution() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("hop-install-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let fm = FileManager.default
        func runScript(_ scriptURL: URL, args: [String], env: [String: String] = [:]) throws -> Int32 {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/sh")
            p.arguments = [scriptURL.path] + args
            var e = ProcessInfo.processInfo.environment
            e["HOP_OPEN_CMD"] = "/usr/bin/true"
            for (k, v) in env { e[k] = v }
            p.environment = e
            p.standardInput = FileHandle.nullDevice
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try p.run()
            p.waitUntilExit()
            return p.terminationStatus
        }
        func makeCase(_ name: String) throws -> (plan: InstallPlan, script: URL) {
            let dir = root.appendingPathComponent(name, isDirectory: true)
            let app = dir.appendingPathComponent("轻跳.app", isDirectory: true)
            let plan = InstallPlan.make(appURL: app, parentPID: 1, uuid: UUID())
            try fm.createDirectory(at: app, withIntermediateDirectories: true)
            try Data("old".utf8).write(to: app.appendingPathComponent("version.txt"))
            try fm.createDirectory(at: plan.stagingDirectory, withIntermediateDirectories: true)
            try fm.createDirectory(at: plan.stagedAppURL, withIntermediateDirectories: true)
            try Data("new".utf8).write(to: plan.stagedAppURL.appendingPathComponent("version.txt"))
            let scriptURL = plan.scriptURL
            try InstallPlan.script(for: plan).write(to: scriptURL, atomically: true, encoding: .utf8)
            return (plan, scriptURL)
        }
        func exitedPID() throws -> Int32 {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/true")
            try p.run()
            p.waitUntilExit()
            return p.processIdentifier
        }
        func args(_ plan: InstallPlan, pid: Int32) -> [String] {
            ["\(pid)", plan.appURL.path, plan.stagedAppURL.path, plan.backupURL.path, plan.stagingDirectory.path]
        }
        let success = try makeCase("success")
        let rc1 = try runScript(success.script, args: args(success.plan, pid: try exitedPID()))
        try expectEqual(rc1, 0, "swap success exit code")
        try expectEqual(try String(contentsOf: success.plan.appURL.appendingPathComponent("version.txt"), encoding: .utf8), "new", "new app installed")
        try expect(!fm.fileExists(atPath: success.plan.backupURL.path), "backup removed after success")
        try expect(!fm.fileExists(atPath: success.plan.stagingDirectory.path), "staging removed after success")

        let rollback = try makeCase("rollback")
        try fm.removeItem(at: rollback.plan.stagedAppURL)
        let rc2 = try runScript(rollback.script, args: args(rollback.plan, pid: try exitedPID()))
        try expect(rc2 != 0, "rollback exits non-zero")
        try expectEqual(try String(contentsOf: rollback.plan.appURL.appendingPathComponent("version.txt"), encoding: .utf8), "old", "old app restored")
        try expect(!fm.fileExists(atPath: rollback.plan.backupURL.path), "backup moved back")

        let timeout = try makeCase("timeout")
        let sleeper = Process()
        sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep")
        sleeper.arguments = ["5"]
        try sleeper.run()
        defer { if sleeper.isRunning { sleeper.terminate() } }
        let rc3 = try runScript(timeout.script, args: args(timeout.plan, pid: sleeper.processIdentifier), env: ["HOP_WAIT_TICKS": "3"])
        try expect(rc3 != 0, "timeout exits non-zero")
        try expectEqual(try String(contentsOf: timeout.plan.appURL.appendingPathComponent("version.txt"), encoding: .utf8), "old", "timeout leaves old app untouched")
    }

    static func testDownloadHostPolicyAndDownloader() throws {
        try expect(DownloadHostPolicy.isAllowed("github.com"), "github allowed")
        try expect(DownloadHostPolicy.isAllowed("objects.githubusercontent.com"), "githubusercontent allowed")
        try expect(DownloadHostPolicy.isAllowed("release-assets.githubusercontent.com"), "release assets allowed")
        try expect(!DownloadHostPolicy.isAllowed("evil.example"), "evil host rejected")
        try expect(!DownloadHostPolicy.isAllowed("github.com.evil.example"), "suffix spoof rejected")
        try expect(!DownloadHostPolicy.isAllowed("evilgithub.com"), "prefix spoof rejected")
        try expect(!DownloadHostPolicy.isAllowed(nil), "nil host rejected")

        let asset = ReleaseAsset(
            name: "Hop-0.5.0.zip",
            size: 4,
            downloadURL: URL(string: "https://github.com/liuzhon4/hop/releases/download/v0.5.0/Hop-0.5.0.zip")!,
            sha256: String(repeating: "a", count: 64),
            signatureURL: URL(string: "https://github.com/liuzhon4/hop/releases/download/v0.5.0/Hop-0.5.0.zip.sig")!
        )
        StubURLProtocol.set([
            asset.downloadURL.absoluteString: (200, [:], Data("ZIP!".utf8)),
            asset.signatureURL!.absoluteString: (200, [:], Data("SIG!".utf8)),
            "https://github.com/liuzhon4/hop/releases/download/v0.5.0/redirect.zip": (302, ["Location": "https://evil.example/Hop-0.5.0.zip"], Data())
        ])
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        let downloader = URLSessionUpdateDownloader(configuration: config)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("hop-dl-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let recorder = ProgressRecorder()
        let box = AsyncResultBox<DownloadedUpdate>()
        let sem = DispatchSemaphore(value: 0)
        Task {
            do {
                box.value = try await downloader.download(asset: asset, signatureURL: asset.signatureURL, into: dir) { value in
                    recorder.record(value)
                }
            } catch {
                box.error = error
            }
            sem.signal()
        }
        sem.wait()
        if let error = box.error { throw error }
        let result = try expectValue(box.value, "download result")
        try expectEqual(try Data(contentsOf: result.zipURL), Data("ZIP!".utf8), "zip downloaded")
        try expectEqual(result.signatureFileURL.flatMap { try? Data(contentsOf: $0) }, Data("SIG!".utf8), "signature downloaded")
        try expectEqual(recorder.last, 1.0, "progress reaches 1.0")

        let redirectAsset = ReleaseAsset(
            name: "redirect.zip",
            size: 0,
            downloadURL: URL(string: "https://github.com/liuzhon4/hop/releases/download/v0.5.0/redirect.zip")!,
            sha256: String(repeating: "a", count: 64),
            signatureURL: nil
        )
        let redirectBox = AsyncResultBox<DownloadedUpdate>()
        let redirectSem = DispatchSemaphore(value: 0)
        Task {
            do {
                redirectBox.value = try await downloader.download(asset: redirectAsset, signatureURL: nil, into: dir.appendingPathComponent("redirect")) { _ in }
            } catch {
                redirectBox.error = error
            }
            redirectSem.signal()
        }
        redirectSem.wait()
        guard let redirectError = redirectBox.error as? UpdateCheckError else {
            throw TestFailure(description: "redirect to foreign host should throw UpdateCheckError")
        }
        try expectEqual(redirectError, .invalidDownloadURL, "redirect rejection error")
    }

    static func expectValue<T>(_ value: T?, _ message: String) throws -> T {
        guard let value else { throw TestFailure(description: "\(message): nil") }
        return value
    }

    static func testUpdateInstallerPipeline() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("hop-pipeline-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let zipURL = root.appendingPathComponent("update.zip")
        try Data("zip-bytes".utf8).write(to: zipURL)
        let sigURL = root.appendingPathComponent("update.zip.sig")
        let key = Curve25519.Signing.PrivateKey()
        let sig = try key.signature(for: Data("zip-bytes".utf8))
        try sig.write(to: sigURL)
        let pub = key.publicKey.rawRepresentation.base64EncodedString()
        let asset = ReleaseAsset(
            name: "Hop-0.5.0.zip",
            size: 9,
            downloadURL: URL(string: "https://github.com/liuzhon4/hop/releases/download/v0.5.0/Hop-0.5.0.zip")!,
            sha256: PayloadVerifier.sha256Hex(of: Data("zip-bytes".utf8)),
            signatureURL: URL(string: "https://github.com/liuzhon4/hop/releases/download/v0.5.0/Hop-0.5.0.zip.sig")!
        )
        let release = ReleaseInfo(
            version: SemanticVersion("0.5.0")!,
            tagName: "v0.5.0",
            title: "v0.5.0",
            notes: "",
            releasePageURL: URL(string: "https://github.com/liuzhon4/hop/releases/tag/v0.5.0")!,
            publishedAt: nil,
            asset: asset
        )
        let plan = InstallPlan.make(appURL: root.appendingPathComponent("installed/轻跳.app"), parentPID: 99, uuid: UUID())
        let launched = MutableBox<[[String]]>([])
        let entries = MutableBox<[String]>(["Hop.app/Contents/Info.plist"])
        let extractFakeApp: @Sendable (URL, URL) throws -> Void = { _, staging in
            let app = staging.appendingPathComponent("Hop.app", isDirectory: true)
            let contents = app.appendingPathComponent("Contents", isDirectory: true)
            try FileManager.default.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
            let plist: [String: Any] = [
                "CFBundleIdentifier": "com.liuzhon4.hop",
                "CFBundleShortVersionString": "0.5.0",
                "CFBundleExecutable": "PanelHelper",
                "CFBundlePackageType": "APPL"
            ]
            try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
                .write(to: contents.appendingPathComponent("Info.plist"))
            try Data("bin".utf8).write(to: contents.appendingPathComponent("MacOS/PanelHelper"))
        }
        let deps = UpdateInstallerDependencies(
            listArchiveEntries: { _ in entries.value },
            extract: extractFakeApp,
            verifyCodeSignature: { _ in },
            architecture: { _ in "arm64" },
            launchHelper: { _, args in launched.value.append(args) }
        )
        let installer = UpdateInstaller(dependencies: deps)
        let exp = AppBundleExpectation(bundleIdentifier: "com.liuzhon4.hop", version: "0.5.0", architecture: "arm64")
        let committed = InstallCancellation()
        try installer.install(downloaded: DownloadedUpdate(zipURL: zipURL, signatureFileURL: sigURL), release: release, plan: plan, expectation: exp, publicKeyBase64: pub, cancellation: committed)
        try expect(!committed.cancel(), "cancel rejected after helper launch committed")
        try expectEqual(launched.value.count, 1, "helper launched once")
        try expectEqual(launched.value[0].count, 5, "helper receives 5 args")
        try expect(launched.value[0][2].hasSuffix("Hop.app"), "helper receives located app path")
        try expect(fm.fileExists(atPath: plan.scriptURL.path), "install script written")
        try expect(try String(contentsOf: plan.scriptURL, encoding: .utf8).contains("HOP_OPEN_CMD"), "script content")

        launched.value.removeAll()
        entries.value = ["../evil"]
        try expectThrows("unsafe entry") {
            try installer.install(downloaded: DownloadedUpdate(zipURL: zipURL, signatureFileURL: sigURL), release: release, plan: InstallPlan.make(appURL: plan.appURL, parentPID: 99, uuid: UUID()), expectation: exp, publicKeyBase64: pub)
        }
        try expect(launched.value.isEmpty, "no helper launch on unsafe entry")

        entries.value = ["Hop.app/Contents/Info.plist"]
        try expectThrows("bad signature") {
            try installer.install(
                downloaded: DownloadedUpdate(zipURL: zipURL, signatureFileURL: sigURL),
                release: release,
                plan: InstallPlan.make(appURL: plan.appURL, parentPID: 99, uuid: UUID()),
                expectation: exp,
                publicKeyBase64: Curve25519.Signing.PrivateKey().publicKey.rawRepresentation.base64EncodedString()
            )
        }
        try expect(launched.value.isEmpty, "no helper launch on bad signature")

        let wrongVersionPlan = InstallPlan.make(appURL: plan.appURL, parentPID: 99, uuid: UUID())
        let wrongVersionDeps = UpdateInstallerDependencies(
            listArchiveEntries: { _ in ["Hop.app/Contents/Info.plist"] },
            extract: { _, staging in
                let app = staging.appendingPathComponent("Hop.app", isDirectory: true)
                let contents = app.appendingPathComponent("Contents", isDirectory: true)
                try FileManager.default.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
                let plist: [String: Any] = [
                    "CFBundleIdentifier": "com.liuzhon4.hop",
                    "CFBundleShortVersionString": "0.4.0",
                    "CFBundleExecutable": "PanelHelper",
                    "CFBundlePackageType": "APPL"
                ]
                try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
                    .write(to: contents.appendingPathComponent("Info.plist"))
                try Data("bin".utf8).write(to: contents.appendingPathComponent("MacOS/PanelHelper"))
            },
            verifyCodeSignature: { _ in },
            architecture: { _ in "arm64" },
            launchHelper: { _, _ in launched.value.append(["should-not-launch"]) }
        )
        try expectThrows("wrong version after extraction") {
            try UpdateInstaller(dependencies: wrongVersionDeps).install(
                downloaded: DownloadedUpdate(zipURL: zipURL, signatureFileURL: sigURL),
                release: release,
                plan: wrongVersionPlan,
                expectation: exp,
                publicKeyBase64: pub
            )
        }
        try expect(!fm.fileExists(atPath: wrongVersionPlan.stagingDirectory.path), "staging removed after verification failure")
        try expect(launched.value.isEmpty, "no helper launch on verification failure")

        let launchFailPlan = InstallPlan.make(appURL: plan.appURL, parentPID: 99, uuid: UUID())
        let launchFailDeps = UpdateInstallerDependencies(
            listArchiveEntries: { _ in ["Hop.app/Contents/Info.plist"] },
            extract: extractFakeApp,
            verifyCodeSignature: { _ in },
            architecture: { _ in "arm64" },
            launchHelper: { _, _ in throw UpdateInstallError.extractionFailed("boom") }
        )
        try expectThrows("helper launch failure") {
            try UpdateInstaller(dependencies: launchFailDeps).install(
                downloaded: DownloadedUpdate(zipURL: zipURL, signatureFileURL: sigURL),
                release: release,
                plan: launchFailPlan,
                expectation: exp,
                publicKeyBase64: pub
            )
        }
        try expect(!fm.fileExists(atPath: launchFailPlan.stagingDirectory.path), "staging removed after helper launch failure")
        try expect(launched.value.isEmpty, "helper failure does not count as launch")

        let cancelPlan = InstallPlan.make(appURL: plan.appURL, parentPID: 99, uuid: UUID())
        let cancellation = InstallCancellation()
        let cancelDeps = UpdateInstallerDependencies(
            listArchiveEntries: { _ in ["Hop.app/Contents/Info.plist"] },
            extract: { zip, staging in
                try extractFakeApp(zip, staging)
                _ = cancellation.cancel()
            },
            verifyCodeSignature: { _ in },
            architecture: { _ in "arm64" },
            launchHelper: { _, _ in launched.value.append(["should-not-launch"]) }
        )
        do {
            try UpdateInstaller(dependencies: cancelDeps).install(
                downloaded: DownloadedUpdate(zipURL: zipURL, signatureFileURL: sigURL),
                release: release,
                plan: cancelPlan,
                expectation: exp,
                publicKeyBase64: pub,
                cancellation: cancellation
            )
            throw TestFailure(description: "cancelled install: expected error")
        } catch is CancellationError {
        } catch let failure as TestFailure {
            throw failure
        } catch {
            throw TestFailure(description: "cancelled install: expected CancellationError, got \(error)")
        }
        try expect(!fm.fileExists(atPath: cancelPlan.stagingDirectory.path), "staging removed after cancellation")
        try expect(launched.value.isEmpty, "no helper launch after cancellation")
    }

    static func testReleaseNotesMarkdown() throws {
        let markdown = #"""
        # 轻跳 Hop v0.5.4

        支持 **Markdown** 更新说明。

        ## 本版亮点
        - 标题与粗体
        - 列表与 `代码`

        1. 下载
        2. 安装

        > 引用说明

        ```swift
        let ok = true
        ```
        """#
        let blocks = ReleaseNotesMarkdown.blocks(from: markdown)
        try expectEqual(blocks, [
            .heading(level: 1, text: "轻跳 Hop v0.5.4"),
            .paragraph("支持 **Markdown** 更新说明。"),
            .heading(level: 2, text: "本版亮点"),
            .bullet("标题与粗体"),
            .bullet("列表与 `代码`"),
            .numbered(index: 1, text: "下载"),
            .numbered(index: 2, text: "安装"),
            .quote("引用说明"),
            .codeBlock("let ok = true")
        ], "structured markdown blocks")

        let inline = ReleaseNotesMarkdown.inline("支持 **粗体** 与 `代码`")
        try expectEqual(String(inline.characters), "支持 粗体 与 代码", "inline markup is rendered not shown")
        let linked = ReleaseNotesMarkdown.inline("[发布说明](https://github.com/liuzhon4/hop/releases)")
        try expectEqual(String(linked.characters), "发布说明", "link label remains readable")
        let plain = ReleaseNotesMarkdown.plainText(from: markdown)
        try expect(plain.contains("支持 粗体") == false, "plain summary preserves content, not this fixture")
        try expect(plain.contains("支持 Markdown 更新说明"), "plain summary keeps paragraph")
        try expect(!plain.contains("**") && !plain.contains("`"), "plain summary has no markdown markers")

        try expect(ReleaseNotesLinkPolicy.isAllowed(URL(string: "https://github.com/liuzhon4/hop")!), "repository root allowed")
        try expect(ReleaseNotesLinkPolicy.isAllowed(URL(string: "https://github.com/liuzhon4/hop/releases/tag/v0.5.4")!), "release link allowed")
        try expect(!ReleaseNotesLinkPolicy.isAllowed(URL(string: "http://github.com/liuzhon4/hop")!), "http rejected")
        try expect(!ReleaseNotesLinkPolicy.isAllowed(URL(string: "https://example.com/liuzhon4/hop")!), "other host rejected")
        try expect(!ReleaseNotesLinkPolicy.isAllowed(URL(string: "https://github.com/other/repo")!), "other repository rejected")
    }

    static func testAppSignatureClassification() throws {
        try expectEqual(AppSignature.classify(certificateCount: 0, teamIdentifier: nil), .adHoc, "no certs is ad-hoc")
        try expectEqual(AppSignature.classify(certificateCount: 0, teamIdentifier: "TEAM"), .adHoc, "no certs with team string still ad-hoc")
        try expectEqual(AppSignature.classify(certificateCount: 1, teamIdentifier: nil), .selfSigned, "cert without team is self-signed")
        try expectEqual(AppSignature.classify(certificateCount: 1, teamIdentifier: ""), .selfSigned, "cert with empty team is self-signed")
        try expectEqual(AppSignature.classify(certificateCount: 1, teamIdentifier: "TEAM123"), .developerID, "cert with team is developer id")
    }

    static func testStateSnapshot() throws {
        let observation = sampleObservation()
        let snapshot = HelperStateSnapshot(
            helperPID: 123,
            axTrusted: true,
            screenCapturePreflight: false,
            frontmostPID: 42,
            frontmostBundle: "com.apple.TextEdit",
            helperIsFrontmost: false,
            folderPath: "/tmp/target",
            floatingVisible: true,
            floatingFrameTopLeft: [1, 2, 3, 4],
            locateButtonFrameTopLeft: [5, 6, 7, 8],
            copyButtonFrameTopLeft: [9, 10, 11, 12],
            statusText: "可定位",
            canLocate: true,
            isNavigating: false,
            detectedPanel: DetectedPanelSnapshot(observation: observation),
            lastOutcomeState: "succeeded",
            lastOutcomeReason: "ok",
            lastAction: "locate"
        )
        let data = try JSONEncoder().encode(snapshot)
        let decoded = try JSONDecoder().decode(HelperStateSnapshot.self, from: data)
        try expectEqual(decoded.helperPID, 123, "snapshot roundtrip")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("helper-state-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fileURL = directory.appendingPathComponent("state.json")
        StateSnapshotWriter(fileURL: fileURL).write(snapshot)
        let written = try JSONDecoder().decode(HelperStateSnapshot.self, from: Data(contentsOf: fileURL))
        try expectEqual(written.folderPath, "/tmp/target", "snapshot written")
        try expectEqual(written.detectedPanel?.windowNumber, 100, "panel snapshot written")
    }
}
