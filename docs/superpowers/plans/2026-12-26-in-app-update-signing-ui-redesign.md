# 轻跳应用内更新、自签名证书与设置界面重做 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 让轻跳在设置窗口内直接下载、校验、原子替换并重启完成自更新；发布签名改为稳定自签名证书以保留 TCC 授权；整体重做设置窗口 UI。

**Architecture:** 纯逻辑与校验链放 `PanelHelperCore`（`ReleaseAsset` 解码、SHA-256/Ed25519 校验、zip/App 校验、障碍与安装脚本、`UpdateState`+`LaunchPresentationPolicy`）与 `PanelProbeCore`（`AppSignature`）；App 层 `UpdateController` 编排 检查→下载→校验→安装→重启，SwiftUI 设置窗口拆为侧边栏 + 三个页面 + 组件文件；发布用自签名证书与 Ed25519 `.sig`，不改沙盒/不提权。

**Tech Stack:** Swift 6 / SwiftPM / macOS 14+；AppKit、SwiftUI、Combine、Foundation `URLSession`、CryptoKit、Security。

**Spec:** `docs/superpowers/specs/2026-12-26-in-app-update-signing-ui-redesign-design.md`

## Global Constraints

- 无第三方依赖；`platforms: [.macOS(.v14)]`；Swift 6 严格并发；本机 macOS 27.3（26C62）实测。
- App 保持 `LSUIElement`、无沙盒、不提权（不调用 `osascript ... administrator privileges`）；设置窗口由用户操作/引导打开时才激活。
- 生产代码不得提供绕过主机白名单/摘要/签名校验的环境变量或后门；测试只通过依赖注入与 dev-only `UpdateHarness`。
- 下载/签名 URL 只允许 `https` + `github.com` / `*.githubusercontent.com`（重定向同规则）；zip 资产必须是 `Hop-<version>.zip`，digest 必须是 GitHub 资产 `sha256:<64hex>`；`HopUpdatePublicKey` 非空时 `.sig` 必须存在且 Ed25519 校验通过；发布构建（`PANEL_HELPER_RELEASE_SIGN=1`）必须自签名且 `HopUpdatePublicKey` 非空。
- 自动检查只在 `autoCheckUpdates == true` 时进行且只取 release 元数据；下载/安装永远由用户点击触发；自动开关关闭时无自动请求。
- 安装只在同卷 staging + detached `/bin/sh` helper 中进行：先备份旧 App，新 App 移入失败必须恢复旧 App，最多等待父进程 30s（超时不改动文件）；障碍（Translocation/只读/不可写）不尝试替换。
- 启动自动打开只由一个 `LaunchPresentationPolicy` 决定：首次配置引导优先于“已更新到 vX”横幅；`lastUpdatedToVersion` 启动时播种到内存并立即从磁盘清空。
- `HopUpdatePublicKey` 提交在 `Info.plist`；运行签名类型由 `AppSignature.current()` 检测，不用公钥存在性当代理。
- 设置窗口 780×600 固定，5 个 SwiftUI 文件（`SettingsView`、`PermissionsSettingsView`、`UpdatesSettingsView`、`AboutSettingsView`、`SettingsComponents`）；文案与状态以 spec §5.7 为准；仅用 macOS 14 可用 API。
- `HelperSettings` 新字段全部 `decodeIfPresent` 默认值；旧 `settings.json` 兼容。
- 测试命令：`swift build --package-path PanelProbe --product axprobe`、`swift run --package-path PanelProbe PanelProbeCoreTests`、`swift run --package-path PanelHelper PanelHelperCoreTests`；打包：`./PanelHelper/scripts/build.sh`。
- 基线：`main` @ `b2ea268`（v0.4.0）；现有测试 159 + 35 通过。

## Review Focus

- 应用内更新在下载前/替换前遇到 Translocation、只读卷或不可写目录时不得下载或替换；安装脚本必须在父进程超时或新 App 移动失败时保持/恢复旧 App。由 Task 4（障碍/脚本执行/超时/回滚测试）、Task 6（管线障碍测试）、Task 12（真实 zip/codesign/app 副本 E2E）覆盖。
- 启动时“首次配置引导”和“已更新到 vX”两条自动打开路径冲突：未授权且版本变化必须优先权限引导，成功横幅只本次启动展示。由 Task 3 `LaunchPresentationPolicy` 测试与 Task 10 手动验收覆盖。
- 失败/下载/校验/安装期间点击菜单或定时器不得重新检查覆盖状态；取消下载必须按 `skippedVersion` 恢复 skipped 状态。由 Task 3 `UpdateState.canStartCheck/hasPendingUpdate/menuTitle/restoreAvailableAfterCancel` 测试覆盖。
- 恶意或异常的发布元数据：缺/非法 digest、非本仓库下载 URL、非 GitHub 重定向主机、篡改 zip/签名、zip 内 `../`/绝对路径、版本号或签名不符 → 必须拒绝且不替换。由 Task 1（decoder）、Task 2（verifier/zip/App 校验）、Task 5（重定向白名单）、Task 6（管线失败清理）覆盖。
- 自签名发布门禁与运行签名判定：发布构建误用 ad-hoc 或公钥为空必须失败；ad-hoc/自签名/Developer ID 的“授权保留”文案不能误报。由 Task 7 `AppSignature.classify` 测试、Task 11 `build.sh` 正反例验证、Task 12 真实签名校验覆盖。

---

## File Structure

| 文件 | 操作 | 职责 |
|---|---|---|
| `PanelHelperCore/UpdateChecking.swift` | 修改 | `ReleaseAsset`、assets/digest/.sig 解码与 URL 校验、新错误 case |
| `PanelHelperCore/UpdateVerification.swift` | 新增 | `PayloadVerifier`、`ArchivePathValidator`、`AppBundleValidator`、`SystemCodeSignatureVerifier`、`SystemArchitectureProvider` |
| `PanelHelperCore/UpdateState.swift` | 新增 | `UpdateState`/`Phase` 纯逻辑、`LaunchPresentationPolicy` |
| `PanelHelperCore/UpdateDownloading.swift` | 新增 | `UpdateDownloading`、`DownloadedUpdate`、`URLSessionUpdateDownloader`、`DownloadHostPolicy` |
| `PanelHelperCore/UpdateInstaller.swift` | 新增 | `InstallObstacle(Detector)`、`ShellQuote`、`InstallPlan`、`UpdateInstaller`、`UpdateInstallError` |
| `PanelHelperCore/Settings.swift` | 修改 | `lastUpdatedToVersion` 字段与 setter |
| `PanelProbeCore/AppSignature.swift` | 新增 | `AppSigningKind`、`AppSignature.classify/current()` |
| `PanelHelper/UpdateController.swift` | 重写 | 新状态机编排：检查、下载、校验、安装、重启、提醒、菜单标题 |
| `PanelHelper/SettingsViewModel.swift` | 修改 | `UpdateState`、签名信息、下载/取消/清横幅/定位文件动作、窗口可见性轮询 |
| `PanelHelper/SettingsWindowController.swift` | 修改 | 780×600、`show(tab: Tab?)`、miniaturize 停/恢复轮询 |
| `PanelHelper/SettingsView.swift` | 重写 | 根视图 + 侧边栏 + 内容切换 |
| `PanelHelper/SettingsComponents.swift` | 新增 | 卡片/瓦片/徽章/步骤条等组件 |
| `PanelHelper/PermissionsSettingsView.swift` | 新增 | 权限与模式页 |
| `PanelHelper/UpdatesSettingsView.swift` | 新增 | 更新页（版本卡/更新卡/进度卡/失败/成功横幅） |
| `PanelHelper/AboutSettingsView.swift` | 新增 | 关于页 |
| `PanelHelper/StatusItemController.swift` | 修改 | `onOpenPermissions` 与 `onOpenSettings` 拆分、更新菜单项标题 |
| `PanelHelper/AppDelegate.swift` | 修改 | 组装新 UpdateController/ViewModel/窗口、启动展示策略、菜单守卫、签名信息、更新应用回调 |
| `PanelHelper/Info.plist` | 修改 | `HopUpdatePublicKey`；Task 14 升版本 0.5.0/5 |
| `PanelHelper/Package.swift` | 修改 | 新增 dev-only `UpdateHarness` 可执行 target/product（不打包进 App） |
| `PanelHelper/Sources/UpdateHarness/main.swift` | 新增 | dev-only E2E harness（校验/安装真实 zip 到测试副本） |
| `PanelHelper/scripts/build.sh` | 修改 | `PANEL_HELPER_RELEASE_SIGN=1` 发布门禁（自签名 + DR `certificate leaf` + 公钥非空） |
| `PanelHelper/scripts/sign-update.sh` | 新增 | Ed25519 分离签名 `<zip>.sig` |
| `PanelHelper/scripts/run-update-e2e.sh` | 新增 | 自动化 E2E 脚本（fixture 副本替换 + 失败用例） |
| `PanelHelper/Tests/PanelHelperCoreTests/main.swift` | 修改 | 新增测试与 fixture 更新 |
| `docs/RELEASING.md`、`README.md`、`README.en.md`、`docs/PRIVACY.md`、`docs/ARCHITECTURE.md`、`CHANGELOG.md`、`PanelHelper/README.md` | 修改 | 发布签名/更新/隐私/测试数文档 |
| `docs/releases/v0.5.0.md` | 新增（Task 14） | v0.5.0 发布说明（含实际 SHA-256） |

---

### Task 0: 建功能分支并提交设计/计划文档

**Files:**
- Create/commit: `docs/superpowers/specs/2026-12-26-in-app-update-signing-ui-redesign-design.md`、`docs/superpowers/plans/2026-12-26-in-app-update-signing-ui-redesign.md`

**Interfaces:**
- Consumes: 无
- Produces: 干净分支 `feat/in-app-update-signing-ui-redesign`

- [ ] **Step 1: 建分支并确认基线**

```bash
git switch -c feat/in-app-update-signing-ui-redesign
swift build --package-path PanelProbe --product axprobe
swift run --package-path PanelProbe PanelProbeCoreTests
swift run --package-path PanelHelper PanelHelperCoreTests
./PanelHelper/scripts/build.sh
```
Expected: `159 tests passed`；`35 tests passed`；build 成功。

- [ ] **Step 2: 提交设计文档与实施计划**

```bash
git add docs/superpowers/specs/2026-12-26-in-app-update-signing-ui-redesign-design.md docs/superpowers/plans/2026-12-26-in-app-update-signing-ui-redesign.md
git commit -m "docs: add in-app update signing and UI redesign design and plan"
```

---

### Task 1: Release 资产解码与错误

**Files:**
- Modify: `PanelHelper/Sources/PanelHelperCore/UpdateChecking.swift`
- Test: `PanelHelper/Tests/PanelHelperCoreTests/main.swift`

