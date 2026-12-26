# 浮窗确认界面重做（方案 A：精致双行卡片）实施计划

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 把轻跳浮窗确认条从 380×84 的默认 AppKit 控件重做为 392pt 宽、文件夹名主标题、`~` 路径、语义状态行与主次胶囊按钮的精致双行卡片，并保持非激活浮窗与既有导航语义。

**Architecture:** 继续使用 AppKit 自定义视图（不引入 SwiftUI 托管）：`FloatingPanelController` 内用自定义 `FloatingPillButton`、图标块、40pt 多窗口行与 `NSVisualEffectView` 实现视觉；`PanelHelperCore` 只增加纯逻辑的 `ConfirmPromptContent.displayTitle`、`statusKind` 与 `FloatingLayout.multiSize`，便于单测与测试坐标更新。`StateSnapshot` 的 `promptQuestion` 切换为新显示标题，保留按钮 frame 字段。

**Tech Stack:** Swift 6 / AppKit / CoreGraphics / Swift Package Manager / 现有 `PanelHelperCoreTests`（同步测试框架）。

**Spec:** `docs/superpowers/specs/2026-12-26-floating-prompt-card-design.md`（批准日期 2026-12-26；参考稿 `docs/mockups/prompt-redesign.html`）

## Global Constraints

- 面板宽度 **392pt**，单窗口高度 **104pt**；圆角 **16pt** 连续圆角；材质 `NSVisualEffectView` `.popover`（`.behindWindow`, `.active`）。
- 所有功能性文字 **≥ 11pt**；标题 14pt semibold，路径/状态/元信息 11pt，行名称 12pt semibold，按钮 12pt semibold。
- 浮窗保持 `.nonactivatingPanel`、`.borderless`、`canBecomeKey = false`、`canBecomeMain = false`、`.floating`；按钮必须首击生效（`acceptsFirstMouse`），不激活轻跳。
- 不添加任何全局键盘监听或回车/Esc 快捷键；只保留点击/行选择。
- 使用系统语义色（`.labelColor`、`.secondaryLabelColor`、`.controlAccentColor`、`.systemOrange`、`.systemRed`、`.separatorColor`），不硬编码浅色/黑字；深浅色切换动态更新图层颜色。
- 路径显示使用 `NSString.abbreviatingWithTildeInPath`（`~` 缩写）+ 单行中间截断；`toolTip`/无障碍标签保留完整绝对路径；Core 的 `targetPath` 始终是原始绝对路径。
- 保留 `FloatingPanelController` 的 `panel`、`currentContent`、`lastFloatingFrameTopLeft`、`lastYesButtonFrameTopLeft`、`lastNoButtonFrameTopLeft` 以及 `onConfirm`/`onDecline`/`onSelectTarget` 回调语义；`yes` 对应主“跳转”按钮，`no` 对应次按钮（`不跳转`/`关闭`）。
- 多窗口最多可见 5 行、可滚动；行高 40pt；列表容器内边距 4、行间距 2；`FloatingLayout.multiSize` 高度公式见 Task 2。
- 不修改 `Info.plist`、签名/更新链路、权限页/更新页/关于页、面板检测、Finder 解析或导航安全核心。
- 不新增第三方依赖；不提交任何临时调试注入代码。
- 既有测试数保持 **44**（扩展现有测试函数，不新增测试函数名）；每个任务最终都运行 `swift run --package-path PanelHelper PanelHelperCoreTests`，预期 `44 tests passed`。

## Review Focus

