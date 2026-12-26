# 轻跳设置窗口与更新提示 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 给轻跳新增三栏设置窗口（权限与模式说明、首次配置引导、更新提示）与只提示、手动下载的 GitHub Releases 更新检查。

**Architecture:** 纯逻辑放 `PanelHelperCore`（授权状态判定、语义化版本、Release 解码与校验、更新调度/提醒策略）与 `PanelProbeCore`（`isTrustedForAllApplications()`）；App 层用 SwiftUI 设置窗口（`NSHostingController` 托管在 `NSWindow`）、`UpdateController` 与改造后的 `AppDelegate` 组装，保持 `LSUIElement`。移除 GitHub Actions CI，发布前本地验证。

**Tech Stack:** Swift 6 / SwiftPM / macOS 14+；AppKit、SwiftUI、Combine、Foundation `URLSession`、ApplicationServices / CoreGraphics。

**Spec:** `docs/superpowers/specs/2026-12-26-settings-and-update-check-design.md`

## Global Constraints

- 无第三方依赖；`platforms: [.macOS(.v14)]`；Swift 6 严格并发；本机 macOS 27.3（26C62）SDK 编译。
- macOS 27.3 常量直接引用（`kAXTrustedCheckOptionTargetBundleIdentifier`、`kAXTrustedCheckTargetAllApplications`），必须 `#available(macOS 27.3, *)` 门控；不做 `dlsym`；不保留 GitHub Actions CI。
- App 保持 `LSUIElement`（无 Dock 图标）；设置窗口由用户操作或启动引导打开时才激活。
- 更新只提示、手动下载：**没有**自动下载/安装/替换代码；只能把用户导向校验过的 `https://github.com/liuzhon4/hop/releases/...`（scheme `https`、host `github.com`、path 以 `/liuzhon4/hop/releases/` 开头）。
- 唯一网络请求：`GET https://api.github.com/repos/liuzhon4/hop/releases/latest`，请求头 `Accept: application/vnd.github+json`、`User-Agent: Hop/<version>`、`X-GitHub-Api-Version: 2022-11-28`；ephemeral session、无 Cookie、无遥测。`autoCheckUpdates == false` 时不得产生自动请求（手动检查除外）。
- 所有授权状态检测不带 prompt；唯一允许带 prompt 的调用是用户点击“打开系统设置”时。
- 轻跳自身 bundle 与 `com.apple.systempreferences` 必须被排除在“最近使用的 App”跟踪与 `accessibilityRequestTargets()` 之外。
- `HelperSettings` 新字段全部用 `decodeIfPresent` + 默认值，旧 `settings.json` 可无损读取。
- 设置窗口 UI 文案为中文，内容和事实以 spec §5.3 为准。
- 测试命令：`swift build --package-path PanelProbe --product axprobe`、`swift run --package-path PanelProbe PanelProbeCoreTests`、`swift run --package-path PanelHelper PanelHelperCoreTests`；打包：`./PanelHelper/scripts/build.sh`。
- 基线状态：工作区有未提交的“按 App 授权”改动与设计文档；Task 0 先锁定基线。

## Review Focus

- 旧系统（macOS 14–27.2）上 `anyAccess == true` 被误判为 `.globalOverride`：应显示 `.legacy` / `.notAuthorized`。由 Task 1 的 evaluator 测试覆盖。
- 首个带本功能的版本从 0.3.0 手动升级：旧 `settings.json` 有 `onboardingShown = true` 但没有 `lastLaunchedVersion`，ad-hoc 重签导致授权失效，应自动打开配置引导。由 Task 1 的 `LaunchGuidePolicy` 测试与 Task 2 的旧 JSON 测试覆盖。
- 引导流程让“系统设置”成为前台后，“最近使用的 App”被写成系统设置并混入授权请求目标。由 Task 1 的 `isTrackableExternalBundle` 测试与 Task 8 第 3 项手动验收覆盖。
- GitHub 返回非本仓库/非 https/非语义化 tag/草稿或预发布 release：不得显示为可用更新，也不得打开恶意链接。由 Task 3 的 decoder 测试覆盖。
- 设置窗口在前台（轻跳自身）或自动检查关闭时，状态误报 / 仍发网络请求。由 Task 1 evaluator 输入测试、Task 5 的 `autoCheckUpdates` 门控与 Task 8 第 5 项手动验收覆盖。

---

## File Structure

| 文件 | 操作 | 职责 |
|---|---|---|
| `PanelProbe/Sources/PanelProbeCore/AccessibilityPermission.swift` | 修改 | 新增 `isTrustedForAllApplications()` |
| `PanelHelper/Sources/PanelHelperCore/AccessibilityStatus.swift` | 新增 | `AuthorizationMode`、`AccessibilityStatus`、`AccessibilityStatusEvaluator`、`LaunchGuidePolicy` |
| `PanelHelper/Sources/PanelHelperCore/Settings.swift` | 修改 | 新增更新/启动版本字段与 setter |
| `PanelHelper/Sources/PanelHelperCore/UpdateChecking.swift` | 新增 | `SemanticVersion`、`ReleaseInfo`、`UpdateCheckError`、`GitHubReleaseDecoder`、`GitHubReleaseClient`、`UpdateEvaluator`、`UpdateSchedule`、`UpdateAlertPolicy` |
| `PanelHelper/Sources/PanelHelper/UpdateController.swift` | 新增 | 定时检查、设置读写、一次性提醒、菜单标题 |
| `PanelHelper/Sources/PanelHelper/SettingsWindowController.swift` | 新增 | `NSWindow` + `NSHostingController`，`show(tab:)` |
| `PanelHelper/Sources/PanelHelper/SettingsViewModel.swift` | 新增 | `@MainActor ObservableObject`，权限轮询与更新状态 |
| `PanelHelper/Sources/PanelHelper/SettingsView.swift` | 新增 | SwiftUI 三栏 UI |
| `PanelHelper/Sources/PanelHelper/StatusItemController.swift` | 修改 | 菜单项与回调、按 mode 显示的权限标题 |
| `PanelHelper/Sources/PanelHelper/AppDelegate.swift` | 修改 | 组装、授权状态采集、启动引导、菜单/窗口动作 |
| `PanelHelper/Tests/PanelHelperCoreTests/main.swift` | 修改 | 新增 5 个测试函数并注册 |
| `.github/workflows/ci.yml` | 删除 | 不再保留 CI |
| `README.md` / `README.en.md` / `PanelHelper/README.md` / `docs/PRIVACY.md` / `docs/ARCHITECTURE.md` / `docs/RELEASING.md` / `CHANGELOG.md` | 修改 | 文档与测试数（34）更新 |

