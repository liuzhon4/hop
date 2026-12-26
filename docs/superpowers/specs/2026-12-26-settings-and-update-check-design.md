# 轻跳设置窗口与更新提示（方案 A）设计文档

- 日期：2026-12-26
- 状态：待确认（Proposed）
- 仓库：`hop`（轻跳 Hop，macOS 菜单栏工具）
- 相关基线：macOS 27.3 按 App 辅助功能授权改造（当前工作区未提交的改动）

## 1. 意图与原因

轻跳目前只有状态栏两个菜单项和一个 `NSAlert` 首次引导；macOS 27.3 把辅助功能改成了
"System & App Protection Override"，旧引导指向的"辅助功能"面板和文案已经对不上，用户
在系统设置里看到 5 项"覆盖系统保护"确认页时不知道该怎么选。

本次要解决的问题：

1. 给轻跳一个真正的**设置窗口**，用白话讲清两种授权模式（"覆盖系统保护"与"选取 App"）
   各自的作用范围、限制和代价，显示当前真实授权状态，并把首次配置步骤做成可照着点的引导。
2. 给轻跳加**更新提示**：自动检查 GitHub Releases，发现新版本时提示并打开 release 页面，
   由用户手动下载、手动替换安装。不自动下载、不自动替换 App。

用户已确认的取舍：没有 Apple Developer ID；只提示更新、手动下载安装；更新后需要重新授权
（ad-hoc 签名每次构建指纹变化，macOS 27.3 会把新版当作新 App，辅助功能授权不会继承）。

## 2. 目标 / 非目标 / 反目标

### 目标

- 状态栏菜单新增"设置…"入口，打开独立的"轻跳设置"窗口，包含"权限与模式 / 更新 / 关于"三栏。
- "权限与模式"栏包含：
  - 当前授权状态摘要（模式、Finder、最近使用的 App、按键发送能力）；
  - 两张模式说明卡：覆盖系统保护（全局）与选取 App（按 App），如实说明限制；
  - "首次使用配置"分步清单 + "打开系统设置" + "重新检测"按钮。
- 首次使用（未授权且未看过引导）以及更新后首次启动（版本号变化且未授权）时，自动打开设置窗口的
  "权限与模式"栏，替代原来的 `NSAlert` 引导。
- "更新"栏包含：当前版本、自动检查开关（默认开）、"立即检查"、上次检查时间、检查结果与错误提示；
  有新版本时展示版本号、release notes、"前往 GitHub 下载"（浏览器打开 release 页面）、"跳过此版本"。
- 更新检查：启动后 5 秒若距上次检查 ≥ 24 小时则检查一次；之后每小时判断是否到期；
  只访问 GitHub Releases API；关闭自动检查后不发起任何自动网络请求（手动检查仍可用）。
- 发现新版本且未被跳过时，自动检查弹一次 `NSAlert`（"前往下载" / "稍后"），状态栏更新项改为
  "有新版本 vX.Y.Z…"；同一版本只自动提醒一次。
- 所有新逻辑（版本比较、API 解析、URL 校验、授权状态判定、设置读写、到期判断/提醒判定）可在
  `PanelHelperCore` / `PanelProbeCore` 中单测，不依赖真实网络与 UI。
- 更新 README（中英）、PRIVACY、ARCHITECTURE、RELEASING、CHANGELOG。

### 非目标

- 不做自动下载、自动安装、静默替换、Sparkle/appcast、自更新 helper。
- 不引入 Developer ID 签名或公证；不修改发布产物格式（仍是 `Hop-<version>.zip`）。
- 不加遥测、统计、崩溃上报、账号、设备 ID。
- 不改面板检测、导航、浮窗、fail-closed 逻辑。
- 不提供应用内切换授权模式的开关（模式只能在系统设置里改；轻跳只解释、检测、跳转）。
- 不做多语言框架（设置窗口 UI 文案为中文，与现有 UI 一致）。

### 反目标（即使编译通过也算失败）

- 自动检查开关关闭时仍发起自动网络请求（手动"立即检查/检查更新…"除外）。
- 下载或执行任何更新包；或打开不在 `https://github.com/liuzhon4/hop/releases/` 下的 URL。
- 状态检测调用带 prompt 的 API 触发系统弹窗（只有用户点"打开系统设置"时才允许调用带 prompt 的
  `AXIsProcessTrustedWithOptions`）。
- 打开设置窗口后出现 Dock 图标（必须保持 `LSUIElement`）；网络请求阻塞主线程或面板 0.25s 轮询。
- macOS 14–27.2 上崩溃、误报授权状态，或旧版 `settings.json` 升级后丢失设置。
- 页面把"选取 App"描述成支持所有 App / 支持跳转（与 27.3 实际行为不符）。

## 3. 约束与现状

- SwiftPM 工程，无第三方依赖；`platforms: [.macOS(.v14)]`；Swift 6 严格并发；本机 macOS 27.3（26C62）。
- App 为 `LSUIElement`（`NSApplication.setActivationPolicy(.accessory)`），现有代码只用了 AppKit。
- 构建：`PanelHelper/scripts/build.sh` 把 `PanelHelper` 可执行文件、`Info.plist`、`AppIcon.icns`
  拷入 `轻跳.app` 并 ad-hoc 签名；无 Xcode 工程。