- 长文件夹名/长路径在 392pt 宽度内不得挤出按钮或与相邻标签重叠；标题/行名尾部截断，路径中间截断，tooltip 与无障碍标签保留完整绝对路径。由 Task 3/4 实现与 Task 5 截图/冒烟验收覆盖。
- 多窗口 2/3/6 个目标：高度严格使用 `FloatingLayout.multiSize`，最多 5 行可滚动，选中高亮/勾选与 `当前目录`/`空目录` 徽章不重叠、不被截断。由 Task 2 `multiSize` 单测、Task 4 实现、Task 5 冒烟覆盖。
- 六种状态（单窗口 ready / 多窗口 / 空目录 / 当前目录 / 失败 / 跳转中）的颜色、图标、文案与按钮可用状态必须一致：警告橙、失败红、进度强调色，颜色不是唯一信息载体。由 Task 1 `statusKind` 单测、Task 3/4 状态映射、Task 5 多状态截图覆盖。
- 浮窗仍不能成为 key window；首击“跳转 / 不跳转 / 关闭”和多窗口行选择立即触发原有回调，不激活轻跳，不新增键盘监听。由 Task 5 点击冒烟与 `run-simple-confirm-integration.py`（若辅助功能权限可用）覆盖。
- 快照/脚本契约：`promptQuestion` 等于新 `displayTitle`，`yesButtonFrameTopLeft`/`noButtonFrameTopLeft` 对应新按钮实际 frame，`floatingFrameTopLeft` 与新尺寸一致，既有 `prompt_ready` 流程不回归。由 Task 5 修改 `AppDelegate`/脚本并验收。

---

### Task 0: 提交设计文档、设计稿与实施计划

**Files:**
- Create（已存在，待纳入版本控制）: `docs/superpowers/specs/2026-12-26-floating-prompt-card-design.md`
- Create（已存在，待纳入版本控制）: `docs/mockups/prompt-redesign.html`
- Create（已存在，待纳入版本控制）: `docs/superpowers/plans/2026-12-26-floating-prompt-card.md`

**Interfaces:**
- Consumes: 无
- Produces: 后续任务可引用的 spec/plan/mockup 文件

- [ ] **Step 1: 检查并提交文档**

```bash
git status --short
git add docs/superpowers/specs/2026-12-26-floating-prompt-card-design.md \
  docs/mockups/prompt-redesign.html \
  docs/superpowers/plans/2026-12-26-floating-prompt-card.md
git commit -m "docs: add floating prompt card design, mockup and plan"
```

预期：仅提交上述三个文档文件，无 App 代码改动。

---

### Task 1: Core 提示标题与状态种类

**Files:**
- Modify: `PanelHelper/Sources/PanelHelperCore/ConfirmPrompt.swift`
- Test: `PanelHelper/Tests/PanelHelperCoreTests/main.swift`（扩展现有 `testConfirmPrompt`）

**Interfaces:**
- Consumes: 现有 `ConfirmPromptContent`、`ConfirmPromptBuilder`
- Produces:
```swift
public enum PromptStatusKind: Equatable, Sendable {
    case none
    case warning
    case error
    case progress
}

// ConfirmPromptContent
public let statusKind: PromptStatusKind
public var displayTitle: String { get }

// init(..., statusText: String, statusKind: PromptStatusKind = .none, canConfirm: Bool, ...)
```
- `displayTitle` 规则：`targets.count > 1` → `"跳转到哪个文件夹？"`；否则 `targetFolderName` 非空 → `"跳转到「\(targetFolderName)」？"`；否则 → `"跳转到这个文件夹？"`。
- `ConfirmPromptBuilder` 设置：`isNavigating` → `.progress`；`lastFailureMessage` 非空 → `.error`；选中 `.empty`/`.alreadyAtTarget` → `.warning`；其余（ready/多窗口/hidden/consumed/resolved）→ `.none`。`question` 常量保留不变。

- [ ] **Step 1: 扩展失败测试**

在 `testConfirmPrompt` 中追加断言：

```swift
try expectEqual(ready.displayTitle, "跳转到「target」？", "single title uses folder name")
try expectEqual(multi.displayTitle, "跳转到哪个文件夹？", "multi title")
try expectEqual(missing.displayTitle, "跳转到这个文件夹？", "fallback title without folder")
try expectEqual(ready.statusKind, .none, "ready status kind")
try expectEqual(multi.statusKind, .none, "multi status kind")
try expectEqual(navigating.statusKind, .progress, "navigating status kind")
try expectEqual(emptyFirst.statusKind, .warning, "empty status kind")
try expectEqual(atTarget.statusKind, .warning, "at target status kind")
try expectEqual(failed.statusKind, .error, "failure status kind")
```

- [ ] **Step 2: 运行测试确认失败**

Run: `swift run --package-path PanelHelper PanelHelperCoreTests`
Expected: 编译失败（`ConfirmPromptContent` 没有 `displayTitle` / `statusKind` / `PromptStatusKind`）。