---

### Task 0: 锁定基线

**Files:**
- 基线改动：`CHANGELOG.md`、`PanelHelper/README.md`、`PanelHelper/Sources/PanelHelper/AppDelegate.swift`、`PanelHelper/Sources/PanelHelperCore/NavigationCoordinator.swift`、`PanelHelper/Sources/PanelHelperCore/PanelDetector.swift`、`PanelHelper/Tests/PanelHelperCoreTests/main.swift`、`PanelProbe/Sources/PanelProbeCore/AccessibilityPermission.swift`（未跟踪）、`PanelProbe/Sources/PanelProbeCore/ExternalNavigation.swift`、`PanelProbe/Sources/PanelProbeCore/SystemNavigationDriver.swift`、`README.md`、`README.en.md`、`docs/ARCHITECTURE.md`、`docs/PRIVACY.md`
- 设计文档：`docs/superpowers/specs/2026-12-26-settings-and-update-check-design.md`

**Interfaces:**
- Consumes: 无
- Produces: 干净工作区；后续每个任务可独立提交

- [ ] **Step 1: 确认基线测试与构建通过**

Run:
```bash
swift build --package-path PanelProbe --product axprobe
swift run --package-path PanelProbe PanelProbeCoreTests
swift run --package-path PanelHelper PanelHelperCoreTests
./PanelHelper/scripts/build.sh
```
Expected: `159 tests passed`；`29 tests passed`；`Built .../轻跳.app (ad-hoc signed, development only)`。

- [ ] **Step 2: 提交基线代码与既有文档**

```bash
git add CHANGELOG.md PanelHelper/README.md PanelHelper/Sources/PanelHelper/AppDelegate.swift PanelHelper/Sources/PanelHelperCore/NavigationCoordinator.swift PanelHelper/Sources/PanelHelperCore/PanelDetector.swift PanelHelper/Tests/PanelHelperCoreTests/main.swift PanelProbe/Sources/PanelProbeCore/AccessibilityPermission.swift PanelProbe/Sources/PanelProbeCore/ExternalNavigation.swift PanelProbe/Sources/PanelProbeCore/SystemNavigationDriver.swift README.en.md README.md docs/ARCHITECTURE.md docs/PRIVACY.md
git commit -m "refactor: request accessibility per target app on macOS 27.3"
```

- [ ] **Step 3: 提交设计文档与实施计划**

```bash
git add docs/superpowers/specs/2026-12-26-settings-and-update-check-design.md docs/superpowers/plans/2026-12-26-settings-and-update-check.md
git commit -m "docs: add settings window and update check design and plan"
git status --short
```
Expected: `git status --short` 无输出。若执行时这些改动已提交，跳过 Step 2–3。

---

### Task 1: 授权状态模型与全局覆盖检测

**Files:**
- Modify: `PanelProbe/Sources/PanelProbeCore/AccessibilityPermission.swift`（在 `isTrusted(for:)` 之后新增方法）
- Create: `PanelHelper/Sources/PanelHelperCore/AccessibilityStatus.swift`
- Test: `PanelHelper/Tests/PanelHelperCoreTests/main.swift`（在 `tests` 数组 `"accessibility permission targets stay per app"` 之后加一行 `("accessibility status and launch guide policy", testAccessibilityStatusAndLaunchGuidePolicy),`）

**Interfaces:**
- Consumes: `AccessibilityPermission`（已有 `isTrusted(for:)`、`normalizedTargets`）
- Produces:
```swift
// AccessibilityPermission
public static func isTrustedForAllApplications() -> Bool
// 27.3+ 且 #available：AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionTargetBundleIdentifier as String:
//   kAXTrustedCheckTargetAllApplications as String])；否则返回 AXIsProcessTrusted()

// AccessibilityStatus.swift
public enum AuthorizationMode: Equatable, Sendable { case globalOverride, perApp, legacy, notAuthorized }

public struct AccessibilityStatusInputs: Equatable, Sendable {
    public let perTargetSupported: Bool
    public let globalOverride: Bool
    public let anyAccess: Bool
    public let finderTrusted: Bool
    public let lastExternalBundleIdentifier: String?
    public let lastExternalTrusted: Bool
    public let canPostEvents: Bool
    public init(perTargetSupported: Bool, globalOverride: Bool, anyAccess: Bool, finderTrusted: Bool,
                lastExternalBundleIdentifier: String?, lastExternalTrusted: Bool, canPostEvents: Bool)
}

public struct AccessibilityStatus: Equatable, Sendable {
    public let inputs: AccessibilityStatusInputs
    public init(inputs: AccessibilityStatusInputs)
    public var mode: AuthorizationMode { get }
    public var showsPostEventWarning: Bool { get }
    public var isAuthorized: Bool { get }
}

public enum AccessibilityStatusEvaluator {
    public static let systemSettingsBundleIdentifier = "com.apple.systempreferences"
    public static func mode(for inputs: AccessibilityStatusInputs) -> AuthorizationMode
    public static func isTrackableExternalBundle(_ bundleIdentifier: String?, selfBundleIdentifier: String?) -> Bool
}

public enum LaunchGuidePolicy {
    public static func shouldOpenSettings(firstRun: Bool, versionChanged: Bool, authorized: Bool) -> Bool
}
```

- [ ] **Step 1: 写失败测试**

在 `PanelHelper/Tests/PanelHelperCoreTests/main.swift` 末尾（`testStateSnapshot` 之前）添加：

```swift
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
```

- [ ] **Step 2: 运行测试确认失败**

Run: `swift run --package-path PanelHelper PanelHelperCoreTests`
Expected: 编译失败，提示 `cannot find 'AccessibilityStatusInputs' in scope`（或同类缺失符号错误）。

- [ ] **Step 3: 实现**

`AccessibilityPermission.isTrustedForAllApplications()` 按 Interfaces 中的逻辑实现。
`AccessibilityStatusEvaluator.mode(for:)` 判定顺序：`!perTargetSupported` → `anyAccess ? .legacy : .notAuthorized`；`globalOverride` → `.globalOverride`；`anyAccess` → `.perApp`；否则 `.notAuthorized`。
`showsPostEventWarning` = `perTargetSupported && mode == .perApp && !canPostEvents`；`isAuthorized` = `mode != .notAuthorized`。
`isTrackableExternalBundle`：对 bundle 与 self 去空白；bundle 为空/nil → false；等于 self → false；等于 `.systemSettingsBundleIdentifier` → false；其余 true。
`LaunchGuidePolicy.shouldOpenSettings` = `!authorized && (firstRun || versionChanged)`。