- 发布：手动按 `docs/RELEASING.md` 打包、`git tag -a v<version>`、`gh release create v<version> ...`，
  资产名 `Hop-<version>.zip`。仓库 `liuzhon4/hop`。
- 27.3 SDK 新增 `kAXTrustedCheckOptionTargetBundleIdentifier` 与
  `kAXTrustedCheckTargetAllApplications`（弱链接，需 `#available(macOS 27.3, *)`）。
  本项目不再保留 GitHub Actions CI（见 §6）：单人维护，且 `macos-15-intel` runner 的 SDK 早于
  27.3，保留 CI 会迫使代码为旧 SDK 做 `dlsym` 兼容。因此直接引用两个常量（本机 27.3 SDK 编译、
  `#available(macOS 27.3, *)` 门控、旧系统上弱链接符号不存在时不会进入该分支）；发布前在本地跑
  两套测试，写入 `docs/RELEASING.md`。
  现有 `AccessibilityPermission` 已封装按目标检查/申请；`AppDelegate` 现有的引导是 `NSAlert`，
  用户点"打开系统设置"调用 `requestAccessibility()` 并打开
  `x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility`。
- 27.3 观察结论（已在本机日志/UI 中确认）：
  - 系统设置面板为 System & App Protection Override；入口是左下角"＋ → Recently Requested → 轻跳.app"
    （URL 打开时若面板未自动弹 sheet，需要用户手动走这一步）。
  - 弹窗选"覆盖系统保护"会进入 5 项确认页（每项点 OK 后底部 Allow 才可用）；
    选"选取 App"会进入"轻跳.app"目标列表（No Items → ＋ → Open 面板搜索 Finder/TextEdit → Add → Done）。
  - `kAXTrustedCheckTargetAllApplications` 是"全局覆盖"语义，不能绕开 5 项确认。
  - 按 App 授权不含全局 `CGEventPost`（开发者论坛 27.3 实测）；轻跳跳转需要的 `⌘⇧G` / `Return`
    在"选取 App"模式下可能被系统拦截。状态栏用 `CGPreflightPostEventAccess()` 检测并如实提示。
- 用户环境里 `/Applications/轻跳.app` 是旧构建；新构建在 `PanelHelper/build/轻跳.app`。
  本设计不处理安装位置，只保证设置窗口对两条路径都能工作。

## 4. 备选方案与选择

- **方案 A（已选）**：SwiftUI 设置窗口（`NSHostingController` 托管在 `NSWindow`）+ 自研轻量更新检查
  （`URLSession` GET GitHub Releases latest API，只提示、手动下载）。
  - 优点：不加第三方框架；SwiftUI 适合"卡片 + 步骤 + 动态状态"；更新逻辑小且可单测；
    不引入自动安装/签名校验复杂度，符合用户取舍。
  - 代价：首次在 AppKit 工程中引入 SwiftUI 视图代码；首次引入网络代码（仅一个 GET），需更新隐私说明。
- **方案 B**：同功能纯 AppKit 实现设置窗口。
  - 与现有代码风格一致、无 SwiftUI；但模式卡、分步引导、状态行等 UI 需手写大量
    `NSStackView`/约束代码，迭代更慢。放弃。
- **方案 C**：状态栏 `NSPopover` 面板 + 发版时静态 `latest.json` 清单。
  - 最轻量、无需改发布流程以外的网络请求；但首次配置说明长，popover 点外部即关闭，体验差；
    静态清单还要手工维护/上传或改 CI。放弃。
- **Sparkle 2**：面向自动安装更新，需嵌入 framework、配置 appcast、维护 EdDSA 签名；
  ad-hoc 下更新后授权仍会重置，收益低。放弃。
- **Ed25519 更新包签名**：只在自动下载安装时需要；这里是浏览器手动下载 + 用户手动替换，
  应用只负责把用户导向**校验过的 GitHub release 页面**，不下载、不执行，因此不引入签名体系。

## 5. 详细设计

### 5.1 组件与文件

新增/修改清单：

| 位置 | 类型 | 职责 |
|---|---|---|
| `PanelHelper/Sources/PanelHelperCore/UpdateChecking.swift` | 新增 | `SemanticVersion`、`ReleaseInfo`、`UpdateAvailability`、`GitHubReleaseClient`、`UpdateSchedule`、`UpdateAlertPolicy`（纯逻辑 + URLSession 客户端） |
| `PanelHelper/Sources/PanelHelperCore/AccessibilityStatus.swift` | 新增 | `AuthorizationMode`、`AccessibilityStatus`、`AccessibilityStatusEvaluator`、`LaunchGuidePolicy`、外部 App 过滤（纯函数，可注入探测结果） |
| `PanelHelper/Sources/PanelHelperCore/Settings.swift` | 修改 | `HelperSettings` 新增字段 + `SettingsStore` setter |
| `PanelProbe/Sources/PanelProbeCore/AccessibilityPermission.swift` | 修改 | 新增 `isTrustedForAllApplications()`（直接引用 27.3 常量，弱链接 + `#available` 门控） |
| `PanelHelper/Sources/PanelHelper/SettingsWindowController.swift` | 新增 | 持有 `NSWindow` + `NSHostingController`；`show(tab:)`；窗口标题"轻跳设置" |
| `PanelHelper/Sources/PanelHelper/SettingsView.swift` | 新增 | SwiftUI 三栏 UI（权限与模式 / 更新 / 关于）及小组件 |
| `PanelHelper/Sources/PanelHelper/SettingsViewModel.swift` | 新增 | `@MainActor ObservableObject`：权限轮询、更新状态、按钮动作回调 |
| `PanelHelper/Sources/PanelHelper/UpdateController.swift` | 新增 | 自动检查调度、设置读写、一次性提醒、菜单状态回调 |
| `PanelHelper/Sources/PanelHelper/StatusItemController.swift` | 修改 | 新菜单项与按模式显示的权限标题 |
| `PanelHelper/Sources/PanelHelper/AppDelegate.swift` | 修改 | 组装上述对象；用设置窗口取代 `NSAlert` 首次引导；跟踪最近非轻跳、非系统设置的前台 App；`requestTargets` 排除系统设置；暴露权限状态/打开系统设置/重新检测 |
| `.github/workflows/ci.yml` | 删除 | 单人维护，不保留 GitHub Actions；改为发布前本地测试（见 §5.8） |
| `PanelHelper/Tests/PanelHelperCoreTests/main.swift` | 修改 | 新增单测 |
| `docs/superpowers/specs/2026-12-26-settings-and-update-check-design.md` | 新增 | 本文档 |