- [ ] **Step 3: 实现**

在 `ConfirmPrompt.swift` 添加 `PromptStatusKind`；`ConfirmPromptContent` 增加 `statusKind` 存储属性（init 参数带默认 `.none`）与 `displayTitle` 计算属性；更新 `ConfirmPromptBuilder` 的 `hidden()`/`visible(...)` 分支显式传入正确的 `statusKind`，确保 `isNavigating` 早返回 `.progress`、失败 `.error`、空/当前目录 `.warning`、其余 `.none`。

- [ ] **Step 4: 运行测试确认通过**

Run: `swift run --package-path PanelHelper PanelHelperCoreTests`
Expected: `44 tests passed`。

- [ ] **Step 5: 提交**

```bash
git add PanelHelper/Sources/PanelHelperCore/ConfirmPrompt.swift PanelHelper/Tests/PanelHelperCoreTests/main.swift
git commit -m "feat: expose floating prompt display title and status kind"
```

---

### Task 2: 浮窗尺寸与多窗口高度公式

**Files:**
- Modify: `PanelHelper/Sources/PanelHelperCore/FloatingLayout.swift`
- Test: `PanelHelper/Tests/PanelHelperCoreTests/main.swift`（更新 `testLayoutBelow` / `testLayoutAbove` / `testLayoutClamp` / `testLayoutMultiScreen`）

**Interfaces:**
- Consumes: 现有 `FloatingLayout.place(...)`
- Produces:
```swift
public static let defaultSize = CGSize(width: 392, height: 104)
public static func multiSize(targetCount: Int, maxVisibleRows: Int = 5) -> CGSize
```
`multiSize`：`targetCount <= 1` 返回 `defaultSize`；否则 `rows = min(targetCount, max(1, maxVisibleRows))`，`listHeight = 8 + rows * 40 + max(0, rows - 1) * 2`，`height = 14 + 32 + 10 + listHeight + 12 + 10 + 28 + 12`，宽度 `392`。

- [ ] **Step 1: 更新测试（新尺寸/坐标/高度）**

更新 `testLayoutBelow`：`topLeft.origin.x == 304`（500-196），`topLeft.origin.y == 508`，`topLeft.size == FloatingLayout.defaultSize`，并追加：

```swift
try expectEqual(FloatingLayout.multiSize(targetCount: 1), FloatingLayout.defaultSize, "single target uses default size")
try expectEqual(FloatingLayout.multiSize(targetCount: 2), CGSize(width: 392, height: 208), "two rows height")
try expectEqual(FloatingLayout.multiSize(targetCount: 3), CGSize(width: 392, height: 250), "three rows height")
try expectEqual(FloatingLayout.multiSize(targetCount: 5), CGSize(width: 392, height: 334), "five rows height")
try expectEqual(FloatingLayout.multiSize(targetCount: 6), CGSize(width: 392, height: 334), "caps visible rows at five")
```

更新 `testLayoutAbove`：`topLeft.origin.y == 588`（700-8-104）。
更新 `testLayoutClamp`：`topLeft.origin.x == 600`（1000-8-392）。
更新 `testLayoutMultiScreen`：`topLeft.origin.x == -2500`（-2304-196），`result.origin.y == 272`（1440-1064-104），其余 y 不变（1064）。

- [ ] **Step 2: 运行测试确认失败**

Run: `swift run --package-path PanelHelper PanelHelperCoreTests`
Expected: FAIL（新坐标/`multiSize` 不存在导致编译失败）。

- [ ] **Step 3: 实现**

在 `FloatingLayout.swift` 更新 `defaultSize` 并添加 `multiSize(targetCount:maxVisibleRows:)`；`place(...)` 逻辑保持不变。

- [ ] **Step 4: 运行测试确认通过**

Run: `swift run --package-path PanelHelper PanelHelperCoreTests`
Expected: `44 tests passed`。

- [ ] **Step 5: 提交**

```bash
git add PanelHelper/Sources/PanelHelperCore/FloatingLayout.swift PanelHelper/Tests/PanelHelperCoreTests/main.swift
git commit -m "feat: size floating prompt for refined card layout"
```