**Interfaces:**
- Consumes: 现有 `SemanticVersion`、`ReleaseInfo`、`UpdateCheckError`、`GitHubReleaseDecoder`
- Produces:
```swift
public struct ReleaseAsset: Equatable, Codable, Sendable {
    public let name: String
    public let size: Int
    public let downloadURL: URL
    public let sha256: String
    public let signatureURL: URL?
    public init(name: String, size: Int, downloadURL: URL, sha256: String, signatureURL: URL?)
}
// ReleaseInfo 新增 public let asset: ReleaseAsset；init 追加 asset: ReleaseAsset 参数（位于 publishedAt 之后）
public enum UpdateCheckError: Error, Equatable, Sendable {
    // 既有 case 保留
    case missingUpdateAsset
    case invalidDigest
    case missingSignature
    case invalidDownloadURL
}
```
`GitHubReleaseDecoder` 新规则：见 spec §5.2（assets 解码；zip 资产名精确 `Hop-\(version).zip`；digest 必须 `sha256:<64hex>` 且保存小写；zip 与 `.sig` 的 `browser_download_url` 必须 https + `github.com` + `/liuzhon4/hop/releases/download/`；无 `.sig` 资产时 `signatureURL = nil`；缺 zip → `.missingUpdateAsset`；缺/非法 digest → `.invalidDigest`；URL 非法 → `.invalidDownloadURL`）。

- [ ] **Step 1: 写失败测试**

在测试文件顶部加 `import CryptoKit`；注册 `("github release asset decoding", testGitHubReleaseAssetDecoding),`；把现有 `testGitHubReleaseDecoder` 的 JSON 补上 `assets` 数组（包含合法 `Hop-0.4.0.zip` 资产），并把 `testUpdateEvaluatorScheduleAndAlertPolicy` 里 `ReleaseInfo(...)` 补上 `asset:`（可用测试辅助函数 `sampleReleaseAsset(version:)`）。新增：

```swift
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
        do { _ = try GitHubReleaseDecoder.decode(data: data); throw TestFailure(description: "\(message): expected error") }
        catch let error as UpdateCheckError { try expectEqual(error, expected, message) }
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
```
（空 digest 用 `"digest":""` 或 `null` 均触发 `.invalidDigest`；实现时 `digest` 为非可选字符串或可空均可，只要缺/空/非法都抛 `.invalidDigest`。）

- [ ] **Step 2: 运行测试确认失败**

Run: `swift run --package-path PanelHelper PanelHelperCoreTests`
Expected: 编译失败（`cannot find 'ReleaseAsset' in scope` 等）。

- [ ] **Step 3: 实现**

在 `UpdateChecking.swift` 新增 `ReleaseAsset`、扩展 `ReleaseInfo`/`UpdateCheckError`、在 `GitHubReleaseDecoder` 解码 `assets` 并按 §5.2 校验；`validateReleasePageURL` 保持不变。

- [ ] **Step 4: 运行测试确认通过**

Run: `swift run --package-path PanelHelper PanelHelperCoreTests`
Expected: `36 tests passed`。

- [ ] **Step 5: 提交**

```bash
git add PanelHelper/Sources/PanelHelperCore/UpdateChecking.swift PanelHelper/Tests/PanelHelperCoreTests/main.swift
git commit -m "feat: decode GitHub release update asset and digest"
```

---

### Task 2: 校验工具（SHA-256 / Ed25519 / zip 路径 / 新 App 校验）

**Files:**
- Create: `PanelHelper/Sources/PanelHelperCore/UpdateVerification.swift`
- Test: `PanelHelper/Tests/PanelHelperCoreTests/main.swift`

**Interfaces:**
- Consumes: `CryptoKit`、`Foundation`
- Produces:
```swift
public enum PayloadVerifier {
    public static func sha256Hex(of data: Data) -> String
    public static func sha256Hex(ofFileAt url: URL) throws -> String
    public static func verifyEd25519(signature: Data, payload: Data, publicKeyBase64: String) -> Bool
}
public enum ArchivePathValidator {
    public static func isSafeEntry(_ entry: String) -> Bool
}
public struct AppBundleExpectation: Equatable, Sendable {
    public let bundleIdentifier: String
    public let version: String
    public let architecture: String
    public init(bundleIdentifier: String, version: String, architecture: String)
}
public enum AppBundleValidationError: Error, Equatable, Sendable {
    case appNotFound, multipleApps, invalidBundleIdentifier(String)
    case versionMismatch(expected: String, actual: String)
    case architectureMismatch(expected: String, actual: String)
    case symlinkEscapesBundle(String)
    case codeSignatureInvalid(String)
}
public enum SystemCodeSignatureVerifier {
    public static func verify(_ appURL: URL) throws   // /usr/bin/codesign --verify --deep --strict
}
public enum SystemArchitectureProvider {
    public static func architecture(ofExecutableAt url: URL) -> String?  // /usr/bin/lipo -archs，包含当前架构则返回该架构
}
public enum AppBundleValidator {
    public static func locateApp(in extractionRoot: URL) throws -> URL
    public static func validate(
        appURL: URL,
        expectation: AppBundleExpectation,
        verifyCodeSignature: (URL) throws -> Void = SystemCodeSignatureVerifier.verify,
        architectureProvider: (URL) -> String? = SystemArchitectureProvider.architecture
    ) throws
}
```

- [ ] **Step 1: 写失败测试**

加测试文件辅助（注册前）：

```swift
func expectThrows(_ message: String, _ body: () throws -> Void) throws {
    do { try body(); throw TestFailure(description: "\(message): expected error") }
    catch is TestFailure { throw TestFailure(description: "\(message): expected error") }
    catch {}
}
```
注册 `("payload verifier sha256 and ed25519", testPayloadVerifier),` 与 `("archive path and app bundle validation", testArchivePathAndBundleValidation),`，并添加：