`Package.swift` 不需要改动（SwiftUI/Combine 为系统框架；`PanelHelper` 可执行 target 直接 `import SwiftUI`）。
`Info.plist` 不新增必需键；版本号由发布流程维护。

### 5.2 授权状态模型

`PanelProbeCore`：

```swift
extension AccessibilityPermission {
    /// 27.3+：用 kAXTrustedCheckTargetAllApplications 检测全局覆盖；旧系统退回 AXIsProcessTrusted()
    public static func isTrustedForAllApplications() -> Bool
}
```

`PanelHelperCore/AccessibilityStatus.swift`：

```swift
public enum AuthorizationMode: Equatable {
    case globalOverride   // 27.3+: 覆盖系统保护（所有 App）
    case perApp           // 27.3+: 仅所选 App（anyAccess 为真但非全局）
    case legacy           // < 27.3: 旧式全局授权已开启
    case notAuthorized
}

public struct AccessibilityStatusInputs: Equatable {
    public let perTargetSupported: Bool        // OS >= 27.3
    public let globalOverride: Bool            // 仅 27.3+ 使用：isTrustedForAllApplications()；旧系统固定 false
    public let anyAccess: Bool                 // AXIsProcessTrusted()
    public let finderTrusted: Bool             // 27.3+: isTrusted(for: [finder]); 旧系统: anyAccess
    public let lastExternalBundleIdentifier: String?
    public let lastExternalTrusted: Bool       // bundle 为 nil 时 true（不显示未授权）
    public let canPostEvents: Bool             // CGPreflightPostEventAccess()
}

public struct AccessibilityStatus: Equatable {
    public let inputs: AccessibilityStatusInputs
    public var mode: AuthorizationMode { /* 纯逻辑，见下 */ }
    public var showsPostEventWarning: Bool { /* perTargetSupported && mode == .perApp && !canPostEvents */ }
    public var finderTrusted: Bool
    public var lastExternalTrusted: Bool
    public var canPostEvents: Bool
}
```

`mode` 判定顺序（先按系统版本分流，旧系统不得被判成 `.globalOverride`）：

1. `!perTargetSupported`：`anyAccess` → `.legacy`，否则 `.notAuthorized`（此分支忽略 `globalOverride`）
2. `perTargetSupported && globalOverride` → `.globalOverride`
3. `perTargetSupported && anyAccess` → `.perApp`
4. 否则 `.notAuthorized`

说明：

- 27.3 下 `AXIsProcessTrusted()` 的语义是"全局信任或至少允许了一个目标 App"，所以 `anyAccess`
  只用作"至少授权过一个 App"的判断，不能单独当作已授权。
- "最近使用的 App"：`AppDelegate` 维护 `lastExternalFrontmostBundleIdentifier`，只记录最近一个
  **既不是轻跳自身、也不是系统设置（`com.apple.systempreferences`）**的前台 App 的 bundle ID。
  设置窗口在前台（轻跳自身）或引导流程把系统设置带到前台时，都不覆盖该记录；因此从系统设置
  返回后，它仍是进设置前使用的 App（如 TextEdit/Finder）。`accessibilityRequestTargets()` 同样
  排除轻跳自身与 `com.apple.systempreferences`。过滤规则抽成纯函数
  `isTrackableExternalBundle(_:selfBundleIdentifier:)` 供单测。
- 状态检测全部不带 prompt；唯一允许带 prompt 的调用发生在用户点击"打开系统设置"时。
- 判定与文案映射做成纯结构 + 注入输入，单测覆盖所有分支；实际采集由 App 层完成：

| 输入 | 27.3+ 采集方式 | 旧系统 |
|---|---|---|
| `perTargetSupported` | `ProcessInfo.isOperatingSystemAtLeast(27.3)` | false |
| `globalOverride` | `AccessibilityPermission.isTrustedForAllApplications()` | 固定 `false` |
| `anyAccess` | `AXIsProcessTrusted()` | `AXIsProcessTrusted()` |
| `finderTrusted` | `AccessibilityPermission.isTrusted(for: ["com.apple.finder"])` | `anyAccess` |
| `lastExternal*` | 记录的非轻跳、非系统设置 bundle → `AccessibilityPermission.isTrusted(for: [bundle])` | `anyAccess` |
| `canPostEvents` | `CGPreflightPostEventAccess()` | 同左 |