---

### Task 3: 单窗口卡片与自定义控件

**Files:**
- Modify: `PanelHelper/Sources/PanelHelper/FloatingPanelController.swift`

**Interfaces:**
- Consumes: Task 1 `ConfirmPromptContent.displayTitle` / `statusKind`、Task 2 `FloatingLayout.defaultSize`
- Produces:
  - `FloatingPanelController` 保持现有 `init(onConfirm:onDecline:onSelectTarget:)`、`panel`、`update(_:)`、`currentContent`、`lastFloatingFrameTopLeft`、`lastYesButtonFrameTopLeft`、`lastNoButtonFrameTopLeft` 接口。
  - 单窗口 392×104 卡片：标题 `content.displayTitle`；路径 `(content.targetPath as NSString).abbreviatingWithTildeInPath`，等宽 11pt、中间截断、完整路径 tooltip；状态行按 `content.statusKind` 显示（`.none` 时钟图标 + `最近访问`；`.warning` 橙色 `exclamationmark.circle.fill` + `statusText`；`.error` 红色同图标 + `statusText`；`.progress` 强调色 spinner + `statusText`）。
  - 次按钮标题：`content.canConfirm ? "不跳转" : "关闭"`；主按钮 `跳转` + `arrow.right`；主按钮 `isEnabled = content.canConfirm`，次按钮 `isEnabled = content.canDismiss`；`lastYesButtonFrameTopLeft` 指向主按钮，`lastNoButtonFrameTopLeft` 指向次按钮。
  - 本任务保留现有 `TargetRowView`/多窗口布局逻辑可编译（仅使用新宽度与按钮尺寸），多窗口完整重做留到 Task 4。

- [ ] **Step 1: 实现自定义控件与单窗口布局**

在 `FloatingPanelController.swift` 内：
- 添加 `FloatingPillButton`（`NSButton` 子类或封装）：`acceptsFirstMouse = true`、hover `NSTrackingArea`、`isEnabled` 样式、primary/ghost 两态、圆角胶囊、文字 + SF Symbol（`arrow.right`）、语义色；按钮高度 28pt。
- 添加文件夹图标块视图（36/30/24 三种尺寸变体）：渐变 `systemYellow`→`systemOrange`、圆角 10/8/6、白色或 `#5B3500` `folder.fill` 图标、内高光/轻阴影。
- 配置 `contentView`：`.popover` 材质、圆角 16 连续、`masksToBounds`、动态 0.5pt 边框（`viewDidChangeEffectiveAppearance` 更新）。
- 重写 `layoutSingle` 坐标按 spec §4.2（内边距 14、图标 36、标题 14pt semibold、路径 11pt 等宽、分隔线 y=63、按钮高 28 右对齐、状态行 11pt）。
- `update(_:)` 对单窗口设置标题/路径/状态行/按钮标题与可用状态；多窗口分支暂时沿用旧 `layoutMulti`，但按钮改用新 `FloatingPillButton` 并保持可用状态/标题一致。

- [ ] **Step 2: 编译并运行核心测试**

Run: `swift build --package-path PanelHelper --product PanelHelper && swift run --package-path PanelHelper PanelHelperCoreTests`
Expected: `Build complete!`；`44 tests passed`。

- [ ] **Step 3: 提交**

```bash
git add PanelHelper/Sources/PanelHelper/FloatingPanelController.swift
git commit -m "feat: redesign single-window floating prompt card"
```

---

### Task 4: 多窗口列表、状态统一与动效/可访问性

**Files:**
- Modify: `PanelHelper/Sources/PanelHelper/FloatingPanelController.swift`