```swift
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
    try expectThrows("wrong bundle id") { try AppBundleValidator.validate(appURL: app, expectation: AppBundleExpectation(bundleIdentifier: "com.evil.app", version: "0.5.0", architecture: "arm64"), verifyCodeSignature: { _ in }, architectureProvider: { _ in "arm64" }) }
    try expectThrows("wrong version") { try AppBundleValidator.validate(appURL: app, expectation: AppBundleExpectation(bundleIdentifier: "com.liuzhon4.hop", version: "0.6.0", architecture: "arm64"), verifyCodeSignature: { _ in }, architectureProvider: { _ in "arm64" }) }
    try expectThrows("wrong architecture") { try AppBundleValidator.validate(appURL: app, expectation: AppBundleExpectation(bundleIdentifier: "com.liuzhon4.hop", version: "0.5.0", architecture: "arm64"), verifyCodeSignature: { _ in }, architectureProvider: { _ in "x86_64" }) }
    struct SigFailure: Error {}
    try expectThrows("signature failure") { try AppBundleValidator.validate(appURL: app, expectation: ok, verifyCodeSignature: { _ in throw SigFailure() }, architectureProvider: { _ in "arm64" }) }
    let escape = app.appendingPathComponent("Contents/escape")
    try FileManager.default.createSymbolicLink(at: escape, withDestinationURL: URL(fileURLWithPath: "/etc/hosts"))
    try expectThrows("symlink escape") { try AppBundleValidator.validate(appURL: app, expectation: ok, verifyCodeSignature: { _ in }, architectureProvider: { _ in "arm64" }) }
    try FileManager.default.removeItem(at: escape)
    let multi = root.appendingPathComponent("multi", isDirectory: true)
    _ = try makeApp(multi)
    try FileManager.default.copyItem(at: multi.appendingPathComponent("轻跳.app"), to: multi.appendingPathComponent("Second.app"))
    try expectThrows("multiple apps") { _ = try AppBundleValidator.locateApp(in: multi) }
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `swift run --package-path PanelHelper PanelHelperCoreTests`
Expected: 编译失败（`cannot find 'PayloadVerifier' in scope`）。

- [ ] **Step 3: 实现**

创建 `UpdateVerification.swift`：`PayloadVerifier`（流式 `SHA256`；`Curve25519.Signing.PublicKey(rawRepresentation:)` 校验，base64/长度非法返回 false）；`ArchivePathValidator`（拒绝空、绝对路径、`..` 段）；`AppBundleValidator`（`locateApp` 支持顶层或单层包装目录恰好一个 `.app`；读 `Contents/Info.plist` 校验 bundle ID/版本；`architectureProvider(executableURL)` 与 expectation 比较；遍历符号链接解析后必须仍在 bundle 根内；`verifyCodeSignature` 抛出时包装 `.codeSignatureInvalid`）；系统实现用 `Process` 调 `/usr/bin/codesign --verify --deep --strict <app>` 与 `/usr/bin/lipo -archs <exe>`。

- [ ] **Step 4: 运行测试确认通过**

Run: `swift run --package-path PanelHelper PanelHelperCoreTests`
Expected: `38 tests passed`。

- [ ] **Step 5: 提交**

```bash
git add PanelHelper/Sources/PanelHelperCore/UpdateVerification.swift PanelHelper/Tests/PanelHelperCoreTests/main.swift
git commit -m "feat: add update payload, archive and app bundle verification"
```

---

### Task 3: UpdateState 纯逻辑与启动展示策略

**Files:**
- Create: `PanelHelper/Sources/PanelHelperCore/UpdateState.swift`
- Test: `PanelHelper/Tests/PanelHelperCoreTests/main.swift`

**Interfaces:**
- Consumes: `ReleaseInfo`、`SemanticVersion`
- Produces:
```swift
public struct UpdateState: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        case idle, checking
        case upToDate(version: String)
        case available(ReleaseInfo, skipped: Bool)
        case downloading(ReleaseInfo, progress: Double)
        case verifying(ReleaseInfo)
        case installing(ReleaseInfo)
        case failed(ReleaseInfo?, message: String, downloadedFile: URL?)
    }
    public var phase: Phase
    public var lastCheckedAt: Date?
    public var skippedVersion: String?
    public var autoCheckEnabled: Bool
    public var lastUpdatedToVersion: String?
    public init()
    public var canStartCheck: Bool
    public var hasPendingUpdate: Bool
    public var menuTitle: String
    public mutating func restoreAvailableAfterCancel(_ release: ReleaseInfo)
}
public enum LaunchPresentation: Equatable, Sendable {
    case none, permissionsGuide
    case updateSuccess(version: String)
}
public enum LaunchPresentationPolicy {
    public static func decide(firstRun: Bool, versionChanged: Bool, authorized: Bool, updatedVersionMatches: Bool, currentVersion: String) -> LaunchPresentation
}
```
`canStartCheck`、`hasPendingUpdate`、`menuTitle`、`restoreAvailableAfterCancel`、`decide` 语义见 spec §5.6。

- [ ] **Step 1: 写失败测试**

注册 `("update state policy and launch presentation", testUpdateStatePolicyAndLaunchPresentation),` 并添加：

```swift
static func testUpdateStatePolicyAndLaunchPresentation() throws {
    let release = ReleaseInfo(
        version: SemanticVersion("0.5.0")!,
        tagName: "v0.5.0", title: "v0.5.0", notes: "",
        releasePageURL: URL(string: "https://github.com/liuzhon4/hop/releases/tag/v0.5.0")!,
        publishedAt: nil,
        asset: ReleaseAsset(
            name: "Hop-0.5.0.zip", size: 1,
            downloadURL: URL(string: "https://github.com/liuzhon4/hop/releases/download/v0.5.0/Hop-0.5.0.zip")!,
            sha256: String(repeating: "a", count: 64), signatureURL: nil
        )
    )
    func state(_ phase: UpdateState.Phase) -> UpdateState { var s = UpdateState(); s.phase = phase; return s }
    try expect(state(.idle).canStartCheck && state(.upToDate(version: "0.4.0")).canStartCheck, "idle/upToDate can check")
    try expect(state(.available(release, skipped: true)).canStartCheck, "skipped available can re-check")
    let manualFailure = UpdateState.Phase.failed(nil, message: "x", downloadedFile: nil)
    try expect(state(manualFailure).canStartCheck && !state(manualFailure).hasPendingUpdate, "manual failure can re-check without pending update")
    let blocked: [UpdateState.Phase] = [
        .checking, .available(release, skipped: false), .downloading(release, progress: 0.2),
        .verifying(release), .installing(release), .failed(release, message: "x", downloadedFile: nil)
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
    cancelState.skippedVersion = "0.5.0"; cancelState.restoreAvailableAfterCancel(release)
    try expectEqual(cancelState.phase, .available(release, skipped: true), "cancel restores skipped")
    cancelState.skippedVersion = nil; cancelState.restoreAvailableAfterCancel(release)
    try expectEqual(cancelState.phase, .available(release, skipped: false), "cancel restores unskipped")

    try expectEqual(LaunchPresentationPolicy.decide(firstRun: false, versionChanged: true, authorized: false, updatedVersionMatches: true, currentVersion: "0.5.0"), .permissionsGuide, "guide wins over banner")
    try expectEqual(LaunchPresentationPolicy.decide(firstRun: false, versionChanged: false, authorized: true, updatedVersionMatches: true, currentVersion: "0.5.0"), .updateSuccess(version: "0.5.0"), "success banner authorized")
    try expectEqual(LaunchPresentationPolicy.decide(firstRun: false, versionChanged: false, authorized: false, updatedVersionMatches: true, currentVersion: "0.5.0"), .updateSuccess(version: "0.5.0"), "success banner same version")
    try expectEqual(LaunchPresentationPolicy.decide(firstRun: false, versionChanged: false, authorized: true, updatedVersionMatches: false, currentVersion: "0.5.0"), .none, "no banner")
    try expectEqual(LaunchPresentationPolicy.decide(firstRun: true, versionChanged: false, authorized: true, updatedVersionMatches: false, currentVersion: "0.5.0"), .none, "authorized first run opens nothing")
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `swift run --package-path PanelHelper PanelHelperCoreTests`
Expected: 编译失败（`cannot find 'UpdateState' in scope`）。

- [ ] **Step 3: 实现** `UpdateState.swift`（`menuTitle` 进度用 `Int((progress * 100).rounded(.down))`；`decide` 优先级见 spec §5.6）。

- [ ] **Step 4: 运行测试确认通过**

Run: `swift run --package-path PanelHelper PanelHelperCoreTests`
Expected: `39 tests passed`。

- [ ] **Step 5: 提交**

```bash
git add PanelHelper/Sources/PanelHelperCore/UpdateState.swift PanelHelper/Tests/PanelHelperCoreTests/main.swift
git commit -m "feat: add update state and launch presentation policy"
```

---

### Task 4: 安装障碍、Shell 引用、InstallPlan 与 install.sh

**Files:**
- Create: `PanelHelper/Sources/PanelHelperCore/UpdateInstaller.swift`
- Test: `PanelHelper/Tests/PanelHelperCoreTests/main.swift`

**Interfaces:**
- Consumes: `Foundation`
- Produces:
```swift
public enum InstallObstacle: Equatable, Sendable {
    case translocated
    case notWritable(String)
    public var message: String { get }
}
public enum InstallObstacleDetector {
    public static func detect(appURL: URL, isWritable: (URL) -> Bool, isReadOnlyVolume: (URL) -> Bool) -> InstallObstacle?
}
public enum ShellQuote { public static func quote(_ value: String) -> String }
public struct InstallPlan: Equatable, Sendable {
    public let appURL: URL
    public let stagingDirectory: URL
    public let stagedAppURL: URL
    public let backupURL: URL
    public let scriptURL: URL
    public let parentPID: Int32
    public static func make(appURL: URL, parentPID: Int32, uuid: UUID = UUID()) -> InstallPlan
    public static func script(for plan: InstallPlan) -> String
    public func withStagedAppURL(_ url: URL) -> InstallPlan
}
```
`InstallPlan.make`：`stagingDirectory = appURL 父目录/.hop-update-<uuid>`，`backupURL = appURL 父目录/.hop-update-backup-<uuid>.app`，`stagedAppURL = stagingDirectory/轻跳.app`，`scriptURL = stagingDirectory/install.sh`。真实安装时 `UpdateInstaller` 以解压后定位到的实际 `.app` 路径（经 `withStagedAppURL`）作为 helper 参数（见 Task 6）。
（`UpdateInstaller` 类在 Task 6 加入同文件。）

- [ ] **Step 1: 写失败测试**

注册 `("install obstacle shell quote and script", testInstallObstacleShellQuoteAndScript),`，添加：

```swift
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

    let plan = InstallPlan.make(appURL: URL(fileURLWithPath: "/Applications/轻跳.app"), parentPID: 4321, uuid: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!)
    try expectEqual(plan.stagingDirectory.lastPathComponent, ".hop-update-11111111-1111-1111-1111-111111111111", "staging dir name")
    try expectEqual(plan.backupURL.lastPathComponent, ".hop-update-backup-11111111-1111-1111-1111-111111111111.app", "backup name")
    let script = InstallPlan.script(for: plan)
    try expect(script.contains("HOP_OPEN_CMD"), "open override hook")
    try expect(script.contains("HOP_WAIT_TICKS"), "wait tick override hook")
    try expect(script.contains("mv \"$backup\" \"$app\""), "rollback move present")
}
```

再注册 `("install script execution swap rollback timeout", testInstallScriptExecution),`：

```swift
static func testInstallScriptExecution() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("hop-install-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let fm = FileManager.default
    func runScript(_ scriptURL: URL, args: [String], env: [String: String] = [:], parent: Process? = nil) throws -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = [scriptURL.path] + args
        var e = ProcessInfo.processInfo.environment
        e["HOP_OPEN_CMD"] = "/usr/bin/true"
        for (k, v) in env { e[k] = v }
        p.environment = e
        p.standardInput = FileHandle.nullDevice; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try p.run(); p.waitUntilExit()
        return p.terminationStatus
    }
    func makeCase(_ name: String) throws -> (root: URL, plan: InstallPlan, script: URL, args: [String]) {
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
        return (dir, plan, scriptURL, ["1", app.path, plan.stagedAppURL.path, plan.backupURL.path, plan.stagingDirectory.path])
    }
    // success: parent already exited (pid 1 is launchd, but kill -0 1 as user may be forbidden -> use short-lived child)
    func exitedPID() throws -> Int32 {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/true"); try p.run(); p.waitUntilExit(); return p.processIdentifier
    }
    let success = try makeCase("success")
    let rc1 = try runScript(success.script, args: ["\(try exitedPID())", success.args[1], success.args[2], success.args[3], success.args[4]])
    try expectEqual(rc1, 0, "swap success exit code")
    try expectEqual(try String(contentsOf: success.plan.appURL.appendingPathComponent("version.txt"), encoding: .utf8), "new", "new app installed")
    try expect(!fm.fileExists(atPath: success.plan.backupURL.path), "backup removed after success")
    try expect(!fm.fileExists(atPath: success.plan.stagingDirectory.path), "staging removed after success")

    let rollback = try makeCase("rollback")
    try fm.removeItem(at: rollback.plan.stagedAppURL)
    let rc2 = try runScript(rollback.script, args: ["\(try exitedPID())", rollback.args[1], rollback.args[2], rollback.args[3], rollback.args[4]])
    try expect(rc2 != 0, "rollback exits non-zero")
    try expectEqual(try String(contentsOf: rollback.plan.appURL.appendingPathComponent("version.txt"), encoding: .utf8), "old", "old app restored")
    try expect(!fm.fileExists(atPath: rollback.plan.backupURL.path), "backup moved back")

    let timeout = try makeCase("timeout")
    let sleeper = Process(); sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep"); sleeper.arguments = ["5"]; try sleeper.run()
    defer { if sleeper.isRunning { sleeper.terminate() } }
    let rc3 = try runScript(timeout.script, args: ["\(sleeper.processIdentifier)", timeout.args[1], timeout.args[2], timeout.args[3], timeout.args[4]], env: ["HOP_WAIT_TICKS": "3"])
    try expect(rc3 != 0, "timeout exits non-zero")
    try expectEqual(try String(contentsOf: timeout.plan.appURL.appendingPathComponent("version.txt"), encoding: .utf8), "old", "timeout leaves old app untouched")
}
```
（`testInstallScriptExecution` 使用 `InstallPlan.make` 默认的 `stagedAppURL`（`stagingDirectory/轻跳.app`）与 `scriptURL`；`runScript` 的 `parent` 参数可省略。）

- [ ] **Step 2: 运行测试确认失败**

Run: `swift run --package-path PanelHelper PanelHelperCoreTests`
Expected: 编译失败（`cannot find 'InstallObstacleDetector' in scope`）。

- [ ] **Step 3: 实现**

`UpdateInstaller.swift` 实现障碍检测（`/AppTranslocation/` 前缀检查、父目录可写与卷只读闭包）、`ShellQuote`、`InstallPlan.make`、`InstallPlan.script(for:)`（模板见 spec §5.5；增加 `HOP_WAIT_TICKS="${HOP_WAIT_TICKS:-300}"` 并将 `i -gt` 比较对象替换为它；所有路径用 `ShellQuote.quote` 写入脚本）。

- [ ] **Step 4: 运行测试确认通过**

Run: `swift run --package-path PanelHelper PanelHelperCoreTests`
Expected: `41 tests passed`。

- [ ] **Step 5: 提交**

```bash
git add PanelHelper/Sources/PanelHelperCore/UpdateInstaller.swift PanelHelper/Tests/PanelHelperCoreTests/main.swift
git commit -m "feat: add install obstacles, shell quoting and atomic swap script"
```

---

### Task 5: 更新下载器与重定向白名单

**Files:**
- Create: `PanelHelper/Sources/PanelHelperCore/UpdateDownloading.swift`
- Test: `PanelHelper/Tests/PanelHelperCoreTests/main.swift`

**Interfaces:**
- Consumes: `ReleaseAsset`、`UpdateCheckError`、`Foundation`
- Produces:
```swift
public enum DownloadHostPolicy {
    public static func isAllowed(_ host: String?) -> Bool
}
public struct DownloadedUpdate: Equatable, Sendable {
    public let zipURL: URL
    public let signatureFileURL: URL?
    public init(zipURL: URL, signatureFileURL: URL?)
}
public protocol UpdateDownloading: Sendable {
    func download(asset: ReleaseAsset, signatureURL: URL?, into directory: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> DownloadedUpdate
}
public final class URLSessionUpdateDownloader: NSObject, UpdateDownloading, @unchecked Sendable {
    public init(configuration: URLSessionConfiguration? = nil)
    public func download(asset: ReleaseAsset, signatureURL: URL?, into directory: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> DownloadedUpdate
}
```
`DownloadHostPolicy.isAllowed`：host 小写后等于 `github.com` 或以 `.githubusercontent.com` 结尾；空/nil false。下载器要点见 spec §5.4（重定向 delegate 仅允许白名单 host，拒绝抛 `.invalidDownloadURL`；zip 进度 0…1；`.sig` 下载到 `zipURL.appendingPathExtension("sig")` 或目录内 `<zipname>.sig`；取消时清理目录并抛出 `CancellationError`；ephemeral 默认配置，超时请求 15s / 资源 120s，无 Cookie）。

- [ ] **Step 1: 写失败测试**

注册 `("download host policy and downloader", testDownloadHostPolicyAndDownloader),`，添加（含一个最小 `URLProtocol` 桩）：

```swift
final class StubURLProtocol: URLProtocol {
    static var responses: [String: (status: Int, headers: [String: String], body: Data)] = [:]
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url?.absoluteString, let entry = Self.responses[url] else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL)); return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: entry.status, httpVersion: "HTTP/1.1", headerFields: entry.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: entry.body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

static func testDownloadHostPolicyAndDownloader() throws {
    try expect(DownloadHostPolicy.isAllowed("github.com"), "github allowed")
    try expect(DownloadHostPolicy.isAllowed("objects.githubusercontent.com"), "githubusercontent allowed")
    try expect(DownloadHostPolicy.isAllowed("release-assets.githubusercontent.com"), "release assets allowed")
    try expect(!DownloadHostPolicy.isAllowed("evil.example"), "evil host rejected")
    try expect(!DownloadHostPolicy.isAllowed("github.com.evil.example"), "suffix spoof rejected")
    try expect(!DownloadHostPolicy.isAllowed("evilgithub.com"), "prefix spoof rejected")
    try expect(!DownloadHostPolicy.isAllowed(nil), "nil host rejected")

    let asset = ReleaseAsset(name: "Hop-0.5.0.zip", size: 4,
        downloadURL: URL(string: "https://github.com/liuzhon4/hop/releases/download/v0.5.0/Hop-0.5.0.zip")!,
        sha256: String(repeating: "a", count: 64),
        signatureURL: URL(string: "https://github.com/liuzhon4/hop/releases/download/v0.5.0/Hop-0.5.0.zip.sig")!)
    StubURLProtocol.responses = [
        asset.downloadURL.absoluteString: (200, [:], Data("ZIP!".utf8)),
        asset.signatureURL!.absoluteString: (200, [:], Data("SIG!".utf8))
    ]
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [StubURLProtocol.self]
    let downloader = URLSessionUpdateDownloader(configuration: config)
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("hop-dl-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let progressLock = NSLock()
    var progressValues: [Double] = []
    let result = try await downloader.download(asset: asset, signatureURL: asset.signatureURL, into: dir) { value in
        progressLock.lock(); progressValues.append(value); progressLock.unlock()
    }
    try expectEqual(try Data(contentsOf: result.zipURL), Data("ZIP!".utf8), "zip downloaded")
    try expectEqual(result.signatureFileURL.flatMap { try? Data(contentsOf: $0) }, Data("SIG!".utf8), "signature downloaded")
    try expectEqual(progressValues.last, 1.0, "progress reaches 1.0")
}
```
（`testDownloadHostPolicyAndDownloader` 为 `async throws`：`PanelHelperCoreTests` 的测试数组是同步闭包；请把该测试实现为同步入口，用 `let semaphore = DispatchSemaphore(value: 0)` + `Task { ...; semaphore.signal() }` + `semaphore.wait()` 包装异步下载并捕获错误后再断言，保持测试框架不变。重定向拒绝用额外用例：`StubURLProtocol.responses` 返回 302 + `Location: https://evil.example/x.zip`，断言下载抛出 `UpdateCheckError.invalidDownloadURL`。`URLProtocol` 的 302 需在 `startLoading` 中调用 `client?.urlProtocol(self, wasRedirectedTo:newRequest:redirectResponse:)` 或返回 302 响应；实现时选择可工作的方式。）

- [ ] **Step 2: 运行测试确认失败**

Run: `swift run --package-path PanelHelper PanelHelperCoreTests`
Expected: 编译失败（`cannot find 'DownloadHostPolicy' in scope`）。

- [ ] **Step 3: 实现**

创建 `UpdateDownloading.swift`：`DownloadHostPolicy`；`URLSessionUpdateDownloader` 使用私有 `URLSession(configuration:delegate:delegateQueue:)`，实现 `URLSessionDownloadDelegate`（`didWriteData` 计算进度、`didFinishDownloadingTo` 移动到目标目录、`didCompleteWithError` 恢复 continuation）与 `URLSessionTaskDelegate.urlSession(_:task:willPerformHTTPRedirection:newRequest:completionHandler:)`（`DownloadHostPolicy.isAllowed(newRequest.url?.host)` 才 `completionHandler(newRequest)`，否则 `completionHandler(nil)` 并记录拒绝错误 → 抛 `.invalidDownloadURL`）；`download` 用 `withTaskCancellationHandler` 支持取消并清理目录。

- [ ] **Step 4: 运行测试确认通过**

Run: `swift run --package-path PanelHelper PanelHelperCoreTests`
Expected: `42 tests passed`。

- [ ] **Step 5: 提交**

```bash
git add PanelHelper/Sources/PanelHelperCore/UpdateDownloading.swift PanelHelper/Tests/PanelHelperCoreTests/main.swift
git commit -m "feat: add update downloader with GitHub redirect allowlist"
```

---

### Task 6: UpdateInstaller 管线（校验、解压、校验 App、启动 helper）

**Files:**
- Modify: `PanelHelper/Sources/PanelHelperCore/UpdateInstaller.swift`
- Test: `PanelHelper/Tests/PanelHelperCoreTests/main.swift`

**Interfaces:**
- Consumes: Task 2 校验器、Task 4 安装计划/脚本、`DownloadedUpdate`
- Produces:
```swift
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
    public static let live: UpdateInstallerDependencies
}
public final class UpdateInstaller: Sendable {
    public init(dependencies: UpdateInstallerDependencies = .live)
    public func install(
        downloaded: DownloadedUpdate,
        release: ReleaseInfo,
        plan: InstallPlan,
        expectation: AppBundleExpectation,
        publicKeyBase64: String?
    ) throws
}
```
安装顺序（spec §5.3/§5.5）：校验 digest → 若 `publicKeyBase64` 非空校验 `.sig`（缺失 `.missingSignature`，失败 `.signatureInvalid`）→ `listArchiveEntries` 全部 `ArchivePathValidator.isSafeEntry`（否则 `.unsafeArchiveEntry` 并清理）→ 创建 staging 目录（`0700`）→ `extract(zip, staging)` → `AppBundleValidator.locateApp(in: staging)` + `validate(...)`（失败清理 staging 并抛 `.verificationFailed`）→ 用 `plan.withStagedAppURL(locatedAppURL)` 写 `install.sh`（`InstallPlan.script(for:)`）→ `launchHelper(scriptURL, [parentPID, appURL, locatedAppURL, backupURL, stagingDirectory])`（失败清理 staging 并抛 `.helperLaunchFailed`），`stagingDirectory` 内无残留 `.app` 以原始 `轻跳.app` 之外的名字时也不会被误用。`live` 用 `/usr/bin/unzip -Z1`、`/usr/bin/ditto -x -k`、`SystemCodeSignatureVerifier`、`SystemArchitectureProvider`、`/bin/sh` Process（null 设备）。

- [ ] **Step 1: 写失败测试**

注册 `("update installer pipeline", testUpdateInstallerPipeline),`，添加：

```swift
static func testUpdateInstallerPipeline() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("hop-pipeline-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let fm = FileManager.default
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    let zipURL = root.appendingPathComponent("update.zip")
    try Data("zip-bytes".utf8).write(to: zipURL)
    let sigURL = root.appendingPathComponent("update.zip.sig")
    try Data("sig-bytes".utf8).write(to: sigURL)
    let key = Curve25519.Signing.PrivateKey()
    let sig = try key.signature(for: Data("zip-bytes".utf8))
    try sig.write(to: sigURL)
    let pub = key.publicKey.rawRepresentation.base64EncodedString()
    let asset = ReleaseAsset(name: "Hop-0.5.0.zip", size: 9, downloadURL: URL(string: "https://github.com/liuzhon4/hop/releases/download/v0.5.0/Hop-0.5.0.zip")!, sha256: PayloadVerifier.sha256Hex(of: Data("zip-bytes".utf8)), signatureURL: URL(string: "https://github.com/liuzhon4/hop/releases/download/v0.5.0/Hop-0.5.0.zip.sig")!)
    let release = ReleaseInfo(version: SemanticVersion("0.5.0")!, tagName: "v0.5.0", title: "v0.5.0", notes: "", releasePageURL: URL(string: "https://github.com/liuzhon4/hop/releases/tag/v0.5.0")!, publishedAt: nil, asset: asset)
    let plan = InstallPlan.make(appURL: root.appendingPathComponent("installed/轻跳.app"), parentPID: 99, uuid: UUID())
    var launched: [[String]] = []
    var entries = ["Hop.app/Contents/Info.plist"]
    @Sendable func extractFakeApp(_ zip: URL, _ staging: URL) throws {
        let app = staging.appendingPathComponent("Hop.app", isDirectory: true)
        let contents = app.appendingPathComponent("Contents", isDirectory: true)
        try fm.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
        let plist: [String: Any] = ["CFBundleIdentifier": "com.liuzhon4.hop", "CFBundleShortVersionString": "0.5.0", "CFBundleExecutable": "PanelHelper", "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
        try Data("bin".utf8).write(to: contents.appendingPathComponent("MacOS/PanelHelper"))
    }
    let deps = UpdateInstallerDependencies(
        listArchiveEntries: { _ in entries },
        extract: extractFakeApp,
        verifyCodeSignature: { _ in },
        architecture: { _ in "arm64" },
        launchHelper: { _, args in launched.append(args) }
    )
    let installer = UpdateInstaller(dependencies: deps)
    let exp = AppBundleExpectation(bundleIdentifier: "com.liuzhon4.hop", version: "0.5.0", architecture: "arm64")
    try installer.install(downloaded: DownloadedUpdate(zipURL: zipURL, signatureFileURL: sigURL), release: release, plan: plan, expectation: exp, publicKeyBase64: pub)
    try expectEqual(launched.count, 1, "helper launched once")
    try expectEqual(launched[0].count, 5, "helper receives 5 args")
    try expect(launched[0][2].hasSuffix("Hop.app"), "helper receives located app path")
    try expect(fm.fileExists(atPath: plan.scriptURL.path), "install script written")
    try expect(try String(contentsOf: plan.scriptURL, encoding: .utf8).contains("HOP_OPEN_CMD"), "script content")
    // 失败场景：不安全条目 → 不启动 helper 且清理 staging
    launched.removeAll()
    entries = ["../evil"]
    try expectThrows("unsafe entry") {
        try installer.install(downloaded: DownloadedUpdate(zipURL: zipURL, signatureFileURL: sigURL), release: release, plan: InstallPlan.make(appURL: plan.appURL, parentPID: 99, uuid: UUID()), expectation: exp, publicKeyBase64: pub)
    }
    try expect(launched.isEmpty, "no helper launch on unsafe entry")
    // 签名不匹配
    entries = ["Hop.app/Contents/Info.plist"]
    try expectThrows("bad signature") {
        try installer.install(downloaded: DownloadedUpdate(zipURL: zipURL, signatureFileURL: sigURL), release: release, plan: InstallPlan.make(appURL: plan.appURL, parentPID: 99, uuid: UUID()), expectation: exp, publicKeyBase64: Curve25519.Signing.PrivateKey().publicKey.rawRepresentation.base64EncodedString())
    }
    try expect(launched.isEmpty, "no helper launch on bad signature")
}
```
（`@Sendable func extractFakeApp` 若在闭包上下文中嵌套声明有编译限制，可改为同签名局部变量 `let extractFakeApp: @Sendable (URL, URL) throws -> Void = { _, staging in ... }`；`plan.scriptURL` 断言需在 install 成功后检查。）

- [ ] **Step 2: 运行测试确认失败**

Run: `swift run --package-path PanelHelper PanelHelperCoreTests`
Expected: 编译失败（`cannot find 'UpdateInstallerDependencies' in scope`）。

- [ ] **Step 3: 实现** `UpdateInstaller` 管线与 `.live` 依赖（用 `Process` 调 `unzip`/`ditto`/`codesign`/`sh`；`unzip -Z1` 输出按行拆分为条目，非零退出抛错；staging 清理用 `defer` 风格在失败路径 `removeItem`）。

- [ ] **Step 4: 运行测试确认通过**

Run: `swift run --package-path PanelHelper PanelHelperCoreTests`
Expected: `43 tests passed`。

- [ ] **Step 5: 提交**

```bash
git add PanelHelper/Sources/PanelHelperCore/UpdateInstaller.swift PanelHelper/Tests/PanelHelperCoreTests/main.swift
git commit -m "feat: add update installer pipeline with verification and helper launch"
```

---

### Task 7: AppSignature 运行签名类型检测

**Files:**
- Create: `PanelProbe/Sources/PanelProbeCore/AppSignature.swift`
- Test: `PanelHelper/Tests/PanelHelperCoreTests/main.swift`

**Interfaces:**
- Consumes: `Security`（`SecCodeCopySelf`、`SecCodeCopySigningInformation`、`kSecCSSigningInformation`、`kSecCodeInfoCertificates`、`kSecCodeInfoTeamIdentifier`）
- Produces:
```swift
public enum AppSigningKind: Equatable, Sendable {
    case adHoc, selfSigned, developerID, unknown
}
public enum AppSignature {
    public static func classify(certificateCount: Int, teamIdentifier: String?) -> AppSigningKind
    public static func current() -> AppSigningKind
}
```
`classify`：`certificateCount == 0` → `.adHoc`；证书非空且 `teamIdentifier` 非空 → `.developerID`；证书非空且 team 空/nil → `.selfSigned`。`current()` 读取自身签名信息，失败 `.unknown`。

- [ ] **Step 1: 写失败测试**

注册 `("app signature classification", testAppSignatureClassification),`，添加：

```swift
static func testAppSignatureClassification() throws {
    try expectEqual(AppSignature.classify(certificateCount: 0, teamIdentifier: nil), .adHoc, "no certs is ad-hoc")
    try expectEqual(AppSignature.classify(certificateCount: 0, teamIdentifier: "TEAM"), .adHoc, "no certs with team string still ad-hoc")
    try expectEqual(AppSignature.classify(certificateCount: 1, teamIdentifier: nil), .selfSigned, "cert without team is self-signed")
    try expectEqual(AppSignature.classify(certificateCount: 1, teamIdentifier: ""), .selfSigned, "cert with empty team is self-signed")
    try expectEqual(AppSignature.classify(certificateCount: 1, teamIdentifier: "TEAM123"), .developerID, "cert with team is developer id")
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `swift run --package-path PanelHelper PanelHelperCoreTests`
Expected: 编译失败（`cannot find 'AppSignature' in scope`）。

- [ ] **Step 3: 实现** `AppSignature.swift`。

- [ ] **Step 4: 运行测试确认通过**

Run: `swift run --package-path PanelHelper PanelHelperCoreTests && swift build --package-path PanelProbe --product axprobe`
Expected: `44 tests passed`；`Build complete!`。

- [ ] **Step 5: 提交**

```bash
git add PanelProbe/Sources/PanelProbeCore/AppSignature.swift PanelHelper/Tests/PanelHelperCoreTests/main.swift
git commit -m "feat: classify app code signing kind at runtime"
```

---

### Task 8: HelperSettings.lastUpdatedToVersion

**Files:**
- Modify: `PanelHelper/Sources/PanelHelperCore/Settings.swift`
- Test: `PanelHelper/Tests/PanelHelperCoreTests/main.swift`（扩展现有 `testHelperSettingsUpdateFields`）

**Interfaces:**
- Consumes: `HelperSettings`、`SettingsStore`
- Produces:
```swift
// HelperSettings
public var lastUpdatedToVersion: String?
// init(..., lastLaunchedVersion: String? = nil, lastUpdatedToVersion: String? = nil)
// SettingsStore
@discardableResult public func setLastUpdatedToVersion(_ version: String?) throws -> HelperSettings
```

- [ ] **Step 1: 扩展测试**

在 `testHelperSettingsUpdateFields` 中追加断言：默认 `lastUpdatedToVersion == nil`；`try store.setLastUpdatedToVersion("0.5.0")` 后 `store.load().lastUpdatedToVersion == "0.5.0"`；`setLastUpdatedToVersion(nil)` 后回 nil；旧 JSON（无该键）解码为 nil。

- [ ] **Step 2: 运行测试确认失败**

Run: `swift run --package-path PanelHelper PanelHelperCoreTests`
Expected: 编译失败（`HelperSettings` 没有 `lastUpdatedToVersion`）。

- [ ] **Step 3: 实现** `Settings.swift` 字段、`CodingKeys`、`decodeIfPresent`、init 参数、setter。

- [ ] **Step 4: 运行测试确认通过**

Run: `swift run --package-path PanelHelper PanelHelperCoreTests`
Expected: `44 tests passed`。

- [ ] **Step 5: 提交**

```bash
git add PanelHelper/Sources/PanelHelperCore/Settings.swift PanelHelper/Tests/PanelHelperCoreTests/main.swift
git commit -m "feat: persist last updated version for success banner"
```

---

### Task 9: UpdateController 重写 + 最小临时 UI 适配

**Files:**
- Modify: `PanelHelper/Sources/PanelHelper/UpdateController.swift`
- Modify: `PanelHelper/Sources/PanelHelper/SettingsViewModel.swift`
- Modify: `PanelHelper/Sources/PanelHelper/SettingsView.swift`（最小临时适配，Task 10 整体替换）
- Modify: `PanelHelper/Sources/PanelHelper/AppDelegate.swift`（接线；启动策略在 Task 10 完成）

**Interfaces:**
- Consumes: Task 1/3/5/6 类型、`SettingsStore`、`AppSignature` 不需要（Task 10）
- Produces:
```swift
@MainActor
final class UpdateController: NSObject {
    private(set) var state: UpdateState
    var onStateChange: ((UpdateState) -> Void)?
    var onMenuTitleChange: ((String) -> Void)?
    var onOpenSettings: (() -> Void)?
    init(
        fetch: @escaping @Sendable () async throws -> ReleaseInfo,
        downloader: UpdateDownloading,
        installer: UpdateInstaller,
        settingsStore: SettingsStore,
        currentVersion: SemanticVersion,
        publicKeyBase64: String?,
        now: @escaping () -> Date = Date.init
    )
    func start(); func stop()
    func setAutoCheckEnabled(_ enabled: Bool)
    func checkNow(manual: Bool = true)
    func skip(_ release: ReleaseInfo); func unskip()
    func downloadAndInstall(_ release: ReleaseInfo)
    func cancelDownload()
    func clearLastUpdatedBanner()
    func seedLastUpdatedVersion(_ version: String?)
    func hasKnownAvailableUpdate() -> Bool
    func menuTitle() -> String
}
// SettingsViewModel：@Published private(set) var updateState: UpdateState；新增闭包
// downloadAndInstall: (ReleaseInfo) -> Void、cancelDownload: () -> Void、clearLastUpdatedBanner: () -> Void；
// applyUpdateState(_ state: UpdateState)；updateStateProvider: () -> UpdateState
```

- [ ] **Step 1: 重写 UpdateController**

按 spec §5.6 实现：初始 state 从 settings 读 `autoCheckUpdates`、`lastUpdateCheckAt`、`skippedUpdateVersion`；`start()` 5s + 3600s Timer 守卫 `autoCheckEnabled && state.canStartCheck && isDue`；`checkNow` guard `state.canStartCheck` 且无进行中任务，成功写 `lastUpdateCheckAt`、用 `UpdateEvaluator` 更新 phase，自动检查发现新版本且 `shouldAutoNotify` 时弹 NSAlert（标题 `发现新版本 vX.Y.Z`，按钮 `下载并安装` / `稍后`；前者调用 `onOpenSettings?()` 再 `downloadAndInstall(release)`）；失败仅手动检查写 `.failed(nil, message, downloadedFile: nil)`；错误文案映射补充新 `UpdateCheckError` case（见 spec §5.2）与 `UpdateInstallError`；`downloadAndInstall` 按 spec（障碍预检 → downloading → verifying → 复检障碍 → installer.install → installing → 写 `lastUpdatedToVersion` → 0.4s → `NSApp.terminate(nil)`）；`cancelDownload` 取消任务、清理临时目录、`state.restoreAvailableAfterCancel(release)`；`skip/unskip` 更新 settings 与 `available` skipped 标记；`seedLastUpdatedVersion` / `clearLastUpdatedBanner` 维护内存 `state.lastUpdatedToVersion`；`menuTitle()`/`hasKnownAvailableUpdate()` 转发 `UpdateState`。

- [ ] **Step 2: 更新 SettingsViewModel 与临时适配 SettingsView**

`SettingsViewModel`：`updateState: UpdateState`、`applyUpdateState(_:)`、`updateStateProvider` 类型改 `UpdateState`、新增 `downloadAndInstall/cancelDownload/clearLastUpdatedBanner` 闭包与转发方法。旧 `SettingsView.swift` 做最小适配使其编译（如 `model.updateState.isBusy` 用 `phase == .checking || downloading/verifying/installing` 临时计算；结果区用 `phase` 映射为简短文本），旧布局将在 Task 10 完全替换。

- [ ] **Step 3: 更新 AppDelegate 接线**

`updateStateProvider` 兜底 `UpdateState()`；构造 `URLSessionUpdateDownloader()`、`UpdateInstaller()`，读取 `Bundle.main.object(forInfoDictionaryKey: "HopUpdatePublicKey") as? String` 传给 `UpdateController(publicKeyBase64:)`；新闭包接到 controller；`updateController.onOpenSettings = { [weak self] in self?.openSettings(tab: .updates) }`；`handleCheckUpdatesMenu()` 改为 `openSettings(tab: .updates)`，仅 `!updateController.hasKnownAvailableUpdate() && updateController.state.canStartCheck` 时 `checkNow(manual: true)`。

- [ ] **Step 4: 编译确认**

Run: `swift build --package-path PanelHelper --product PanelHelper && ./PanelHelper/scripts/build.sh`
Expected: `Build complete!`；`Built .../轻跳.app (ad-hoc signed, development only)`。

- [ ] **Step 5: 提交**

```bash
git add PanelHelper/Sources/PanelHelper/UpdateController.swift PanelHelper/Sources/PanelHelper/SettingsViewModel.swift PanelHelper/Sources/PanelHelper/SettingsView.swift PanelHelper/Sources/PanelHelper/AppDelegate.swift
git commit -m "feat: drive updates through download, verify and install state machine"
```

---

### Task 10: 设置窗口 UI 重做 + 启动展示策略 + 窗口/菜单集成

**Files:**
- Create: `PanelHelper/Sources/PanelHelper/SettingsComponents.swift`、`PermissionsSettingsView.swift`、`UpdatesSettingsView.swift`、`AboutSettingsView.swift`
- Modify: `PanelHelper/Sources/PanelHelper/SettingsView.swift`（重写为根 + 侧边栏）、`SettingsViewModel.swift`、`SettingsWindowController.swift`、`StatusItemController.swift`、`AppDelegate.swift`

**Interfaces:**
- Consumes: Task 3 `LaunchPresentationPolicy`、Task 7 `AppSignature`、Task 9 的 controller/state、`HelperSettings.lastUpdatedToVersion`
- Produces:
```swift
// SettingsViewModel 新增（downloadAndInstall / cancelDownload / clearLastUpdatedBanner 已在 Task 9 加入）
@Published private(set) var signingKind: AppSigningKind
let publicKeyConfigured: Bool
var revealInFinder: (URL) -> Void
func reveal(_ url: URL)
// init 追加 signingKindProvider: () -> AppSigningKind、publicKeyConfigured: Bool
// SettingsWindowController
func show(tab: SettingsViewModel.Tab?)   // nil 保持当前栏，首次默认 .permissions；780×600；miniaturize 停/恢复轮询
// StatusItemController
var onOpenPermissions: (() -> Void)?    // 「辅助功能权限」项
var onOpenSettings: (() -> Void)?       // 「设置…」项
var onCheckUpdates: (() -> Void)?
```

- [ ] **Step 1: 创建组件与三个页面（按 spec §5.7 文案与布局）**

- `SettingsComponents.swift`：`SettingsCard`（12pt 圆角、controlBackgroundColor、0.5pt separator 描边、轻阴影）、`SettingsBadge`（语义色 12% 底）、`StatusTile`（图标 + 标签 + 值徽章 + accessibilityLabel）、`ModeComparisonCard`（图标/标题/当前徽章/三条要点/`DisclosureGroup("详细说明")`）、`SetupStepper`（编号圆点 + 连线）、`SettingsSectionTitle`。
- `PermissionsSettingsView.swift`：标题 + Hero 状态卡（含 `打开系统设置` / `重新检测`）+ 2×2 `LazyVGrid` 状态瓦片 + `showsPostEventWarning` 橙色提示条 + 两张 `ModeComparisonCard`（旧系统单卡）+ `SetupStepper` 5 步（旧系统 2 步）。文案严格照 spec §5.7。
- `UpdatesSettingsView.swift`：版本 Hero 卡、可用更新卡、进度卡（`ProgressView(value:)` / 不确定进度 + 取消按钮）、失败横幅（`downloadedFile != nil` 才显示“在 Finder 中显示”，`重试` → `model.checkUpdates()`/`downloadAndInstall` 依 phase 决定，“在 GitHub 上查看” → `model.openURL(release.releasePageURL)`）、自动检查卡、成功横幅（副文案按 `signingKind` 与授权状态）、底部签名/隐私小字；按钮按 phase 禁用。
- `AboutSettingsView.swift`：居中图标 96、名称/版本/简介、分组卡片（GitHub 仓库、隐私说明链接）、`许可：MIT`、页脚 caption。

- [ ] **Step 2: 重写 SettingsView 根视图与侧边栏**

按 spec §5.7“窗口与导航/视觉规范”：780×600 固定、196pt `.regularMaterial` 侧边栏（App 图标 36 + 名称 + 版本；三项导航带 24×24 圆角彩色图标块、选中高亮、有更新时“更新”项右侧圆点）、右侧内容切换；不再使用顶部分段 Picker。

- [ ] **Step 3: 更新 SettingsViewModel / SettingsWindowController / StatusItemController**

`SettingsViewModel` 增加 `signingKind`、`publicKeyConfigured`、`downloadAndInstall/cancelDownload/clearLastUpdatedBanner/revealInFinder` 及方法；`SettingsWindowController` 780×600、`show(tab: Tab?)`（nil 保留当前栏）、`windowDidMiniaturize` → `stopPolling()`、`windowDidDeminiaturize` → `startPolling()`、`windowDidBecomeKey` → `startPolling()`、`windowWillClose` → `stopPolling()`；`NSApp.activate()`（非弃用 API，若引导打开无法置前再 `orderFrontRegardless()`）。`StatusItemController` 拆分 `onOpenPermissions`（accessibilityItem）与 `onOpenSettings`（settingsItem）；`updateSelected` 仍走 `onCheckUpdates`。

- [ ] **Step 4: 更新 AppDelegate 启动策略与回调**

- 创建 `SettingsViewModel` 时传 `signingKindProvider: { AppSignature.current() }`、`publicKeyConfigured: (HopUpdatePublicKey 非空)`、`revealInFinder: { NSWorkspace.shared.activateFileViewerSelecting([$0]) }`、`openURL: { NSWorkspace.shared.open($0) }`，以及下载/取消/清横幅闭包。
- 替换 `scheduleLaunchGuideIfNeeded/launchGuideTimerFired` 为基于 `LaunchPresentationPolicy.decide` 的 0.35s 回调：读取当前版本；`firstRun = !settings.onboardingShown`；`versionChanged = settings.lastLaunchedVersion != current`；先持久化 `lastLaunchedVersion = current`；`persistedUpdated = settings.lastUpdatedToVersion`；`updatedMatches = persistedUpdated == current`；若 `persistedUpdated != nil` 则 `updateController.seedLastUpdatedVersion(updatedMatches ? current : nil)` 并持久化 `setLastUpdatedToVersion(nil)`；`authorized = currentAccessibilityStatus().isAuthorized`；按 `decide(...)`：`.permissionsGuide` → 持久化 `onboardingShown = true`、日志、`refreshUI()`、`openSettings(tab: .permissions)`；`.updateSuccess` → `openSettings(tab: .updates)`；`.none` → 无动作。
- `statusController.onOpenPermissions = { openSettings(tab: .permissions) }`；`onOpenSettings = { openSettings(tab: nil) }`；`openSettings(tab:)` 接收 `SettingsViewModel.Tab?`。
- `handleCheckUpdatesMenu()` 用新守卫（Task 9 已改）；`updateController.onStateChange` 同步 viewModel；`seedLastUpdatedVersion` 后刷新 viewModel 状态（可通过 `onStateChange` 或 `settingsViewModel.applyUpdateState(updateController.state)`）。

- [ ] **Step 5: 编译、UI 冒烟与截图检查**

Run: `swift build --package-path PanelHelper --product PanelHelper && ./PanelHelper/scripts/build.sh`
Expected: `Build complete!` + `Built .../轻跳.app`。

用临时设置目录（`launchctl setenv PANEL_HELPER_SETTINGS_DIR <tmp>` + `open -na`，结束后 `unsetenv`）验证：
1. 未授权首次启动 → 出现 780×600 设置窗口，侧边栏三项 + “权限与模式”Hero 卡“未授权”+ 4 个状态瓦片 + 两张模式卡 + 步骤条；浅色/深色（系统外观切换）截图检查无截断。
2. 点击侧边栏“更新 / 关于”切换；`设置…` 保持当前栏（在“关于”时从菜单点“设置…”仍停“关于”）；`辅助功能权限` 强制回“权限与模式”。
3. 更新栏显示 `v0.4.0`、`已是最新版本`（或在 v0.4.0 发布后为 upToDate）、自动检查开关、上次检查；`立即检查` 可用。
4. 用未提交的临时调试注入（临时修改 `UpdateController.state` 或 `SettingsViewModel` 初值，仅本地验证后还原）分别截图：`.available`、`.downloading(0.42)`（有进度条+取消）、`.verifying`、`.installing`、`.failed(release, …, downloadedFile: nil)`（无“在 Finder 中显示”）、`.failed(release, …, downloadedFile: url)`（有按钮）、`lastUpdatedToVersion == current`（成功横幅；模拟 `.selfSigned` 文案“授权已保留”）。
5. `lastUpdatedToVersion` 启动：写入 settings `lastUpdatedToVersion=0.4.0`、`onboardingShown=true`、`lastLaunchedVersion=0.4.0`、已授权模拟（或未授权但同版本）→ 自动打开“更新”栏显示成功横幅，磁盘 `lastUpdatedToVersion` 已清空；未授权 + 版本变化 + `lastUpdatedToVersion` 同时存在 → 打开“权限与模式”（引导优先）。
6. 无 Dock 图标；关闭后 `rm -rf` 临时目录；还原临时调试改动。

- [ ] **Step 6: 提交**

```bash
git add PanelHelper/Sources/PanelHelper/SettingsComponents.swift PanelHelper/Sources/PanelHelper/PermissionsSettingsView.swift PanelHelper/Sources/PanelHelper/UpdatesSettingsView.swift PanelHelper/Sources/PanelHelper/AboutSettingsView.swift PanelHelper/Sources/PanelHelper/SettingsView.swift PanelHelper/Sources/PanelHelper/SettingsViewModel.swift PanelHelper/Sources/PanelHelper/SettingsWindowController.swift PanelHelper/Sources/PanelHelper/StatusItemController.swift PanelHelper/Sources/PanelHelper/AppDelegate.swift
git commit -m "feat: redesign settings window and wire update install flow"
```

---

### Task 11: 发布签名与更新签名工具

**Files:**
- Modify: `PanelHelper/scripts/build.sh`、`PanelHelper/Sources/PanelHelper/Info.plist`
- Create: `PanelHelper/scripts/sign-update.sh`

**Interfaces:**
- Consumes: `Hop Release Signing` 自签名证书（本机登录 Keychain）、Ed25519 更新签名私钥（仓库外）
- Produces: `PANEL_HELPER_RELEASE_SIGN=1` 构建门禁、`sign-update.sh`、`Info.plist` 的 `HopUpdatePublicKey`

- [ ] **Step 1: 更新 build.sh**

在非 ad-hoc 分支前加入：`RELEASE_SIGN="${PANEL_HELPER_RELEASE_SIGN:-0}"`；当 `RELEASE_SIGN == 1` 时：
- 要求 `IDENTITY != "-"` 且非空，否则打印错误并 `exit 1`；
- 签名命令不带 `--options runtime`：`codesign --force --sign "$IDENTITY" "$APP_DIR"`，再 `codesign --verify --deep --strict --verbose=2 "$APP_DIR"`；
- `codesign -d -r- "$APP_DIR" 2>&1 | grep -q 'certificate leaf'`，否则 `exit 1`；
- `/usr/libexec/PlistBuddy -c 'Print :HopUpdatePublicKey' "$APP_DIR/Contents/Info.plist"` 非空，否则 `exit 1`。
ad-hoc 分支保留默认行为与提示。

- [ ] **Step 2: 生成并配置 Ed25519 更新签名密钥（安全敏感；私钥不进仓库、不打印）**

```bash
mkdir -p "$HOME/.config/hop" && chmod 700 "$HOME/.config/hop"
[ -f "$HOME/.config/hop/update-ed25519.pem" ] || openssl genpkey -algorithm ed25519 -out "$HOME/.config/hop/update-ed25519.pem"
chmod 600 "$HOME/.config/hop/update-ed25519.pem"
openssl pkey -in "$HOME/.config/hop/update-ed25519.pem" -pubout -outform DER | tail -c 32 | base64
```
把输出的 base64 公钥写入 `PanelHelper/Sources/PanelHelper/Info.plist`：
```xml
<key>HopUpdatePublicKey</key><string>«上一步输出的 base64»</string>
```
（提醒用户离线备份 `~/.config/hop/update-ed25519.pem`；丢失后旧客户端无法验证新更新。）

- [ ] **Step 3: 创建 sign-update.sh**

```zsh
#!/bin/zsh
set -euo pipefail
[[ $# -eq 2 ]] || { print -u2 "usage: sign-update.sh <zip> <ed25519-private-key.pem>"; exit 2; }
zip_path="$1"; key_path="$2"
openssl pkeyutl -sign -rawin -inkey "$key_path" -in "$zip_path" -out "${zip_path}.sig"
print "Wrote ${zip_path}.sig"
```
`chmod +x`。

- [ ] **Step 4: 创建/导入自签名发布证书 `Hop Release Signing`（若本机尚无）**

优先用 Keychain Access 图形界面（证书助理 → 创建证书：名称 `Hop Release Signing`、身份“自签名根证书”、证书类型“代码签名”）；或按 spike 验证过的 OpenSSL 4.1 流程（临时目录生成 cert/key → `openssl pkcs12 -export -macalg sha1 -certpbe PBE-SHA1-3DES -keypbe PBE-SHA1-3DES ...` → `security import ... -k ~/Library/Keychains/login.keychain-db -T /usr/bin/codesign -T /usr/bin/security` → `security set-key-partition-list`）。确认：

```bash
security find-identity -p codesigning | grep "Hop Release Signing"
```
（`CSSMERR_TP_NOT_TRUSTED` 属正常，自签名未被系统信任；把 `.p12` 离线备份，不进仓库。）

- [ ] **Step 5: 验证门禁与签名**

Run:
```bash
PANEL_HELPER_RELEASE_SIGN=1 PANEL_HELPER_SIGN_IDENTITY="-" ./PanelHelper/scripts/build.sh   # 预期失败（exit 非 0）
PANEL_HELPER_RELEASE_SIGN=1 PANEL_HELPER_SIGN_IDENTITY="Hop Release Signing" ./PanelHelper/scripts/build.sh
codesign -d -r- PanelHelper/build/轻跳.app 2>&1 | tail -1 | grep -q 'certificate leaf' && echo "DR ok"
codesign --verify --deep --strict --verbose=2 PanelHelper/build/轻跳.app
./PanelHelper/scripts/sign-update.sh dist/Hop-0.4.0.zip "$HOME/.config/hop/update-ed25519.pem"
openssl pkeyutl -verify -rawin -pubin -inkey <(openssl pkey -in "$HOME/.config/hop/update-ed25519.pem" -pubout) -in dist/Hop-0.4.0.zip -sigfile dist/Hop-0.4.0.zip.sig
rm -f dist/Hop-0.4.0.zip.sig
```
Expected: 第一条失败；第二条成功且 DR 含 `certificate leaf`、codesign valid；签名/验签输出 `Signature Verified Successfully`。

- [ ] **Step 6: 提交**

```bash
git add PanelHelper/scripts/build.sh PanelHelper/scripts/sign-update.sh PanelHelper/Sources/PanelHelper/Info.plist
git commit -m "build: add self-signed release gate and update signature tooling"
```

---

### Task 12: UpdateHarness 与安装 E2E 验证

**Files:**
- Modify: `PanelHelper/Package.swift`
- Create: `PanelHelper/Sources/UpdateHarness/main.swift`、`PanelHelper/scripts/run-update-e2e.sh`

**Interfaces:**
- Consumes: `PanelHelperCore` 的 `UpdateInstaller`、`UpdateVerification`、`InstallPlan`、`ReleaseAsset`/`ReleaseInfo`
- Produces: dev-only CLI `UpdateHarness`

- [ ] **Step 1: 增加 dev target**

`Package.swift` products 加 `.executable(name: "UpdateHarness", targets: ["UpdateHarness"])`；targets 加 `.executableTarget(name: "UpdateHarness", dependencies: ["PanelHelperCore"], path: "Sources/UpdateHarness")`。不修改 `build.sh`（不会拷进 `轻跳.app`）。

- [ ] **Step 2: 实现 UpdateHarness CLI**

参数：`UpdateHarness verify <zip> <sig-or--> <release-version> <public-key-base64> <expected-bundle-id> <expected-version> <expected-arch>` 与 `UpdateHarness install <same...> <installed-app-path>`（`install` 的期望版本通常为 `<release-version>`，期望架构取当前 `uname -m`）。实现：
- `verify`：构造 `ReleaseAsset`/`ReleaseInfo`/`DownloadedUpdate`，直接调用 `PayloadVerifier`（digest 从实际 zip 计算填入）、Ed25519、`ArchivePathValidator`（`unzip -Z1`）、`AppBundleValidator.locateApp/validate`（不替换）；成功打印 `VERIFY OK`、失败非零。
- `install`：构造 `InstallPlan.make(appURL: installedApp, parentPID: getpid())`，调用 `UpdateInstaller().install(...)`，打印 `HELPER LAUNCHED` 后退出；测试脚本通过 `HOP_OPEN_CMD=/usr/bin/true` 阻止真正打开 App。

- [ ] **Step 3: 编写 run-update-e2e.sh**

zsh 脚本（`set -euo pipefail`）：
1. `./PanelHelper/scripts/build.sh`（ad-hoc 即可，App 校验不要求 Team ID；`codesign --verify` 对 ad-hoc 有效）。
2. 临时根目录 `E2E=$(mktemp -d)`；复制 `PanelHelper/build/轻跳.app` 到 `$E2E/installed/轻跳.app` 作为旧版；另复制并修改副本 `Info.plist` 版本为 `0.4.1`、bundle 版本为 `41`，重签名 `codesign --force --deep --sign -`，`ditto -c -k --keepParent` 打包成 `update.zip`；生成临时 Ed25519 密钥并用 `sign-update.sh` 生成 `update.zip.sig`，导出 base64 公钥。
3. `swift run --package-path PanelHelper UpdateHarness verify ...` 成功；篡改 sig（或错公钥）后 verify 失败。
4. `HOP_OPEN_CMD=/usr/bin/true swift run --package-path PanelHelper UpdateHarness install ...`；等 1s；断言 `installed/轻跳.app/Contents/Info.plist` 版本为 `0.4.1`；断言无 `.hop-update-*` / `.hop-update-backup-*` 残留；旧内容不再存在。
5. 失败注入：重置 installed 副本为 `0.4.0`；用错公钥/缺 sig 再 install 期望失败且 installed 仍为 `0.4.0`。
6. 清理 `$E2E`；输出 `UPDATE E2E OK`。

- [ ] **Step 4: 运行 E2E 脚本**

Run: `chmod +x PanelHelper/scripts/run-update-e2e.sh && ./PanelHelper/scripts/run-update-e2e.sh`
Expected: `UPDATE E2E OK`。

- [ ] **Step 5: 手动 App Management spike（真机 27.3）**

用自签名证书签一个 bundle id 为 `com.liuzhon4.hop.updatetest` 的测试 App（复制 `轻跳.app` 改 Info.plist 并签名），放到 `/Applications/HopUpdateTest.app`，用 `UpdateHarness install` 安装一个版本号更高的同 id zip 副本；记录 macOS 是否弹出 App Management 授权/是否拒绝、以及 `HOP_OPEN_CMD` 是否被调用；完成后删除 `/Applications/HopUpdateTest.app` 与临时文件。若被阻断：在 `UpdateController` 对 `UpdateInstaller` 错误给出明确提示并回退“在 Finder 中显示 zip”，并把结果记录到设计文档/RELEASING。

- [ ] **Step 6: 提交**

```bash
git add PanelHelper/Package.swift PanelHelper/Sources/UpdateHarness/main.swift PanelHelper/scripts/run-update-e2e.sh
git commit -m "test: add update harness and end-to-end install script"
```

---

### Task 13: 文档更新（README / PRIVACY / ARCHITECTURE / RELEASING / CHANGELOG）

**Files:**
- Modify: `README.md`、`README.en.md`、`docs/PRIVACY.md`、`docs/ARCHITECTURE.md`、`docs/RELEASING.md`、`CHANGELOG.md`、`PanelHelper/README.md`

**Interfaces:**
- Consumes: Task 1–12 的最终行为与测试数量
- Produces: 与实现一致的文档

- [ ] **Step 1: 更新 README / README.en / PanelHelper README**

- 功能列表：加入“应用内下载并安装更新（校验 SHA-256 + Ed25519 + 代码签名，自动替换并重启）”“自签名发布证书（更新后保留辅助功能授权）”；更新“本地/无遥测”表述为“仅更新检查与更新下载访问 GitHub（github.com / *.githubusercontent.com），无遥测”。
- 安装段：v0.5.0 一次性过渡——从 v0.4.x 升级需手动安装 v0.5.0 并重新授权一次（ad-hoc → 自签名身份变化）；v0.5.0 起在 设置 → 更新 点“下载并安装更新”即可自动完成，无需浏览器/手动替换；自签名版本间更新保留授权。
- 首次使用段落：保留两种授权模式说明（设置窗口引导）；更新“更新”栏说明。
- 权限与隐私/已知限制：更新签名与授权保留说明、首次浏览器安装仍需右键打开、无 Developer ID/公证。
- 测试数量：把 34/35 等旧数字更新为实际 `swift run --package-path PanelHelper PanelHelperCoreTests` 输出数量（以运行结果为准，预计 44）。

- [ ] **Step 2: 更新 docs/PRIVACY.md**

- “Update checks and network” 扩展：自动检查仅 GET release 元数据；用户点击“下载并安装更新”时 GET 下载 `Hop-<version>.zip` 与 `.sig`（`github.com` 与 `*.githubusercontent.com` 重定向），校验后由本地 helper 替换并重启；无遥测/账号；自动检查关闭时无请求；不自动下载。
- `What is written` 的 settings.json 字段增加 `lastUpdatedToVersion`。
- 保持“无自动安装/无后台静默下载”与权限段落一致。

- [ ] **Step 3: 更新 docs/ARCHITECTURE.md**

- 组件表增加 `UpdateVerification`、`UpdateDownloading`、`UpdateInstaller`、`UpdateState`、`AppSignature`、`SettingsComponents`/分页面视图、`UpdateHarness`（dev-only）；更新 `AppDelegate`、`UpdateController`、`SettingsViewModel/WindowController`、`StatusItemController` 描述；测试数更新。
- Safety invariants 增加更新校验链与安装回滚说明。

- [ ] **Step 4: 更新 docs/RELEASING.md**

- 发布前本地验证：保留四条命令，加入 `./PanelHelper/scripts/run-update-e2e.sh` 与测试数。
- 自签名证书：`Hop Release Signing` 创建/备份（Keychain Access 或 OpenSSL + PKCS#12 兼容参数）、`PANEL_HELPER_RELEASE_SIGN=1` 发布构建、DR 必须含 `certificate leaf`。
- Ed25519 更新签名：生成/备份 `~/.config/hop/update-ed25519.pem`、公钥写入 `Info.plist`、`sign-update.sh` 生成 `.sig`、`gh release create` 同时上传 `Hop-<version>.zip` 与 `Hop-<version>.zip.sig`；Release 必须非 draft、非 prerelease、tag `v<version>`。
- 过渡说明：v0.5.0 为一次性手动安装 + 重新授权，之后应用内更新保留授权（真机验证项）；丢失证书/密钥的后果。

- [ ] **Step 5: 更新 CHANGELOG.md 与检查**

在 `[Unreleased]` 记录：应用内下载/校验/原子替换/重启安装；自签名证书与 Ed25519 更新签名；设置窗口 UI 重做；启动展示策略；文档更新。

Run:
```bash
rg -n "只提示|手动下载|no auto-install|no auto-update|无自动安装" README.md README.en.md docs/PRIVACY.md || true
rg -n "34 tests|34 项|35 tests|35 项" README.md README.en.md PanelHelper/README.md docs/ARCHITECTURE.md docs/RELEASING.md || true
```
Expected: 无与新行为矛盾的旧表述；测试数一致。

- [ ] **Step 6: 提交**

```bash
git add README.md README.en.md PanelHelper/README.md docs/PRIVACY.md docs/ARCHITECTURE.md docs/RELEASING.md CHANGELOG.md
git commit -m "docs: document in-app updates, self-signed releases and new settings UI"
```

---

### Task 14: 版本 0.5.0、发布说明、打包与最终验证

**Files:**
- Modify: `PanelHelper/Sources/PanelHelper/Info.plist`、`CHANGELOG.md`
- Create: `docs/releases/v0.5.0.md`、`dist/Hop-0.5.0.zip`（未跟踪）、`dist/Hop-0.5.0.zip.sig`（未跟踪）
- 不创建 tag、不推送、不创建 GitHub Release（发布另行确认）。

**Interfaces:**
- Consumes: Task 1–13 全部产出、`Hop Release Signing`、`~/.config/hop/update-ed25519.pem`
- Produces: 可发布的 v0.5.0 构建产物（zip + sig + SHA）

- [ ] **Step 1: 升版本**

`Info.plist`：`CFBundleShortVersionString` → `0.5.0`、`CFBundleVersion` → `5`；`CHANGELOG.md` 把 `## [Unreleased]` 改为 `## [0.5.0] - 2026-12-26`。

- [ ] **Step 2: 全量测试**

```bash
swift build --package-path PanelProbe --product axprobe
swift run --package-path PanelProbe PanelProbeCoreTests
swift run --package-path PanelHelper PanelHelperCoreTests
```
Expected: `159 tests passed`；`PanelHelperCoreTests` 为实际数量（预计 44，检查所有 `PASS` 无 `FAIL`）。

- [ ] **Step 3: 自签名发布构建与验证**

```bash
PANEL_HELPER_SIGN_IDENTITY="Hop Release Signing" PANEL_HELPER_RELEASE_SIGN=1 ./PanelHelper/scripts/build.sh
/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' -c 'Print :CFBundleVersion' -c 'Print :HopUpdatePublicKey' PanelHelper/build/轻跳.app/Contents/Info.plist
codesign -d -r- PanelHelper/build/轻跳.app 2>&1 | tail -1
codesign --verify --deep --strict --verbose=2 PanelHelper/build/轻跳.app
```
Expected: 版本 `0.5.0 / 5`，公钥非空；DR 含 `certificate leaf`；codesign valid。

- [ ] **Step 4: 打包、签名与写发布说明**

```bash
mkdir -p dist
rm -f dist/Hop-0.5.0.zip dist/Hop-0.5.0.zip.sig
ditto -c -k --keepParent "PanelHelper/build/轻跳.app" "dist/Hop-0.5.0.zip"
./PanelHelper/scripts/sign-update.sh dist/Hop-0.5.0.zip "$HOME/.config/hop/update-ed25519.pem"
shasum -a 256 dist/Hop-0.5.0.zip
ls -l dist/Hop-0.5.0.zip dist/Hop-0.5.0.zip.sig
```
用实际 SHA-256 写 `docs/releases/v0.5.0.md`（仿照 v0.4.0 格式）：下载（zip + `.sig` + SHA-256）、安装（v0.4.x 用户一次性手动装 v0.5.0 并重新授权一次；v0.5.0 起设置→更新点“下载并安装更新”自动替换重启且保留授权）、本版亮点（应用内更新、自签名、UI 重做）、已知限制（自签名首次仍需右键打开、按 App 授权限制、仅 27.3 实测等）、SHA-256 区块。

- [ ] **Step 5: 最终手动验收**

按 spec §5.10：
1. 运行 `./PanelHelper/scripts/run-update-e2e.sh` 通过。
2. 启动自签名构建版（临时设置目录）确认“关于/更新”显示 v0.5.0，签名提示为自签名文案（`AppSignature.current() == .selfSigned`）；可在本机完成一次自签名版本间真实更新（例如临时将版本号改小构建旧自签名版 + 用 `UpdateHarness` 安装 v0.5.0 zip）验证 DR 相同与授权保留路径（如实际授予辅助功能后更新仍可用）。
3. `git status --short` 仅预期改动（dist 被忽略）；提交发布版本。

- [ ] **Step 6: 提交**

```bash
git add PanelHelper/Sources/PanelHelper/Info.plist CHANGELOG.md docs/releases/v0.5.0.md
git commit -m "release: v0.5.0"
```
（不执行 `git tag` / `git push` / `gh release create`；发布由维护者另行确认。）

---

## Self-Review Notes

- **Spec 对齐**：§5.1 签名 → Task 11/14；§5.2 元数据 → Task 1；§5.3 校验链 + `AppSignature` → Task 2/7；§5.4 下载 → Task 5；§5.5 安装器 → Task 4/6/12；§5.6 状态机/启动策略 → Task 3/9/10；§5.7 UI → Task 10；§5.8 持久化 → Task 8；§5.9 发布/文档 → Task 11/13/14；§5.10 测试 → 各任务 + Task 12/14；§5.12 风险 → Task 11/12/14 手动验证项。
- **类型一致性**：`ReleaseAsset` 在 Task 1 定义并被 Task 3/4/6 使用；`UpdateState`/`LaunchPresentationPolicy` 在 Task 3 定义，Task 9/10 消费；`UpdateInstaller.install` 签名（含 `expectation`、`publicKeyBase64`）在 Task 6 定义、Task 9/12 使用；`SettingsViewModel.Tab` 在 Task 10 作为 `show(tab: Tab?)` 类型。
- **已知取舍**：`PanelHelperCoreTests` 为同步测试框架，Task 5 用信号量桥接 async 下载测试；`InstallPlan.script(for:)` 增加 `HOP_WAIT_TICKS` 环境变量仅用于让超时测试可在 0.3s 内完成（默认仍 300 = 30s）；`UpdateHarness` 是 dev-only target，不进入 App 包也不参与 `build.sh`。