状态栏权限项标题（由 `AccessibilityStatus.mode` 决定）：

- `.globalOverride`：`辅助功能权限：已授权（所有 App）`
- `.perApp`：`辅助功能权限：已授权（仅所选 App）`
- `.legacy`：`辅助功能权限：已授权`
- `.notAuthorized`：`辅助功能权限：未授权（点击配置）`

点击该项打开设置窗口的"权限与模式"栏（不再直接调用授权请求；授权入口收敛到引导里的"打开系统设置"）。

### 5.3 设置窗口结构与文案

- 窗口：标题"轻跳设置"，`NSWindow` 样式 `[.titled, .closable, .miniaturizable]`，固定内容尺寸
  约 680×620（不可缩放），居中显示；`isReleasedWhenClosed = false`。
- 打开时：`NSApp.activate(ignoringOtherApps: true)` + `window.makeKeyAndOrderFront(nil)`；
  不改变激活策略（保持 accessory，无 Dock 图标）。
- 顶部三栏切换（SwiftUI 分段 `Picker`）：`权限与模式` / `更新` / `关于`。
- 权限状态与更新状态由 `SettingsViewModel` 驱动；权限状态在窗口可见期间每 1 秒重算一次，
  同时提供"重新检测"按钮立即刷新；更新状态由 `UpdateController` 推送。

#### 5.3.1 "权限与模式"栏

自上而下：

1. **状态卡**
   - 标题按 mode 显示：
     - 全局：`已授权 · 所有 App`（绿色徽标）
     - 按 App：`已授权 · 仅所选 App`（黄色/橙色徽标）
     - 旧系统已授权：`已授权`（绿色）
     - 未授权：`未授权`（红色）+ 副文案"完成下方配置后即可使用"
   - 状态行：
     - `控制范围`：`所有 App（覆盖系统保护）` / `仅所选 App（选取 App）` / `未授权` / `全部 App（旧版授权）`
     - `Finder`：`已授权` / `未授权`（旧系统跟随全局）
     - `最近使用的 App`：`<App 名称或 bundle>：已授权/未授权`；无记录时 `—`
     - `按键发送（⌘⇧G / Return）`：`允许` / `不允许`；当 `showsPostEventWarning` 为真时追加提示：
       "按 App 授权不包含全局按键发送，跳转可能无法完成；需要跳转请改用“覆盖系统保护”。"
   - 右侧/底部按钮：`重新检测`
2. **模式说明**（两张卡片；27.3+ 显示，旧系统显示单条说明）
   - 卡片 1 `覆盖系统保护（全局）`：
     "在系统设置里选择 Override System Protections 并逐项确认后开启。所有 App 以及以后新装的
     App 都会生效。系统会列出读取所有数据、照片、浏览记录等 5 项全局风险说明——这是系统对所有
     全局辅助功能 App 的统一提示；轻跳实际只读 Finder 窗口路径和前台 App 的打开面板，并且只在
     你点击“是”后发送跳转按键。"
   - 卡片 2 `选取 App（按 App）`：
     "只对你在系统设置里勾选的 App 生效（至少需要加入 Finder 和要打开文件面板的 App）。新安装的
     App 需要再次手动添加；按 App 授权不包含全局按键发送，轻跳的“跳转”可能无法完成。适合只
     想在小范围 App 里使用的情况。"
   - 旧系统（<27.3）单条说明：
     "此版本 macOS 使用单一的辅助功能开关：请到 系统设置 → 隐私与安全性 → 辅助功能 勾选 轻跳。"
3. **首次使用配置**（编号步骤，27.3+；旧系统为简化 2 步）
   1. 点下方"打开系统设置"，进入 隐私与安全性 → System & App Protection Override（旧系统为"辅助功能"）。
   2. 若弹出"Choose Apps for “轻跳.app” to Control"窗口，直接看下一步；否则点系统设置列表左下角
      "＋"，选择 Recently Requested → 轻跳.app。
   3. 选择模式：
      - 要所有 App 生效：点 Override System Protections（覆盖系统保护）→ 逐项点 5 个 OK →
        点 Allow System & App Protection Override。
      - 只要部分 App：点 Choose Apps（选取 App）→ 在"轻跳.app"列表里点"＋" → 在打开的应用选择器
        右上角搜索 Finder（选中 Finder.app）以及 TextEdit、Chrome、Safari 等 → 点 Done。
   4. 回到本页点"重新检测"，确认顶部显示"已授权 · 所有 App"或"已授权 · 仅所选 App"。
   5. 在任意 App 打开文件面板测试；若跳转未完成，查看上面的模式说明。
   - 按钮：`打开系统设置`（主按钮）、`重新检测`。
   - "打开系统设置"动作：先调用 `AccessibilityPermission.requestAccess(for: requestTargets)`
     （沿用现有目标列表：Finder + 当前/最近前台 App + 正在运行的 regular App，并排除轻跳自身与
     `com.apple.systempreferences`；不传 AllApplications），再 `NSWorkspace.shared.open` 打开
     `x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility`。
     旧系统沿用同一函数即可（内部走 prompt + 打开面板）。

#### 5.3.2 "更新"栏