**Interfaces:**
- Consumes: Task 1 `statusKind`/`displayTitle`、Task 2 `FloatingLayout.multiSize(targetCount:)`、Task 3 自定义控件
- Produces:
  - 多窗口布局使用 `FloatingLayout.multiSize(targetCount: content.targets.count)`；头部：30pt 图标块 + `跳转到哪个文件夹？`（14pt semibold）+ `Finder 打开了 N 个窗口`（11pt secondary）+ 数量胶囊；列表容器：内边距 4、行高 40、行间距 2、圆角 11、`labelColor` 3.5% 底 + 0.5pt 描边；最多可见 5 行，超出滚动（overlay 滚动条）。
  - `TargetRowView` 重写：24pt 行图标（选中强调色实心底 + 白色 `folder.fill`；未选中 `quaternaryLabelColor` 底）、12pt semibold 文件夹名（尾部截断）、11pt 等宽 `~` 路径（中间截断 + 完整路径 tooltip）、选中行强调色 10% 背景 + 1pt 强调色 34% 内描边 + 右侧 18pt 强调色实心勾选圆；未选中徽章 `当前目录`/`空目录` 使用 11pt 橙色胶囊；行点击回调保持 `onSelectTarget(target.path)`。
  - 底部：分隔线 + 左侧 `已选中「<folderName>」`；右侧按钮同 Task 3；多窗口 `canConfirm=false` 时主按钮禁用、次按钮“关闭”。
  - 可访问性：图标装饰隐藏；标题/路径组合 `accessibilityLabel`；多窗口行 `accessibilityRole = .button`、`accessibilityLabel`（名称、路径、选中/当前目录/空目录）与 `.selected` trait。
  - 动效：隐藏→显示时 `alphaValue` 0→1，0.14s ease-out（不改变 frame）；遵守 `accessibilityDisplayShouldReduceMotion`；按钮/行 hover 0.12s 过渡；不引入键盘监听。
  - 删除旧的固定 `listHeaderHeight=46/listFooterHeight=36/rowHeight=38` 常量与旧布局代码。

- [ ] **Step 1: 重做多窗口布局与行视图**

按上述接口修改 `FloatingPanelController.swift`；`update(_:)` 多窗口分支计算 `size = FloatingLayout.multiSize(targetCount: content.targets.count)`；`renderRows` 使用 40pt 行与新 `TargetRowView`；`scrollView` 可见 5 行、`hasVerticalScroller = content.targets.count > 5`；保证 `yesButton`/`noButton` frame 更新并反映在 `lastYesButtonFrameTopLeft`/`lastNoButtonFrameTopLeft`。

- [ ] **Step 2: 面板显示淡入与外观更新**

在隐藏→可见转换时执行 alpha 淡入（reduce motion 时直接设为 1）；`viewDidChangeEffectiveAppearance` 更新边框/选中颜色等 CGColor 属性。

- [ ] **Step 3: 编译并运行核心测试**

Run: `swift build --package-path PanelHelper --product PanelHelper && swift run --package-path PanelHelper PanelHelperCoreTests`
Expected: `Build complete!`；`44 tests passed`。

- [ ] **Step 4: 提交**

```bash
git add PanelHelper/Sources/PanelHelper/FloatingPanelController.swift
git commit -m "feat: redesign multi-window floating prompt list and states"
```

---

### Task 5: 快照/集成脚本契约、文档与最终 UI 冒烟

**Files:**
- Modify: `PanelHelper/Sources/PanelHelper/AppDelegate.swift`
- Modify: `PanelHelper/scripts/run-simple-confirm-integration.py`
- Modify: `CHANGELOG.md`、`docs/ARCHITECTURE.md`
- Test: `PanelHelper/Tests/PanelHelperCoreTests/main.swift`（必要时只运行不改断言，除 Task 1/2 已更新外）

**Interfaces:**
- Consumes: Task 1 `displayTitle`、Task 3/4 新 `FloatingPanelController` 与快照 frame 字段
- Produces:
  - `AppDelegate` 写入 `promptQuestion: prompt.displayTitle`；其余快照字段不变。
  - `run-simple-confirm-integration.py` 的 `prompt_ready` 期望 `state.get("promptQuestion") == f"跳转到「{Path(path).name}」？"`（`Path` 已在文件顶部导入）。
  - `CHANGELOG.md` 新增 `## [Unreleased]` 组，记录“浮窗确认界面重做（方案 A 精致双行卡片）”；`docs/ARCHITECTURE.md` 更新 `FloatingPanelController.swift` 描述（392pt 双行卡片、状态行、主次胶囊按钮、多窗口列表）。

- [ ] **Step 1: 更新快照与集成脚本**