- [ ] **Step 4: 运行测试确认通过**

Run: `swift run --package-path PanelHelper PanelHelperCoreTests`
Expected: `30 tests passed`。再跑 `swift build --package-path PanelProbe --product axprobe` 确认 `PanelProbeCore` 编译通过。

- [ ] **Step 5: 提交**

```bash
git add PanelProbe/Sources/PanelProbeCore/AccessibilityPermission.swift PanelHelper/Sources/PanelHelperCore/AccessibilityStatus.swift PanelHelper/Tests/PanelHelperCoreTests/main.swift
git commit -m "feat: add per-target accessibility status model"
```

---

### Task 2: 设置持久化字段

**Files:**
- Modify: `PanelHelper/Sources/PanelHelperCore/Settings.swift`
- Test: `PanelHelper/Tests/PanelHelperCoreTests/main.swift`

**Interfaces:**
- Consumes: `HelperSettings`、`SettingsStore`
- Produces（追加到 `HelperSettings` 末尾，构造参数带默认值）:
```swift
public var autoCheckUpdates: Bool           // 默认 true
public var lastUpdateCheckAt: Double?       // 默认 nil
public var skippedUpdateVersion: String?    // 默认 nil
public var notifiedUpdateVersion: String?   // 默认 nil
public var lastLaunchedVersion: String?     // 默认 nil
// init(..., onboardingShown: Bool = false, autoCheckUpdates: Bool = true, lastUpdateCheckAt: Double? = nil,
//      skippedUpdateVersion: String? = nil, notifiedUpdateVersion: String? = nil, lastLaunchedVersion: String? = nil)
// SettingsStore:
@discardableResult public func setAutoCheckUpdates(_ enabled: Bool) throws -> HelperSettings
@discardableResult public func setLastUpdateCheckAt(_ timestamp: Double?) throws -> HelperSettings
@discardableResult public func setSkippedUpdateVersion(_ version: String?) throws -> HelperSettings
@discardableResult public func setNotifiedUpdateVersion(_ version: String?) throws -> HelperSettings
@discardableResult public func setLastLaunchedVersion(_ version: String?) throws -> HelperSettings
```

- [ ] **Step 1: 写失败测试**

注册 `("settings update fields default and migrate", testHelperSettingsUpdateFields),`，并添加：

```swift
static func testHelperSettingsUpdateFields() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("helper-settings-update-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = SettingsStore(directory: root)
    let defaults = store.load()
    try expect(defaults.autoCheckUpdates, "auto check defaults on")
    try expect(defaults.lastUpdateCheckAt == nil, "no last check by default")
    try expect(defaults.skippedUpdateVersion == nil && defaults.notifiedUpdateVersion == nil && defaults.lastLaunchedVersion == nil, "optional update fields default nil")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let legacy = "{\"onboardingShown\":true,\"logDetailedPaths\":false,\"autoLocateBundleIDs\":[],\"disabledBundleIDs\":[],\"folderSourceKind\":\"manual\"}"
    try Data(legacy.utf8).write(to: store.settingsURL)
    let decoded = store.load()
    try expect(decoded.onboardingShown, "legacy onboarding kept")
    try expect(decoded.autoCheckUpdates, "legacy JSON gets auto check default")
    try expect(decoded.lastLaunchedVersion == nil, "legacy JSON has no last version")
    try store.setAutoCheckUpdates(false)
    try store.setLastUpdateCheckAt(1_800_000_000)
    try store.setSkippedUpdateVersion("0.4.0")
    try store.setNotifiedUpdateVersion("0.4.0")
    try store.setLastLaunchedVersion("0.3.0")
    let reloaded = store.load()
    try expect(!reloaded.autoCheckUpdates, "auto check persisted")
    try expectEqual(reloaded.lastUpdateCheckAt, 1_800_000_000, "last check persisted")
    try expectEqual(reloaded.skippedUpdateVersion, "0.4.0", "skipped version persisted")
    try expectEqual(reloaded.notifiedUpdateVersion, "0.4.0", "notified version persisted")
    try expectEqual(reloaded.lastLaunchedVersion, "0.3.0", "last launched version persisted")
    try expectEqual(try JSONDecoder().decode(HelperSettings.self, from: JSONEncoder().encode(reloaded)), reloaded, "settings codable roundtrip")
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `swift run --package-path PanelHelper PanelHelperCoreTests`
Expected: 编译失败，`HelperSettings` 没有 `autoCheckUpdates` 等成员。

- [ ] **Step 3: 实现**

在 `HelperSettings` 增加字段、`CodingKeys` 与 `decodeIfPresent` 默认值；在 `SettingsStore` 增加 5 个 setter（每个都是 load → 修改 → save）。

- [ ] **Step 4: 运行测试确认通过**

Run: `swift run --package-path PanelHelper PanelHelperCoreTests`
Expected: `31 tests passed`。

- [ ] **Step 5: 提交**

```bash
git add PanelHelper/Sources/PanelHelperCore/Settings.swift PanelHelper/Tests/PanelHelperCoreTests/main.swift
git commit -m "feat: persist update check settings"
```

---

### Task 3: 语义化版本与 GitHub Release 解码/校验

**Files:**
- Create: `PanelHelper/Sources/PanelHelperCore/UpdateChecking.swift`
- Test: `PanelHelper/Tests/PanelHelperCoreTests/main.swift`

**Interfaces:**
- Consumes: 无
- Produces:
```swift
public struct SemanticVersion: Equatable, Comparable, Codable, CustomStringConvertible, Sendable {
    public let major: Int; public let minor: Int; public let patch: Int
    public init(major: Int, minor: Int = 0, patch: Int = 0)
    public init?(_ raw: String)
    public static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool
    public var description: String { "\(major).\(minor).\(patch)" }
}

public struct ReleaseInfo: Equatable, Codable, Sendable {
    public let version: SemanticVersion
    public let tagName: String
    public let title: String
    public let notes: String
    public let releasePageURL: URL
    public let publishedAt: Date?
    public init(version: SemanticVersion, tagName: String, title: String, notes: String, releasePageURL: URL, publishedAt: Date?)
}