- 顶部：`当前版本 v<CFBundleShortVersionString>`。
- 开关：`启动时自动检查更新`（默认开；读写 `HelperSettings.autoCheckUpdates`）。
- 按钮：`立即检查`（检查中显示进度并禁用；手动检查不受 24 小时间隔限制）。
- 状态行：`上次检查：<相对时间/日期>` 或 `尚未检查`。
- 结果区域：
  - 检查中：`正在检查…`
  - 已是最新：`已是最新版本（vX.Y.Z）`
  - 发现新版本：标题 `发现新版本 vX.Y.Z`（若等于 `skippedUpdateVersion` 追加"（已跳过自动提醒）"）、
    发布日期（如有）、可滚动 release notes 文本、按钮 `前往 GitHub 下载`、`跳过此版本`
    （已跳过时按钮变为 `恢复此版本提醒`）。
  - 失败：`检查失败：<本地化原因>`，自动检查失败只在"上次检查"旁小字提示，不弹窗。
- 固定提示（小字）：
  "当前构建为 ad-hoc 签名：手动下载安装新版后，macOS 会把新版视为新的 App，需要重新完成一次授权。
  更新检查只访问 GitHub Releases API，不发送任何账号或设备信息。"

#### 5.3.3 "关于"栏

- App 图标（`NSApp.applicationIconImage`）、`轻跳 Hop`、`版本 <version>`、一句话简介（复用 README 定位句）。
- `GitHub 仓库` 按钮：打开 `https://github.com/liuzhon4/hop`。
- 隐私摘要：`无遥测、无账号；仅在你开启自动检查更新时访问 GitHub Releases API。`
- 许可：`MIT`。

#### 5.3.4 菜单栏菜单

- `辅助功能权限：…`（按 5.2 的标题）→ 打开设置窗口"权限与模式"栏。
- `设置…`（`keyEquivalent: ","`）→ 打开设置窗口（保持上次所在栏；首次打开为"权限与模式"）。
- `检查更新…` / `有新版本 vX.Y.Z…`：
  - 无已知可用更新：打开设置窗口"更新"栏并立即触发一次手动检查。
  - 已知可用更新（且未被跳过）：打开设置窗口"更新"栏；不重复请求。若已知更新被跳过，标题恢复
    `检查更新…`。
- `退出 轻跳`（不变）。

### 5.4 首次使用与更新后引导

`HelperSettings` 新增 `lastLaunchedVersion: String?`。

`AppDelegate.applicationDidFinishLaunching` 中（首次 `detector.poll()` 之后延迟 0.35s 执行一次）：

```
current        = CFBundleShortVersionString
firstRun       = !settings.onboardingShown
versionChanged = settings.lastLaunchedVersion != current   // nil 视为变化：覆盖 0.3.0 等旧用户首次升到带本功能的版本
persist lastLaunchedVersion = current
state = accessibilityStatus()
if LaunchGuidePolicy.shouldOpenSettings(firstRun: firstRun, versionChanged: versionChanged, authorized: authorized(state)):
    settings.onboardingShown = true (persist)
    openSettings(tab: .permissions)
```

- `LaunchGuidePolicy.shouldOpenSettings(firstRun:versionChanged:authorized:)` 是纯函数
  （放在 `AccessibilityStatus.swift`）：`!authorized && (firstRun || versionChanged)`。
- 取代现有 `scheduleOnboardingIfNeeded` / `onboardingTimerFired` / `showOnboardingAlert`（删除 NSAlert 流程）。
- 老用户 `onboardingShown == true`、版本未变且已授权 → 不打扰。
- 首个带本功能的版本（如 0.4.0）从 0.3.0 手动替换升级：此时 `lastLaunchedVersion == nil`，
  `versionChanged` 为真；ad-hoc 更新后授权已失效，因此会打开配置引导（不会漏掉第一次升级）。
- 更新（手动替换新版）后：`versionChanged && !authorized` → 自动打开配置引导，正好承接 ad-hoc 更新重置授权。
- 同版本、`onboardingShown == true` 且仍未授权 → 不自动打开（避免每次启动都弹；状态栏仍显示未授权，
  可从菜单手动进入设置）。
- `authorized(state) = state.mode != .notAuthorized`（旧系统 `.legacy` 视为已授权）。

### 5.5 更新检查

#### 5.5.1 核心类型（`UpdateChecking.swift`）

```swift
public struct SemanticVersion: Equatable, Comparable, Codable, CustomStringConvertible {
    public let major: Int, minor: Int, patch: Int
    public init?(_ raw: String)   // 去空白；允许前导 v/V；1–3 段纯数字；缺省补 0；带 -/+ 后缀或非数字 → nil
}

public struct ReleaseInfo: Equatable, Codable {
    public let version: SemanticVersion
    public let tagName: String
    public let title: String        // name 为空时用 "v<version>"
    public let notes: String        // body，空则 ""
    public let releasePageURL: URL  // 已校验的 html_url
    public let publishedAt: Date?
}

public enum UpdateCheckError: Error, Equatable {
    case invalidResponse
    case httpStatus(Int)
    case invalidReleasePageURL
    case invalidVersion(String)
    case decodingFailed
}

public protocol ReleaseFetching: Sendable {
    func fetchLatestRelease() async throws -> ReleaseInfo
}

public final class GitHubReleaseClient: ReleaseFetching {
    public static let endpoint = URL(string: "https://api.github.com/repos/liuzhon4/hop/releases/latest")!
    public init(session: URLSession = .ephemeralSession, userAgent: String)
    public func fetchLatestRelease() async throws -> ReleaseInfo
}

public enum UpdateAvailability: Equatable {
    case upToDate(current: SemanticVersion)
    case available(ReleaseInfo, skipped: Bool)
}

public enum UpdateSchedule {
    public static let interval: TimeInterval = 24 * 60 * 60
    public static func isDue(lastCheck: Date?, now: Date) -> Bool
}

public enum UpdateAlertPolicy {
    public static func shouldAutoNotify(release: ReleaseInfo, skippedVersion: String?, notifiedVersion: String?) -> Bool
}

public enum UpdateEvaluator {
    public static func evaluate(current: SemanticVersion, release: ReleaseInfo, skippedVersion: String?) -> UpdateAvailability
}
```