修改 `AppDelegate.swift`（`promptQuestion`）；修改 `run-simple-confirm-integration.py` 中 `prompt_ready` 的 `promptQuestion` 比较；更新 `CHANGELOG.md` 与 `docs/ARCHITECTURE.md`。

- [ ] **Step 2: 编译、核心测试与构建 App**

Run:
```bash
swift build --package-path PanelHelper --product PanelHelper
swift run --package-path PanelHelper PanelHelperCoreTests
./PanelHelper/scripts/build.sh
```
Expected: `Build complete!`；`44 tests passed`；`Built .../轻跳.app (ad-hoc signed, development only)`。

- [ ] **Step 3: 临时调试注入做全状态 UI 冒烟（不提交调试代码）**

在 `AppDelegate.applicationDidFinishLaunching` 末尾临时加入环境变量 `HOP_FLOATING_DEBUG_STATE` 调试块：构造 `ConfirmPromptContent`（`panelFrameTopLeft = CGRect(x: 400, y: 200, width: 500, height: 300)`），按状态 `single` / `multi2` / `multi3` / `multi6` / `empty` / `atTarget` / `failed` / `loading` 调用 `floating.update(...)`；`HOP_FLOATING_DEBUG_DARK=1` 时设置 `NSApp.appearance = NSAppearance(named: .darkAqua)`。用 `PANEL_HELPER_SETTINGS_DIR=<tmp>` + `open -na PanelHelper/build/轻跳.app` 启动并截图检查：

- 单窗口：标题 `跳转到「build」？`、`~` 缩写路径、完整路径 tooltip、时钟 + `最近访问`、`不跳转`/`跳转` 按钮；
- 多窗口 2/3/6：标题/副标题/数量胶囊、5 行上限滚动、选中高亮+勾选、`当前目录`/`空目录` 徽章、底部 `已选中「build」`；
- 空目录/当前目录：橙色警告图标+文案、主按钮禁用、次按钮“关闭”；
- 失败：红色状态；跳转中：spinner + 禁用按钮；
- 浅色/深色各状态无截断、无重叠、字号 ≥ 11pt；点击主/次按钮与多窗口行验证首击生效且不激活轻跳。

检查后删除调试代码并确认 `rg "HOP_FLOATING_DEBUG" PanelHelper/Sources` 无结果。

- [ ] **Step 4: 如权限可用，运行集成脚本**

Run: `python3 PanelHelper/scripts/run-simple-confirm-integration.py`（需辅助功能权限；若本机不可用，记录原因并跳过，不能以跳过冒充通过）。
Expected（可用时）：脚本通过，无回归。

- [ ] **Step 5: 提交**

```bash
git add PanelHelper/Sources/PanelHelper/AppDelegate.swift PanelHelper/scripts/run-simple-confirm-integration.py CHANGELOG.md docs/ARCHITECTURE.md
git commit -m "docs: update floating prompt snapshot contract and docs"
```

---

## Self-Review

- **Spec 对齐**：§4.2 单窗口 392×104 布局 → Task 3；§4.3 多窗口列表/`multiSize` → Task 2 + Task 4；§4.4 状态样式/`statusKind` → Task 1 + Task 3 + Task 4；§4.5 字号与截断 → Task 3/4 + 冒烟；§4.6 动效 → Task 4；§5 文案/快照/集成脚本 → Task 1 + Task 5；§6 可访问性 → Task 4；§7 架构决策 → Task 1/2/3；§8 测试/验收 → Task 1/2/5。
- **类型一致性**：`PromptStatusKind` 在 Task 1 定义并被 Task 3/4 消费；`displayTitle` 在 Task 1 定义并被 Task 3/5 消费；`FloatingLayout.defaultSize`/`multiSize` 在 Task 2 定义并被 Task 3/4 消费；`FloatingPanelController` 对外接口在 Task 3/4 保持不变。
- **测试数量**：所有测试扩展均落在现有测试函数内，保持 `44 tests passed`；不新增测试函数。
- **已知取舍**：不加全局键盘监听（spec 非目标）；旧 `question` 常量与 `ConfirmPromptBuilder.question` 保留兼容，UI 与快照改用 `displayTitle`；UI 视觉验收依赖手工截图 + 可选集成脚本。