public enum UpdateCheckError: Error, Equatable, Sendable {
    case invalidResponse, httpStatus(Int), invalidReleasePageURL, invalidVersion(String), decodingFailed
}

public enum GitHubReleaseDecoder {
    public static func decode(data: Data) throws -> ReleaseInfo
}
```

- [ ] **Step 1: 写失败测试**

注册 `("semantic version parses and compares", testSemanticVersion),` 与 `("github release decoder validates metadata", testGitHubReleaseDecoder),`，并添加：

```swift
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
        Data("""
        {"tag_name":"\(tag)","name":"轻跳 Hop v0.4.0","body":"- 更新说明","html_url":"\(url)","published_at":"2026-12-26T03:00:00Z","draft":\(draft),"prerelease":\(prerelease)}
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
```

- [ ] **Step 2: 运行测试确认失败**

Run: `swift run --package-path PanelHelper PanelHelperCoreTests`
Expected: 编译失败，`cannot find 'SemanticVersion' in scope`。

- [ ] **Step 3: 实现**

在 `UpdateChecking.swift` 实现 `SemanticVersion`：去首尾空白、去前导 `v`/`V`、拒绝空串、按 `.` 拆 1–3 段纯数字（拒绝 `-`/`+` 等后缀），缺省补 0，按 (major, minor, patch) 比较。
`GitHubReleaseDecoder.decode(data:)`：用私有 `Decodable` 结构承接 `tag_name`、`name`、`body`、`html_url`、`published_at`、`draft`、`prerelease`。JSON 解析失败或 `draft == true` 或 `prerelease == true` → `.decodingFailed`；tag 缺失/空/非法 → `.invalidVersion(tag ?? "")`；`html_url` 缺失或不是 `https` + host `github.com` + path 前缀 `/liuzhon4/hop/releases/` → `.invalidReleasePageURL`；`title = name` 非空否则 `"v\(version)"`；`notes = body ?? ""`；`published_at` 用 ISO8601 解析（失败则 `nil`，不报错）。

- [ ] **Step 4: 运行测试确认通过**

Run: `swift run --package-path PanelHelper PanelHelperCoreTests`
Expected: `33 tests passed`。

- [ ] **Step 5: 提交**

```bash
git add PanelHelper/Sources/PanelHelperCore/UpdateChecking.swift PanelHelper/Tests/PanelHelperCoreTests/main.swift
git commit -m "feat: add semantic version and GitHub release decoding"
```

---

### Task 4: 更新评估/调度/提醒策略与 GitHub 客户端

**Files:**
- Modify: `PanelHelper/Sources/PanelHelperCore/UpdateChecking.swift`
- Test: `PanelHelper/Tests/PanelHelperCoreTests/main.swift`

**Interfaces:**
- Consumes: Task 3 的 `SemanticVersion`、`ReleaseInfo`、`UpdateCheckError`、`GitHubReleaseDecoder`
- Produces:
```swift
public enum UpdateAvailability: Equatable, Sendable {
    case upToDate(current: SemanticVersion)
    case available(ReleaseInfo, skipped: Bool)
}
public enum UpdateEvaluator {
    public static func evaluate(current: SemanticVersion, release: ReleaseInfo, skippedVersion: String?) -> UpdateAvailability
}
public enum UpdateSchedule {
    public static let interval: TimeInterval = 86_400
    public static func isDue(lastCheck: Date?, now: Date) -> Bool
}
public enum UpdateAlertPolicy {
    public static func shouldAutoNotify(release: ReleaseInfo, skippedVersion: String?, notifiedVersion: String?) -> Bool
}
public protocol ReleaseFetching: Sendable {
    func fetchLatestRelease() async throws -> ReleaseInfo
}
public final class GitHubReleaseClient: ReleaseFetching, @unchecked Sendable {
    public init(userAgent: String, session: URLSession? = nil)
    public func fetchLatestRelease() async throws -> ReleaseInfo
}
```

- [ ] **Step 1: 写失败测试**

注册 `("update evaluator schedule and alert policy", testUpdateEvaluatorScheduleAndAlertPolicy),`，并添加：

```swift
static func testUpdateEvaluatorScheduleAndAlertPolicy() throws {
    let release = ReleaseInfo(
        version: SemanticVersion("0.4.0")!,
        tagName: "v0.4.0",
        title: "轻跳 Hop v0.4.0",
        notes: "notes",
        releasePageURL: URL(string: "https://github.com/liuzhon4/hop/releases/tag/v0.4.0")!,
        publishedAt: nil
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
```

- [ ] **Step 2: 运行测试确认失败**

Run: `swift run --package-path PanelHelper PanelHelperCoreTests`
Expected: 编译失败，`cannot find 'UpdateEvaluator' in scope`。

- [ ] **Step 3: 实现**

按 spec §5.5.1：`evaluate` 在新版本大于当前时返回 `.available(release, skipped: release.version.description == skippedVersion)`，否则 `.upToDate(current:)`；`isDue` = `lastCheck == nil || now.timeIntervalSince(lastCheck) >= interval`（负值也算 due）；`shouldAutoNotify` = 版本字符串既不等于 `skippedVersion` 也不等于 `notifiedVersion`。
`GitHubReleaseClient`：`session == nil` 时用 ephemeral 配置（请求超时 10s、资源超时 15s、`httpCookieStorage = nil`、`requestCachePolicy = .reloadIgnoringLocalCacheData`）；请求 `https://api.github.com/repos/liuzhon4/hop/releases/latest`，带 Global Constraints 中的三个请求头；`URLSession.data(for:)` 后校验 HTTP 响应与状态码（200 以外 `.httpStatus(code)`，非 HTTP 响应 `.invalidResponse`），再交给 `GitHubReleaseDecoder.decode(data:)`。

- [ ] **Step 4: 运行测试确认通过**

Run: `swift run --package-path PanelHelper PanelHelperCoreTests && swift build --package-path PanelHelper --product PanelHelper`
Expected: `34 tests passed`；`Build complete!`。

- [ ] **Step 5: 提交**

```bash
git add PanelHelper/Sources/PanelHelperCore/UpdateChecking.swift PanelHelper/Tests/PanelHelperCoreTests/main.swift
git commit -m "feat: add update evaluation, schedule policy and GitHub client"
```

---

### Task 5: UpdateController（定时检查、设置、提醒、菜单标题）

**Files:**
- Create: `PanelHelper/Sources/PanelHelper/UpdateController.swift`

**Interfaces:**
- Consumes: `SemanticVersion`、`ReleaseInfo`、`UpdateEvaluator`、`UpdateSchedule`、`UpdateAlertPolicy`、`ReleaseFetching`；`SettingsStore`
- Produces:
```swift
@MainActor
final class UpdateController: NSObject {
    enum Result: Equatable {
        case upToDate(version: String)
        case available(ReleaseInfo, skipped: Bool)
        case failed(message: String)
    }
    struct State: Equatable {
        var isChecking: Bool = false
        var lastCheckedAt: Date?
        var result: Result?
        var skippedVersion: String?
        var autoCheckEnabled: Bool = true
    }
    private(set) var state: State { get }
    var onStateChange: ((State) -> Void)?
    var onMenuTitleChange: ((String) -> Void)?
    init(fetch: @escaping @Sendable () async throws -> ReleaseInfo,
         settingsStore: SettingsStore,
         currentVersion: SemanticVersion,
         now: @escaping () -> Date = Date.init,
         openURL: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) })
    func start()
    func stop()
    func setAutoCheckEnabled(_ enabled: Bool)
    func checkNow(manual: Bool = true)
    func skip(_ release: ReleaseInfo)
    func unskip()
    func hasKnownAvailableUpdate() -> Bool
    func menuTitle() -> String
}
```

- [ ] **Step 1: 实现 UpdateController**

要点：
- 初始化时从 `settingsStore.load()` 读 `autoCheckUpdates`、`lastUpdateCheckAt`（转 `Date`）、`skippedUpdateVersion` 填入 `state`。
- `start()`：若 `state.autoCheckEnabled && UpdateSchedule.isDue(lastCheck: state.lastCheckedAt, now: now())`，用一次性 5s Timer（`target/selector`，加入 `RunLoop.main` 的 `.common` 模式）调用 `checkNow(manual: false)`；再启动 3600s 重复 Timer，每次触发时同样判断到期且非 `isChecking` 才检查。
- `stop()`：invalidate 两个 Timer。
- `checkNow(manual:)`：`guard !state.isChecking`；置 `isChecking = true` 并回调 `onStateChange`；用 `Task { @MainActor in ... }` 等待 `fetch()`；成功时写入 `settingsStore.setLastUpdateCheckAt(now().timeIntervalSince1970)`，用 `UpdateEvaluator.evaluate` 计算 `.upToDate` / `.available` 更新 `state.result`；若 `.available` 且 `!manual` 且 `UpdateAlertPolicy.shouldAutoNotify(...)`，先 `settingsStore.setNotifiedUpdateVersion(release.version.description)` 再 `presentUpdateAlert(release)`；失败时仅当 `manual` 把 `state.result` 设为 `.failed(message: describe(error))`（自动检查保留旧结果）；结束置 `isChecking = false`，回调 `onStateChange` 与 `onMenuTitleChange(menuTitle())`。
- `describe(error:)`：`UpdateCheckError.httpStatus(code)` → `"GitHub 返回 HTTP \(code)"`；其余 `UpdateCheckError` → `"GitHub 返回的发布信息异常"`；`URLError` → `"网络不可用或超时"`；其他 → `error.localizedDescription`。
- `skip(_:)` / `unskip()`：持久化 `skippedUpdateVersion`，更新 `state.skippedVersion` 与 `.available` 的 `skipped` 标记，回调两个通知。
- `hasKnownAvailableUpdate()`：`state.result` 为 `.available(_, skipped: false)` 时 true。
- `menuTitle()`：可用且未跳过 → `"有新版本 v\(release.version)…"`，否则 `"检查更新…"`。
- `presentUpdateAlert(_:)`：`NSApp.activate(ignoringOtherApps: true)`，`NSAlert` 标题 `"发现新版本 v\(release.version)"`，正文取 `release.notes` 去空白后前 300 字，空则 `"轻跳 Hop v\(release.version) 已发布。"`；按钮 `"前往下载"`（点击后 `openURL(release.releasePageURL)`）、`"稍后"`。
- `setAutoCheckEnabled(_:)`：写 `settingsStore.setAutoCheckUpdates`，更新 `state.autoCheckEnabled`，回调 `onStateChange`。

- [ ] **Step 2: 编译确认**

Run: `swift build --package-path PanelHelper --product PanelHelper`
Expected: `Build complete!`（允许既有无关 warning）。

- [ ] **Step 3: 提交**

```bash
git add PanelHelper/Sources/PanelHelper/UpdateController.swift
git commit -m "feat: add update controller with notification-only checks"
```

---

### Task 6: 设置窗口 UI、菜单栏与 AppDelegate 集成

**Files:**
- Create: `PanelHelper/Sources/PanelHelper/SettingsViewModel.swift`
- Create: `PanelHelper/Sources/PanelHelper/SettingsWindowController.swift`
- Create: `PanelHelper/Sources/PanelHelper/SettingsView.swift`
- Modify: `PanelHelper/Sources/PanelHelper/StatusItemController.swift`
- Modify: `PanelHelper/Sources/PanelHelper/AppDelegate.swift`

**Interfaces:**
- Consumes: Task 1/2/5 的类型与 `AccessibilityPermission`、`LaunchGuidePolicy`、`AccessibilityStatusEvaluator.isTrackableExternalBundle`、`AccessibilityStatusEvaluator.systemSettingsBundleIdentifier`、`CGPreflightPostEventAccess()`
- Produces:
```swift
// SettingsViewModel.swift
@MainActor
final class SettingsViewModel: ObservableObject {
    enum Tab { case permissions, updates, about }
    @Published var selectedTab: Tab = .permissions
    @Published private(set) var status: AccessibilityStatus
    @Published private(set) var updateState: UpdateController.State
    let currentVersion: String
    var openSystemSettings: () -> Void
    var checkUpdates: () -> Void
    var setAutoCheck: (Bool) -> Void
    var skipUpdate: (ReleaseInfo) -> Void
    var unskipUpdate: () -> Void
    var openURL: (URL) -> Void
    init(currentVersion: String,
         statusProvider: @escaping () -> AccessibilityStatus,
         updateStateProvider: @escaping () -> UpdateController.State,
         openSystemSettings: @escaping () -> Void,
         checkUpdates: @escaping () -> Void,
         setAutoCheck: @escaping (Bool) -> Void,
         skipUpdate: @escaping (ReleaseInfo) -> Void,
         unskipUpdate: @escaping () -> Void,
         openURL: @escaping (URL) -> Void)
    func refreshStatus()
    func applyUpdateState(_ state: UpdateController.State)
    func startPolling()
    func stopPolling()
    func setAutoCheckEnabled(_ enabled: Bool)
}

// SettingsWindowController.swift
@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    init(viewModel: SettingsViewModel)
    func show(tab: SettingsViewModel.Tab)
}

// StatusItemController.swift
@MainActor final class StatusItemController: NSObject {
    var onOpenSettings: (() -> Void)?
    var onCheckUpdates: (() -> Void)?
    var onQuit: (() -> Void)?
    func update(permissionMode: AuthorizationMode)
    func updateUpdateTitle(_ title: String)
}
```

- [ ] **Step 1: 创建 SettingsViewModel / SettingsWindowController / SettingsView**

- `SettingsViewModel`：`refreshStatus()` 调 `statusProvider()` 更新 `status`；`applyUpdateState` 更新 `updateState`；`startPolling()` 启动 1s Timer（`RunLoop.main` `.common`）并立即 `refreshStatus()`；`stopPolling()` invalidate；`setAutoCheckEnabled` 调 `setAutoCheck(enabled)`；窗口关闭时由 `SettingsWindowController.windowWillClose` 调 `stopPolling()`。
- `SettingsWindowController`：窗口 680×620（`styleMask: [.titled, .closable, .miniaturizable]`，不缩放），标题 `"轻跳设置"`，`isReleasedWhenClosed = false`，`contentViewController = NSHostingController(rootView: SettingsView(model: viewModel))`，`window.delegate = self`，`center()`；`show(tab:)` 设 `viewModel.selectedTab = tab`、`viewModel.refreshStatus()`、`showWindow(nil)`、`window?.makeKeyAndOrderFront(nil)`、`NSApp.activate(ignoringOtherApps: true)`；`windowDidBecomeKey` → `viewModel.startPolling()`；`windowWillClose` → `viewModel.stopPolling()`。
- `SettingsView`：顶部 `Picker` segmented 三项 `权限与模式 / 更新 / 关于` 绑定 `model.selectedTab`；其余按 spec §5.3 实现三栏：
  - 权限与模式：状态卡（按 `model.status.mode` 显示 `已授权 · 所有 App` / `已授权 · 仅所选 App` / `已授权`（legacy）/ `未授权`）、状态行（控制范围、Finder、最近使用的 App、按键发送（⌘⇧G / Return））、`showPostEventWarning` 时的提示文案、`重新检测` 按钮 → `model.refreshStatus()`；两张模式卡与旧系统单条说明；首次使用配置 5 步（旧系统简化 2 步）；`打开系统设置` 按钮 → `model.openSystemSettings()`。所有文案照 spec §5.3.1。
  - 更新：当前版本 `v\(model.currentVersion)`；`Toggle("启动时自动检查更新")` 绑定 `model.updateState.autoCheckEnabled` 调 `model.setAutoCheckEnabled`；`立即检查` → `model.checkUpdates()`；上次检查时间；结果区（`.upToDate` / `.available` 含 notes 滚动、`前往 GitHub 下载` → `model.openURL(release.releasePageURL)`、`跳过此版本`/`恢复此版本提醒` → `model.skipUpdate(release)`/`model.unskipUpdate()` / `.failed` 显示错误）；ad-hoc 重新授权提示与隐私小字；按钮在 `model.updateState.isChecking` 时禁用并显示 `正在检查…`。
  - 关于：`Image(nsImage: NSApp.applicationIconImage)`、`轻跳 Hop`、`版本 \(model.currentVersion)`、GitHub 仓库按钮 → `model.openURL(URL(string: "https://github.com/liuzhon4/hop")!)`、隐私摘要、`MIT`。
  - “最近使用的 App”显示：有 bundle 时用 `NSRunningApplication.runningApplications(withBundleIdentifier:).first?.localizedName ?? bundle`，后缀 `：已授权/未授权`；无记录显示 `—`。

- [ ] **Step 2: 改造 StatusItemController**

菜单项顺序：`accessibilityItem`、`settingsItem`（标题 `"设置…"`，`keyEquivalent: ","`）、`updateItem`（标题 `"检查更新…"`）、分隔符、`quitItem`。`accessibilitySelected` 与 `settingsSelected` 都调 `onOpenSettings`，`updateSelected` 调 `onCheckUpdates`。`update(permissionMode:)` 标题映射：`.globalOverride` → `"辅助功能权限：已授权（所有 App）"`；`.perApp` → `"辅助功能权限：已授权（仅所选 App）"`；`.legacy` → `"辅助功能权限：已授权"`；`.notAuthorized` → `"辅助功能权限：未授权（点击配置）"`。`updateUpdateTitle(_:)` 直接设置 `updateItem.title`。删除旧的 `onRequestAccessibility` 与 `update(axTrusted:)`。

- [ ] **Step 3: 改造 AppDelegate**

新增属性：`settingsWindowController`、`settingsViewModel`、`updateController`、`lastExternalFrontmostBundleIdentifier`、`launchGuideTimer`。在 `applicationDidFinishLaunching` 中：
1. 读取 `appVersionString = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"`，`SemanticVersion(appVersionString) ?? SemanticVersion(major: 0)`。
2. 创建 `updateController`（`fetch` 调 `GitHubReleaseClient(userAgent: "Hop/\(appVersionString)").fetchLatestRelease()`；`openURL: { NSWorkspace.shared.open($0) }`）。
3. 创建 `settingsViewModel`：`statusProvider` 用 `currentAccessibilityStatus()`（`[weak self]`，self 为空时用全未授权 `AccessibilityStatusInputs` 兜底）；`updateStateProvider` 返回 `updateController.state`（`[weak self]`，兜底 `UpdateController.State()`）；`openSystemSettings` → `requestAccessibility()`；`checkUpdates` → `updateController.checkNow(manual: true)`；`setAutoCheck` → `updateController.setAutoCheckEnabled(_:)`；`skipUpdate`/`unskipUpdate` → 对应 controller 方法；`openURL` → `NSWorkspace.shared.open`。
4. 创建 `settingsWindowController`。
5. 连接：`updateController.onStateChange = { [weak self] in self?.settingsViewModel.applyUpdateState($0) }`；`updateController.onMenuTitleChange = { [weak self] in self?.statusController.updateUpdateTitle($0) }`；`statusController.onOpenSettings = { [weak self] in self?.openSettings(tab: .permissions) }`；`statusController.onCheckUpdates = { [weak self] in self?.handleCheckUpdatesMenu() }`；`statusController.onQuit = { NSApp.terminate(nil) }`。
6. 初始 `detector.poll()` 之后：`recordExternalFrontmost(detector.lastFrontmost)`；`refreshUI()`；`updateController.start()`；`scheduleLaunchGuideIfNeeded()`（替换 `scheduleOnboardingIfNeeded()`）。
7. 实现 `currentAccessibilityStatus()`：`perTargetSupported = ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0))`；`anyAccess = AXIsProcessTrusted()`；27.3+ 时 `globalOverride = AccessibilityPermission.isTrustedForAllApplications()`、`finderTrusted = AccessibilityPermission.isTrusted(for: ["com.apple.finder"])`、`lastExternalTrusted = lastExternal.map { AccessibilityPermission.isTrusted(for: [$0]) } ?? true`；旧系统 `globalOverride = false`、`finderTrusted = anyAccess`、`lastExternalTrusted = anyAccess`；`canPostEvents = CGPreflightPostEventAccess()`；返回 `AccessibilityStatus(inputs:)`。
8. 实现 `recordExternalFrontmost(_:)`：`guard let bundle = front?.bundleIdentifier, AccessibilityStatusEvaluator.isTrackableExternalBundle(bundle, selfBundleIdentifier: Bundle.main.bundleIdentifier) else { return }`；记录到 `lastExternalFrontmostBundleIdentifier`。初始 poll 后与 `pollTimerFired` 的 `detector.poll()` 之后都调用。
9. `accessibilityRequestTargets()` 改用 `lastExternalFrontmostBundleIdentifier` 作为 frontmost，并把 running regular bundle 过滤掉轻跳自身与 `com.apple.systempreferences` 后再传给 `AccessibilityPermission.requestTargets`。
10. 实现 `openSettings(tab:)`（`settingsWindowController.show(tab:)`）、`handleCheckUpdatesMenu()`（`openSettings(tab: .updates)`，若 `!updateController.hasKnownAvailableUpdate()` 则 `updateController.checkNow(manual: true)`）。
11. 删除 `scheduleOnboardingIfNeeded`、`onboardingTimerFired`、`showOnboardingAlert`；新增 `scheduleLaunchGuideIfNeeded()`（0.35s 一次性 Timer，与旧实现同样的 `RunLoop.main` `.common`）与 `@objc launchGuideTimerFired()`：读取当前版本，`firstRun = !settings.onboardingShown`、`versionChanged = settings.lastLaunchedVersion != current`，持久化 `lastLaunchedVersion = current`，再按 `LaunchGuidePolicy.shouldOpenSettings(firstRun:versionChanged:authorized: currentAccessibilityStatus().isAuthorized)` 判定；为真时持久化 `onboardingShown = true`、记录日志、`refreshUI()`、`openSettings(tab: .permissions)`。
12. `refreshUI()`：`trusted = isAccessibilityTrusted()`（保持原 prompt 判定）；`statusController.update(permissionMode: currentAccessibilityStatus().mode)`。
13. `applicationWillTerminate` 调 `updateController?.stop()`。

- [ ] **Step 4: 编译并做 UI 冒烟**

Run: `swift build --package-path PanelHelper --product PanelHelper && ./PanelHelper/scripts/build.sh`
Expected: `Build complete!`；`Built .../轻跳.app (ad-hoc signed, development only)`。

Run（临时设置目录，模拟首次启动）:
```bash
D="$(mktemp -d)"
PANEL_HELPER_SETTINGS_DIR="$D" "PanelHelper/build/轻跳.app/Contents/MacOS/PanelHelper" &
sleep 2
cat "$D/settings.json"
```
Expected：屏幕出现“轻跳设置”窗口且停在“权限与模式”；顶部显示 `未授权`；三栏可切换；无 Dock 图标。`settings.json` 含 `"onboardingShown" : true` 与当前版本号的 `"lastLaunchedVersion"`。从状态栏退出轻跳。

再验证：把该 `settings.json` 的 `lastLaunchedVersion` 改为 `"0.2.0"` 后同样方式启动 → 仍自动打开设置窗口；不改版本再次启动 → 不自动打开，只在状态栏出现。状态栏菜单包含 `辅助功能权限：…`、`设置…`、`检查更新…`、`退出 轻跳`；点 `设置…` 打开窗口；点 `辅助功能权限：未授权（点击配置）` 打开权限栏；点“打开系统设置”打开系统设置。若条件允许完成系统设置授权，返回后确认状态卡自动刷新、且“最近使用的 App”不是“系统设置”。关闭后 `rm -rf "$D"`。

- [ ] **Step 5: 提交**

```bash
git add PanelHelper/Sources/PanelHelper/SettingsViewModel.swift PanelHelper/Sources/PanelHelper/SettingsWindowController.swift PanelHelper/Sources/PanelHelper/SettingsView.swift PanelHelper/Sources/PanelHelper/StatusItemController.swift PanelHelper/Sources/PanelHelper/AppDelegate.swift
git commit -m "feat: add settings window with permission guide and update UI"
```

---

### Task 7: 移除 CI、更新文档

**Files:**
- Delete: `.github/workflows/ci.yml`
- Modify: `README.md`、`README.en.md`、`PanelHelper/README.md`、`docs/PRIVACY.md`、`docs/ARCHITECTURE.md`、`docs/RELEASING.md`、`CHANGELOG.md`

**Interfaces:**
- Consumes: 无
- Produces: 与实现一致的文档；仓库无 CI 配置

- [ ] **Step 1: 删除 CI 与 README 徽章**

```bash
git rm .github/workflows/ci.yml
```
删除 `README.md` 与 `README.en.md` 第 11 行附近的 CI 徽章 `<a href="https://github.com/liuzhon4/hop/actions/workflows/ci.yml">…</a>`。

- [ ] **Step 2: 更新 README 与测试数**

按 spec §5.8 更新 `README.md` / `README.en.md`：
- 功能列表加入设置窗口（模式说明、首次配置引导、更新提示）；“纯本地……不联网、无遥测”改为“本地运行、无遥测；仅在你开启更新检查时访问 GitHub Releases API（只提示、手动下载安装），不访问其他网络”；
- 首次启动/权限段落改为“首次启动自动打开设置窗口的首次配置引导”，按 spec §5.3.1 简述两种模式（全 App → 覆盖系统保护并确认 5 项；部分 App → 选取 App）；
- 菜单栏入口改为 `辅助功能权限 / 设置… / 检查更新… / 退出 轻跳`；
- 权限与隐私段落：说明设置窗口只读取授权状态不触发弹窗；ad-hoc 更新后需重新授权；
- 测试数量 `29` → `34`（`README.md`、`README.en.md`、`PanelHelper/README.md`、`docs/ARCHITECTURE.md`）。

- [ ] **Step 3: 更新 PRIVACY / ARCHITECTURE / RELEASING / CHANGELOG**

- `docs/PRIVACY.md`：更新 27.3 授权说明（两种模式如实描述；选“覆盖系统保护”会出现 5 项系统统一风险说明；轻跳不读照片/浏览记录等）；Permissions 补充设置窗口只读状态；把 `## Network` 改写为更新检查说明（endpoint、触发时机、请求头/UA、ephemeral session 无 Cookie、无遥测、可关闭、下载在浏览器手动完成、无自动安装）。
- `docs/ARCHITECTURE.md`：PanelHelper 表加入 `SettingsWindowController`、`SettingsView` / `SettingsViewModel`、`UpdateController`，更新 `StatusItemController` 与 `AppDelegate` 描述；PanelProbeCore 权限项补充 `isTrustedForAllApplications()`；PanelHelperCore 补充 `AccessibilityStatus`、`UpdateChecking`。
- `docs/RELEASING.md`：在“1. Bump the version”前加“0. 发布前本地验证”，命令为 Task 0 Step 1 的四条命令；在 GitHub Release 注意事项里说明 `/releases/latest` 只取非 draft、非 prerelease、tag 为 `v<version>` 的 release；提示 ad-hoc 更新会重置授权、release notes 应提醒用户重新走首次配置。
- `CHANGELOG.md`：Unreleased 增加：新增设置窗口（模式说明/首次配置/授权状态检测）、更新提示（GitHub Releases，只提示手动下载、可关闭）、`- ` 移除 GitHub Actions CI；变更首次引导与隐私说明。

- [ ] **Step 4: 校验文档引用**

Run:
```bash
test ! -e .github/workflows/ci.yml
! rg -q "actions/workflows/ci.yml" README.md README.en.md
! rg -q "无网络代码|no networking code|无自动更新|no auto-update" README.md README.en.md docs/PRIVACY.md
rg -n "29 tests|29 项|34 tests|34 项" README.md README.en.md PanelHelper/README.md docs/ARCHITECTURE.md
```
Expected: 前三条无输出且退出码 0；最后一条全部为 34。

- [ ] **Step 5: 提交**

```bash
git add .github/workflows/ci.yml README.md README.en.md PanelHelper/README.md docs/PRIVACY.md docs/ARCHITECTURE.md docs/RELEASING.md CHANGELOG.md
git commit -m "docs: document settings window and update checks; drop CI"
```

---

### Task 8: 最终验证

**Files:** 无改动

**Interfaces:**
- Consumes: Task 1–7 全部产出
- Produces: 验证结论

- [ ] **Step 1: 全量测试与构建**

```bash
swift build --package-path PanelProbe --product axprobe
swift run --package-path PanelProbe PanelProbeCoreTests
swift run --package-path PanelHelper PanelHelperCoreTests
./PanelHelper/scripts/build.sh
codesign --verify --deep --strict --verbose=2 PanelHelper/build/轻跳.app
```
Expected: `159 tests passed`；`34 tests passed`；`Built ... (ad-hoc signed, development only)`；codesign `valid on disk` / `satisfies its Designated Requirement`。

- [ ] **Step 2: 弱链接与 CI 清理检查**

```bash
nm -m PanelHelper/build/轻跳.app/Contents/MacOS/PanelHelper | rg "AXTrustedCheckOptionTargetBundleIdentifier|AXTrustedCheckTargetAllApplications"
test ! -e .github/workflows/ci.yml && echo "ci removed"
! rg -q "actions/workflows/ci.yml" README.md README.en.md && echo "badges removed"
git status --short
```
Expected: 两个常量均为 `(undefined) weak external`；输出 `ci removed`、`badges removed`；`git status --short` 无输出。

- [ ] **Step 3: 手动验收（按 spec §5.7）**

逐项确认并记录结果：
1. 临时设置目录启动 → 自动打开设置窗口“权限与模式”，状态“未授权”，文案完整；`onboardingShown` 置真后同版本再次启动不再自动打开。
2. 旧 `settings.json`（`onboardingShown = true`、无 `lastLaunchedVersion`）→ 未授权启动自动打开设置窗口。
3. 点“打开系统设置” → 打开系统设置对应面板，状态检测不弹窗；返回后“最近使用的 App”仍是之前的 App，不是“系统设置”。
4. 已授权机器（全局覆盖 / 仅选取 App 两种状态）：状态卡分别显示 `已授权 · 所有 App` / `已授权 · 仅所选 App`；仅按 App 时显示按键发送警告；菜单标题对应变化。
5. 更新栏：点“立即检查”显示 最新 / 可用 / 失败 三态之一；`前往 GitHub 下载` 只打开 `github.com/liuzhon4/hop/releases/...`；关闭自动检查后重启无自动请求（可断网后观察无错误、或检查 `lastUpdateCheckAt` 不变）。
6. 回归：面板检测、浮窗、点“是”跳转行为不变；应用无 Dock 图标。

---

## Self-Review Notes

- **Spec coverage**：§5.1 文件表 ↔ 各任务 Files；§5.2 状态模型 ↔ Task 1 + Task 6；§5.3 UI ↔ Task 6；§5.4 引导 ↔ Task 1/2/6；§5.5 更新 ↔ Task 3/4/5/6；§5.6 持久化 ↔ Task 2；§5.7 测试 ↔ Task 1–4、6、8；§5.8 文档 ↔ Task 7。
- **类型一致性**：`AccessibilityStatusInputs` 的成员/参数名在 Task 1 定义，Task 6 采集处同名；`UpdateController.State.Result` 与 spec 枚举一致；`SettingsViewModel.Tab` 同时供 `SettingsWindowController.show(tab:)` 使用。
- **明确留给实现者的细节**：SwiftUI 布局/间距/颜色、SF Symbols 选择、release notes 的滚动实现、窗口是否记忆最后栏（默认每次打开按调用方指定 tab）。