`GitHubReleaseClient` 细节：

- `URLSessionConfiguration.ephemeral`，`timeoutIntervalForRequest = 10`，`timeoutIntervalForResource = 15`，
  `httpCookieStorage = nil`，`requestCachePolicy = .reloadIgnoringLocalCacheData`。
- 请求头：`Accept: application/vnd.github+json`、`User-Agent: Hop/<当前版本>`、
  `X-GitHub-Api-Version: 2022-11-28`。
- 响应校验：HTTP 200，否则 `.httpStatus(code)`；JSON 解码字段 `tag_name`、`name`、`body`、
  `html_url`、`published_at`、`draft`、`prerelease`。
- 拒绝：`draft == true`、`prerelease == true`、`tag_name` 不能解析为 `SemanticVersion`（`.invalidVersion`）、
  `html_url` 不是 `https`、host 不是 `github.com`、path 不以 `/liuzhon4/hop/releases/` 开头
  （`.invalidReleasePageURL`）。
- 不请求任何 release 资产、不下载 zip；仅元数据。

`UpdateEvaluator.evaluate`：

- `release.version > current` → `.available(release, skipped: release.version.description == skippedVersion)`；
  否则 `.upToDate(current: current)`。
- 版本比较按 major/minor/patch 数值比较（1.2 == 1.2.0；0.10.0 > 0.9.0）。

#### 5.5.2 `UpdateController`（App 层，`@MainActor`）

```swift
struct UpdateState: Equatable {
    var isChecking = false
    var lastCheckedAt: Date?
    var result: Result?   // .upToDate(String) / .available(ReleaseInfo, skipped: Bool) / .failed(String)
    var skippedVersion: String?
}
```

- 依赖注入：`fetch: () async throws -> ReleaseInfo`（生产用 `GitHubReleaseClient`，测试/预览可注入假数据）、
  `SettingsStore`、`now: () -> Date`、`presentAlert: (ReleaseInfo) -> Void`、`openURL: (URL) -> Void`、
  `onStateChange`、`onMenuTitleChange`、`currentVersion: SemanticVersion`。
- `start()`：若 `autoCheckUpdates && UpdateSchedule.isDue(lastCheck, now)`，延迟 5 秒执行自动检查；
  启动一个 3600 秒重复 Timer，每次判断 `autoCheckUpdates && isDue && !isChecking` 才发起检查。
- `setAutoCheckEnabled(_:)`：写设置并在开启时允许下一次到期检查。
- `checkNow(manual: Bool)`：
  - `guard !isChecking`；置 `isChecking`；调 `fetch()`；
  - 成功：写入 `lastUpdateCheckAt = now`；`result = .available(..., skipped:)` 或 `.upToDate`；
    `.available` 且 `manual == false` 且 `UpdateAlertPolicy.shouldAutoNotify(release, skippedVersion, notifiedVersion)`
    时：写 `notifiedUpdateVersion = release.version.description`，调用 `presentAlert(release)`；
  - 失败：不更新 `lastUpdateCheckAt`；`manual` 时 `result = .failed(本地化消息)`，自动检查静默保留旧 result
    仅更新一个 `lastError` 供更新栏小字显示（或忽略，builder 可简化为仅手动展示错误）。
  - 结束置 `isChecking = false`，通知 UI/菜单。
- `skip(_ release:)` / `unskip()`：写/清 `skippedUpdateVersion`，重算 `result.skipped` 与菜单标题。
- 菜单标题：`state.result` 为 `.available(_, skipped: false)` → `有新版本 vX.Y.Z…`；否则 `检查更新…`。
- 自动提醒 `presentAlert`：`NSAlert`，标题"发现新版本 vX.Y.Z"，正文取 release notes 首段（截断 ~300 字）
  或"轻跳 Hop vX.Y.Z 已发布"；按钮"前往下载"→ `openURL(release.releasePageURL)`；"稍后"。同一版本
  因 `notifiedUpdateVersion` 只弹一次；新版本再次提醒；跳过版本不提醒。
- 主线程约束：网络调用 `await` 离开主线程执行；UI 状态回主线程更新。

#### 5.5.3 更新时机汇总

| 触发 | 条件 | 行为 |
|---|---|---|
| 启动后 5s | `autoCheckUpdates == true` 且距上次 ≥24h（或从未检查） | 静默检查；有新版且未跳过且未提醒过 → 弹一次提醒 + 菜单项 |
| 每小时 Timer | 同上且 `!isChecking` | 同上 |
| 手动"立即检查" / 菜单"检查更新…" | 任意时刻（即使自动开关关闭） | 打开更新栏并检查；结果只显示在界面，不弹提醒 |
| 自动开关关闭 | — | 不产生任何自动请求 |

### 5.6 设置持久化（`HelperSettings` 新增字段）

| 键 | 类型 | 默认 | 用途 |
|---|---|---|---|
| `autoCheckUpdates` | Bool | `true` | 自动检查更新 |
| `lastUpdateCheckAt` | Double? | `nil` | 最近一次成功检查（epoch 秒） |
| `skippedUpdateVersion` | String? | `nil` | 跳过自动提醒的版本（如 `0.4.0`） |
| `notifiedUpdateVersion` | String? | `nil` | 已自动提醒过的版本 |
| `lastLaunchedVersion` | String? | `nil` | 上次启动的 `CFBundleShortVersionString`，用于更新后引导 |

- `init(from:)` 全部 `decodeIfPresent` + 默认值，保证旧 `settings.json` 可直接读取。
- `SettingsStore` 提供 `setAutoCheckUpdates(_:)`、`setLastUpdateCheckAt(_:)`、`setSkippedUpdateVersion(_:)`、
  `setNotifiedUpdateVersion(_:)`、`setLastLaunchedVersion(_:)`。

### 5.7 测试计划

单元测试（`PanelHelperCoreTests`，无网络、无 UI）：

1. `SemanticVersion`：`0.3.0 < 0.4.0`；`0.9.0 < 0.10.0`；`v1.2 == 1.2.0`；空串、`v`、`1.x`、
   `1.2.3-beta` 返回 nil；相等性。
2. `GitHubReleaseClient` 解码/校验（抽出纯 `ReleaseInfo.decode(from:)` 便于测试）：
   合法 fixture → `ReleaseInfo`；draft/prerelease → 拒绝；非 `github.com` host → `.invalidReleasePageURL`；
   path 不在 `/liuzhon4/hop/releases/` → 拒绝；tag 非语义化 → `.invalidVersion`；缺字段 → `.decodingFailed`。
3. `UpdateEvaluator`：新版本 → `.available`；同版本/旧版本 → `.upToDate`；skipped 标记。
4. `UpdateSchedule`：nil → due；23h59m → not due；24h → due；时钟回拨（now < lastCheck）→ due。
5. `UpdateAlertPolicy`：首次新版本 → true；已提醒版本 → false；跳过版本 → false；新版本 → true。
6. `AccessibilityStatusEvaluator`：27.3+ 全局 → `.globalOverride`；按 App（anyAccess true、非全局）→ `.perApp`；
   none → `.notAuthorized`；旧系统（`perTargetSupported == false`）已授权 → `.legacy`、未授权 →
   `.notAuthorized`，**即使传入 `globalOverride == true` 也不得判成 `.globalOverride`**；
   `showsPostEventWarning` 只在 27.3+ perApp 且 `canPostEvents == false` 时为 true；
   `isTrackableExternalBundle(_:selfBundleIdentifier:)` 拒绝空串、轻跳自身与 `com.apple.systempreferences`，
   接受 Finder/TextEdit 等普通 App。
7. `LaunchGuidePolicy`：首次启动未授权 → true；版本变化（含 `lastLaunchedVersion == nil`）且未授权 → true；
   同版本未授权但已看过引导 → false；任意已授权 → false。
8. `HelperSettings`：新字段默认值；旧 JSON（无新键，`onboardingShown = true`、无 `lastLaunchedVersion`）解码
   不丢字段且触发"版本变化"；新字段读写往返。

手工/集成验证（实现完成后）：

- 未授权首次启动（临时 `PANEL_HELPER_SETTINGS_DIR` 或新设置目录）→ 自动打开设置窗口"权限与模式"，
  状态"未授权"，模式说明与步骤文案完整；`onboardingShown` 置真后再次启动不重复自动打开。
- 模拟旧 `settings.json`（`onboardingShown = true`、无 `lastLaunchedVersion`）且未授权启动 → 自动打开
  设置窗口（验证首个带本功能版本的升级路径，模拟 0.3.0 → 0.4.0 更新后重新授权）。
- 版本号变化 + 未授权启动 → 自动打开设置窗口；同版本未授权再次启动 → 不自动打开。
- 点"打开系统设置" → 系统设置打开到对应面板；未授权状态检测不弹任何系统窗；返回设置窗口后
  "最近使用的 App"仍是进系统设置前的 App（如 TextEdit/Finder），不是"系统设置"。
- 覆盖系统保护授权后：状态"已授权 · 所有 App"，Finder/最近 App 已授权，按键发送允许，菜单标题对应变化。
- 仅"选取 App"授权（Finder + 一个 App）：状态"已授权 · 仅所选 App"，并显示按键发送警告。
- 更新栏：手动检查（mock 或真实 GitHub API）→ 最新/可用/失败三态；"前往 GitHub 下载"只打开
  `github.com/liuzhon4/hop/releases/...`；自动开关关闭重启后无自动请求。
- 回归：`PanelHelperCoreTests`、`PanelProbeCoreTests` 全绿；`./PanelHelper/scripts/build.sh` 成功且
  签名有效；`轻跳.app` 无 Dock 图标；面板检测/浮窗/跳转行为不变。
- 本地发布前检查：`swift build --package-path PanelProbe --product axprobe`、两套
  `swift run ...Tests`、`./PanelHelper/scripts/build.sh` 全部通过；`.github/workflows/ci.yml` 已删除，
  README 无 CI 徽章；27.3 常量在旧系统上仍为弱链接（`nm -m` 确认 `weak external`）。

### 5.8 文档更新

- `README.md` / `README.en.md`：
  - 功能列表补充"设置窗口（模式说明、首次配置引导、更新提示）"；
  - 下载/首次启动段落改为指向设置窗口的首次配置引导；
  - "纯本地/无网络代码/无自动更新"等表述改为准确表述：本地运行、无遥测；仅可关闭的 GitHub
    Releases 更新检查（只提示、不自动下载安装）；
  - 权限与隐私段落补充 ad-hoc 更新后需要重新授权；
  - 移除顶部的 CI 徽章（删除 `.github/workflows/ci.yml` 后不再显示）。
- `docs/PRIVACY.md`：
  - Permissions 增加"设置窗口只读取授权状态，不触发授权"；
  - 新增 "Update checks" 小节：endpoint、触发时机、请求头/UA、不发送的信息、开关位置、
    下载通过浏览器、无自动安装；
  - 更新 "Network" 节（当前"Contains no networking code"必须改写）。
- `docs/ARCHITECTURE.md`：组件表加入 `SettingsWindowController` / `SettingsView` / `SettingsViewModel` /
  `UpdateController`；`PanelHelperCore` 说明加入 `UpdateChecking`、`AccessibilityStatus`；
  `PanelProbeCore` 说明补充 `isTrustedForAllApplications`。
- `docs/RELEASING.md`：新增"第 0 步：发布前本地验证"（构建 axprobe、跑 `PanelProbeCoreTests` 与
  `PanelHelperCoreTests`、执行 `./PanelHelper/scripts/build.sh`）；说明更新检查读取 GitHub
  `/releases/latest`，发布需为非 draft、非 prerelease、tag 为 `v<version>`；提示用户升级后可能需要
  重新授权；其余发布步骤不变。
- 删除 `.github/workflows/ci.yml`（不再使用 GitHub Actions CI）；README 移除 CI 徽章。
- `CHANGELOG.md`：Unreleased 记录设置窗口、首次配置引导、更新提示、隐私说明变更、移除 CI。

## 6. 关键决策记录

- 更新只提示、手动下载：用户无 Developer ID 且明确只要提示；不实现自动安装。
- 使用 GitHub Releases API 而非静态清单/Atom：零发版流程改动，自带 release notes 与 release 页面 URL；
  未认证 60 次/小时对每日一次检查足够。
- 不引入 Ed25519/代码签名校验：不下载、不执行更新包；只校验并打开 GitHub release 页面域名/路径。
- 设置窗口用 SwiftUI（`NSHostingController` 托管）：不引第三方依赖；复杂说明/步骤/动态状态用
  SwiftUI 更省代码。保持 `LSUIElement`，窗口由用户操作打开时激活。
- 权威权限状态基于 `AccessibilityStatusEvaluator`，不用单一 `AXIsProcessTrusted()` 布尔值。
- 首次引导由 `NSAlert` 改为设置窗口内引导；`onboardingShown` 保持兼容，新增 `lastLaunchedVersion`
  处理更新后重新授权；`lastLaunchedVersion == nil` 视为版本变化，保证首个带本功能的版本
  （0.3.0 → 0.4.0）升级后也能自动打开引导。
- 授权模式判定先按系统版本分流：旧系统（<27.3）只返回 `.legacy` / `.notAuthorized`，不读取
  `globalOverride`，避免误报"覆盖系统保护"。
- "最近使用的 App" 与授权请求目标都排除轻跳自身与 `com.apple.systempreferences`，避免引导流程
  把系统设置记成最近 App、或在请求目标里混入系统设置。
- 不保留 GitHub Actions CI：仓库为单人维护，CI 实际只跑两套已有单测（本地 `swift run` 几秒完成），
  且 `macos-15-intel` runner 的旧 SDK 与 27.3 新 API 冲突，保留 CI 会迫使引入无谓的 `dlsym`
  兼容。实施时删除 `.github/workflows/ci.yml` 与 README 的 CI 徽章，把发布前本地测试写进
  `docs/RELEASING.md`；27.3 常量直接引用 + `#available` 门控。
- 保留现有 `AccessibilityPermission.requestAccess(for:)` 作为"打开系统设置"底层动作，不改其
  按目标请求行为；全局覆盖由用户在系统设置中自行选择。

## 7. 留给实现者的细节

- SwiftUI 视觉细节（间距、字号、SF Symbols 选型、圆角/描边）按原生 macOS 风格自行决定；
  文案内容以 5.3 为准，可微调措辞但不改变事实性说明。
- 设置窗口是否记住最后所在栏（简单内存保存 vs 设置持久化）由实现者决定；首次打开默认"权限与模式"。
- 自动检查失败的错误展示方式（静默保留旧状态 vs 更新栏小字提示）可简化，但不得弹窗打扰。
- 窗口尺寸如需微调可调整，但需保证 680×620 下三栏内容无需横向滚动。
- 更新栏 release notes 的富文本/纯文本呈现方式（`Text` 截断 vs 滚动 `ScrollView`）自行决定。
- 是否在设置窗口可见且停留在"更新"栏时跳过自动提醒弹窗由实现者决定。
