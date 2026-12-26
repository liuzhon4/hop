# 轻跳浮窗确认界面重做（方案 A：精致双行卡片）设计文档

日期：2026-12-26
状态：待批准
关联设计稿：`docs/mockups/prompt-redesign.html`（方案 A，单窗口/多窗口/状态提示/跳转中 × 浅色/深色）

## 1. 意图与原因

当前的浮窗确认条是 380×84 的 AppKit 默认控件拼装：系统文件夹图标、粗体问题、单行中间截断路径、两个灰色“是 / 否”按钮。

实际使用中暴露出三个问题：

- **目标不清楚**：标题“是否跳转到最近访问的路径？”没有说出目标文件夹名；`targetFolderName` 已经存在，却没有成为视觉主角。
- **路径不可读**：路径以绝对路径 + 中间截断显示，截图中变成 `/Users/edward/Documents/...lorer/hop/PanelHelper/build`，中间的目录层级丢失。
- **操作没有主次**：“是 / 否”需要回读问题才能理解含义，两个按钮视觉权重相同；空目录、当前目录、跳转中、失败等状态与正常状态共用一套旧样式。

经过 GitHub 调研与 HTML 三方向对比，确定采用 **方案 A：精致双行卡片**——保留非激活浮窗形态与点击确认，重做信息层级、路径显示、按钮主次、多窗口列表与状态样式。

## 2. 目标 / 非目标 / 反目标

### 目标

- 单窗口、多窗口、空目录/当前目录/失败、跳转中四种状态都有统一且清晰的视觉语言。
- 标题直接显示目标文件夹名；路径以 `~` 缩写显示并在悬停时提供完整路径。
- 主操作（跳转）与次操作（不跳转/关闭）有明确主次；按钮使用动作词而不是“是 / 否”。
- 保持浮窗不抢焦点、不激活 轻跳、首击即可点击；保留现有 `StateSnapshot` 诊断字段与多屏定位算法。
- 深色/浅色模式均使用系统语义色，功能性文字不小于 11pt。

### 非目标

- 不添加全局键盘快捷键（Enter/Esc 监听）：文件面板可能正在输入文件名或搜索，浮窗不能抢键盘；保留点击操作。
- 不改动面板检测、Finder 目录解析、导航安全核心、授权逻辑或更新功能。
- 不改为 SwiftUI 重写浮窗（见 §7 架构决策）。
- 不支持多选、文件夹拖拽、手动输入路径等新功能。

### 反目标（即使能跑也算失败）

- 浮窗变成 key window / 抢走文件面板焦点，或第一次点击只激活窗口而不触发按钮。
- 点击“是”之外的空白区域或按钮导致文件面板行为异常。
- 长文件夹名/长路径导致按钮被挤出面板或文字重叠。
- 颜色成为唯一状态载体（必须同时有图标/文案/按钮可用状态）。

## 3. 现状与集成点

- `PanelHelper/Sources/PanelHelper/FloatingPanelController.swift`
  - `FloatingPanel: NSPanel`：`.nonactivatingPanel` + `.borderless`，`canBecomeKey = false`，`canBecomeMain = false`，`level = .floating`，`orderFrontRegardless()` 显示。
  - 当前视图：`NSVisualEffectView`（`.popover` 材质）+ `folderIcon`/`titleLabel`/`pathLabel`/`statusLabel`/`yesButton`/`noButton` + 多窗口 `TargetRowView` 列表。
  - 对外字段：`currentContent`、`lastFloatingFrameTopLeft`、`lastYesButtonFrameTopLeft`、`lastNoButtonFrameTopLeft`（`AppDelegate.writeState` 写入 `HelperStateSnapshot`，集成/压力脚本会读取并点击按钮坐标）。
- `PanelHelper/Sources/PanelHelperCore/ConfirmPrompt.swift`
  - `ConfirmPromptContent`：`question`（当前固定“是否跳转到最近访问的路径？”）、`targetPath`、`targetFolderName`、`targets`、`statusText`、`canConfirm`、`canDismiss`、`isNavigating`、`panelFrameTopLeft`。
  - `ConfirmPromptBuilder.make(...)` 产生正常/空目录/当前目录/失败/跳转中状态。
- `PanelHelper/Sources/PanelHelperCore/FloatingLayout.swift`
  - `defaultSize = CGSize(width: 380, height: 84)`；`place(...)` 负责面板下方/上方放置与水平夹取。
  - 测试 `testLayoutBelow`、`testLayoutAbove`、`testLayoutClamp`、`testLayoutMultiScreen` 含基于 380×84 的坐标断言。
- `PanelHelper/Sources/PanelHelper/AppDelegate.swift`：`writeState` 中 `promptQuestion: prompt.question`；创建 `FloatingPanelController`，确认/拒绝/选行回调保持不变。

## 4. 视觉规范（AppKit 逻辑像素）

### 4.1 面板与材质

- 单窗口尺寸：**392 × 104**（`FloatingLayout.defaultSize` 更新）。
- 圆角：**16pt 连续圆角**。
- 材质：`NSVisualEffectView`，`material = .popover`，`blendingMode = .behindWindow`，`state = .active`；`layer.cornerCurve = .continuous`、`masksToBounds = true`。
- 描边：0.5pt `NSColor.separatorColor`（或等效白色 65% 内高光），保留 `panel.hasShadow = true`。
- 深色/浅色均使用系统语义色（`.labelColor`、`.secondaryLabelColor`、`.controlAccentColor`、`.systemOrange`、`.systemRed`），不硬编码浅色背景/纯黑文字。

### 4.2 单窗口布局（392×104）

以内容视图坐标（左上为 (0,0)，实现时 AppKit 翻转坐标）：

| 元素 | 位置/尺寸 | 样式 |
|---|---|---|
| 内容内边距 | 左/右 14，上 14，下 12 | — |
| 文件夹图标块 | (14, 14) 36×36，圆角 10 | `systemYellow`→`systemOrange` 渐变，`folder.fill` 图标 20×20，深棕色 `#5B3500`，内高光 + 轻阴影 |
| 标题 | x=61（14+36+11），y=14，宽 317，高约 19 | 14pt `.semibold`，`labelColor`，单行尾部截断 |
| 路径 | x=61，y=35，宽 317，高约 16 | 11pt 等宽系统字体，`secondaryLabelColor`，`.byTruncatingMiddle`；文本用 `NSString.abbreviatingWithTildeInPath` 转 `~`；`toolTip` 为完整绝对路径 |
| 分隔线 | x=14，y=63，宽 364，高 0.5pt | `separatorColor` 50% 或等效 |
| 左侧状态/元信息 | x=14，y=75，高 16 | 见 §5；正常单窗口：时钟图标 12pt + “最近访问”，11pt `.medium`，`secondaryLabelColor` |
| 主按钮“跳转” | 右对齐，宽约 64，高 28，右边距 14，y=71 | 强调色实心胶囊，圆角 14，白色 12pt `.semibold`，右侧 12pt `arrow.right` 图标；悬停加深；禁用为中性底 + `secondaryLabelColor` |
| 次按钮“不跳转” | 主按钮左侧间距 6，高 28，水平内边距 12 | 透明底/`labelColor` 4.5% 底胶囊，圆角 14，12pt `.semibold`，`labelColor` 85%；悬停加深；禁用降低透明度 |

标题文本：

- 优先：`跳转到「\(targetFolderName)」？`
- `targetFolderName` 为空时回退：`跳转到这个文件夹？`
- 空目录/当前目录/失败/跳转中仍保留同一标题（目标仍是当前选中的文件夹）。

路径文本：

- 单窗口正常/状态/跳转中均显示缩写路径；正常状态 tooltip 完整路径。
- 长度超出时中间截断（保留开头 `~/` 与结尾目录名）。

### 4.3 多窗口布局（宽度 392，高度动态）

标题：`跳转到哪个文件夹？`
副标题：`Finder 打开了 \(targets.count) 个窗口`（11pt 等宽/常规，`secondaryLabelColor`）；右侧数量胶囊 `N`（强调色 10% 底、强调色文字、圆角 999）。

列表：

- 头部：图标块 30×30 圆角 8，标题 14pt semibold，副标题 11pt，数量胶囊。
- 列表容器：左右 14，上 10；圆角 11；背景 `labelColor` 3.5%；1px `separatorColor` 描边；内边距 4；行间距 2。
- 行高 **40pt**（`TargetRowView.rowHeight = 40`），最多可见 5 行；超出滚动（`NSScrollView`，overlay scroller）。
- 行内容：
  - 文件夹图标 24×24 圆角 6；选中行强调色实心底 + 白色 `folder.fill`；未选中行 `quaternaryLabelColor` 底 + `secondaryLabelColor` 图标。
  - 名称 12pt `.semibold`，`labelColor`，尾部截断；路径 11pt 等宽，`secondaryLabelColor`，`.byTruncatingMiddle`，`~` 缩写，tooltip 完整路径。
  - 选中行：强调色 10% 背景 + 内侧 1pt 强调色 34% 描边；右侧 18×18 强调色实心圆 + 白色 `checkmark`。
  - 非选中行徽章：`当前目录`（橙色 14% 底 + 橙色文字）、`空目录`（同上），11pt `.medium` 胶囊；无徽章时不占位。
- 高度公式（`FloatingLayout.multiSize(targetCount:maxVisibleRows:)`）：
  - `visibleRows = min(targetCount, 5)`
  - `listHeight = 8 + visibleRows * 40 + max(0, visibleRows - 1) * 2`
  - `height = 14 (top) + 32 (header) + 10 (gap) + listHeight + 12 (gap) + 10 (divider/padding) + 28 (footer) + 12 (bottom)`
  - 3 行示例：14+32+10+(8+120+4)+12+10+28+12 = **250**。
- 底部：分隔线 + 左侧元信息 `已选中「<folderName>」`（11pt `secondaryLabelColor`）；右侧“不跳转 / 跳转”按钮，样式同 §4.2。

### 4.4 状态样式

| 状态 | 左侧状态行 | 主按钮“跳转” | 次按钮 |
|---|---|---|---|
| 单窗口正常 | 时钟图标 + `最近访问`（muted） | 可用 | `不跳转` 可用 |
| 多窗口正常 | `已选中「<folder>」`（muted） | 可用 | `不跳转` 可用 |
| 所选为空目录 | `exclamationmark.circle.fill` + `目录为空，暂不支持跳转`（橙色，`systemOrange`），11pt | 禁用 | `关闭` 可用 |
| 已在该目录 | 同上图标 + `当前已在目标目录`（橙色） | 禁用 | `关闭` 可用 |
| 跳转中 | 12pt spinner + `跳转中…`（强调色） | 禁用 | `不跳转` 禁用 |
| 失败（`lastFailureMessage`） | `exclamationmark.circle.fill` + 失败文案（红色，`systemRed`） | 禁用 | `关闭` 可用 |

- 状态行在内容宽度不足时尾部截断，不挤压按钮；完整状态/失败文案继续写入 `statusText` 并可 tooltip。
- 颜色不是唯一信息：状态带图标与文案，按钮可用状态同步变化。
- 为区分失败（红）与空目录/当前目录（橙），在 `PanelHelperCore` 增加 `PromptStatusKind`（见 §7），由 `ConfirmPromptBuilder` 在生成状态时设置；`ConfirmPromptContent` 初始化参数增加默认值 `.none`，保持现有构造调用兼容。

### 4.5 文本与字号

- 标题 14pt semibold；多窗口副标题 11pt；路径 11pt 等宽；状态/元信息 11pt；行名称 12pt semibold；徽章 11pt；按钮 12pt semibold。
- 所有功能性文字不低于 11pt（与 HTML 设计稿一致），避免小字号在 2× 屏上不可读。
- 单行截断统一：标题/行名尾部截断；路径中间截断；不让长文本把操作按钮挤出 392pt 宽度。

### 4.6 动效与 hover

- 首次显示（隐藏→可见）：`alphaValue` 0→1，0.14s ease-out；不改变面板 frame，避免影响 `FloatingLayout` 坐标与测试。
- 内容切换（目标变化/状态变化）：直接更新文案，不做位移动画。
- 按钮/行 hover：0.12s 交叉淡入背景变化；鼠标按下可短暂加深/缩放（尊重“减弱动态效果”）。
- 遵循 `NSWorkspace.shared.accessibilityDisplayShouldReduceMotion`，开启时关闭淡入。

## 5. 文案与行为

- 单窗口标题：`跳转到「<folderName>」？`
- 多窗口标题：`跳转到哪个文件夹？`；副标题：`Finder 打开了 N 个窗口`
- 按钮：`跳转`、`不跳转`、`关闭`（不可确认时）
- 正常单窗口元信息：`最近访问`；多窗口：`已选中「<folderName>」`
- 保持现有 `ConfirmPromptBuilder` 的状态文案（`跳转中…`、`目录为空，暂不支持跳转`、`当前已在目标目录`、失败文案）不变。
- 保留 `ConfirmPromptContent.question` 现有常量作为兼容/回退；新增计算属性 `displayTitle` 返回上述标题；`AppDelegate.writeState` 的 `promptQuestion` 改为 `prompt.displayTitle`。同步更新 `PanelHelper/scripts/run-simple-confirm-integration.py` 中对 `promptQuestion` 的断言（按目标路径最后一级目录名推导期望标题）。
- 行为语义完全不变：点击“跳转/不跳转/关闭”和行选择仍分别调用原有 `onConfirm`/`onDecline`/`onSelectTarget`；不新增键盘监听；不改变 dismiss 记忆与单次跳转逻辑。

## 6. 可访问性

- 图标块与纯装饰图标 `accessibilityHidden = true`。
- 整个浮窗/标题/路径提供组合 `accessibilityLabel`，例如：“跳转到 build，路径 ~/Documents/…/hop/PanelHelper/build”。
- 按钮保持 `NSButton` 语义及标题“跳转”“不跳转”“关闭”，禁用通过 `isEnabled` 表达。
- 多窗口行视图设置 `accessibilityRole = .button`、`accessibilityLabel = "<名称>，<路径>，已选中/当前目录/空目录"`，选中行加 `.selected` trait。
- 状态行文本随状态更新，供 VoiceOver 读取；不完全依赖颜色。

## 7. 架构与实现决策

1. **继续使用 AppKit 自定义视图，不引入 SwiftUI 托管**
   - 原因：当前 `FloatingPanel` 不能成为 key window，按钮必须首击生效（`FirstMouseButton.acceptsFirstMouse`）；SwiftUI 在非 key 面板中的首击行为不可靠，且现有集成/压力脚本依赖暴露的按钮/浮窗 frame。AppKit 自定义视图可精确控制圆角、材质、hover、frame 与无障碍角色。
   - 实现：`FloatingPanelController.swift` 内新增/重写轻量视图类：
     - `PillButton: NSButton`（或 `FloatingPillButton`）：自定义 layer 背景/圆角/文字/图标，`acceptsFirstMouse = true`，支持 hover（`NSTrackingArea`）、禁用态、tooltip。
     - `IconTileView`：渐变文件夹图标块（36/30/24 尺寸变体）。
     - `TargetRowView`：重写为 40pt 行，选中背景/描边/勾选/徽章，hover；提供点击回调。
     - `FloatingPanelController` 统一负责 392pt 宽度、单/多窗口布局、状态行、按钮文案与状态映射。
   - 保持面板 `hasShadow = true`，删除旧固定 frame 常量，改为基于常量的布局函数，避免魔法数字分散。
2. **Core 增加纯逻辑字段（可单测）**
   - `ConfirmPromptContent` 新增：
     - `public var displayTitle: String`
     - `public var statusKind: PromptStatusKind`（`none` / `warning` / `error` / `progress`），由 `ConfirmPromptBuilder` 设置：正常/多窗口 `.none`，空目录/已在该目录 `.warning`，失败 `.error`，跳转中 `.progress`。
   - `init` 中 `statusKind` 带默认值 `.none`，避免破坏现有测试构造；所有 `ConfirmPromptBuilder` 分支显式传入。
   - 新增纯函数 `FloatingLayout.multiSize(targetCount:maxVisibleRows:)`，以及更新 `defaultSize` 为 392×104；`place(...)` 算法逻辑不变。
   - 路径缩写使用 `NSString.abbreviatingWithTildeInPath`（AppKit 侧），不改变 Core 的 `targetPath`（仍为绝对路径，保持快照/点击/导航逻辑）。
3. **保留并更新诊断/脚本契约**
   - `lastFloatingFrameTopLeft`、`lastYesButtonFrameTopLeft`、`lastNoButtonFrameTopLeft` 仍按实际控件 frame 暴露（yes=跳转按钮，no=次按钮/关闭按钮）。
   - `StateSnapshot.promptQuestion` 反映新 `displayTitle`；`promptTargetPath`、`promptTargetPaths`、`promptCanConfirm` 等字段不变。
   - `FloatingLayout.defaultSize` 变化带来的坐标测试更新：`testLayoutBelow`、`testLayoutAbove`、`testLayoutClamp`、`testLayoutMultiScreen`（优先用 `FloatingLayout.defaultSize` 推导断言，减少再次写死坐标）。
4. **不新增运行时依赖、不修改 Info.plist / 签名 / 更新链路。**

## 8. 测试与验收

### 自动化（PanelHelperCoreTests）

- 现有 `testLayoutBelow` / `testLayoutAbove` / `testLayoutClamp` / `testLayoutMultiScreen` 更新到 392×104 与新居中/夹取/翻转坐标。
- 新增布局测试：`FloatingLayout.multiSize(targetCount: 2/3/5/6)` 的宽度、可见行上限与高度公式。
- `ConfirmPromptContent.displayTitle`：单目标有名称/空名称回退、多目标标题；`ConfirmPromptBuilder` 各状态 `statusKind` 断言（正常/空目录/当前目录/失败/跳转中）。
- 现有 `testConfirmPrompt`、`testStateSnapshotP3`、`testStateSnapshot` 等按新字段/新 `promptQuestion` 更新，保证全部通过。

### 构建与手动验收

1. `swift build --package-path PanelHelper --product PanelHelper`；`./PanelHelper/scripts/build.sh`。
2. 用临时设置目录与未提交调试注入（验证后还原）启动 App，在 TextEdit 文件面板上检查并截图：
   - 单窗口正常（含长路径截断与 tooltip）；
   - 多窗口 2/3/6 个 Finder 窗口（滚动与列表高度）；
   - 空目录、当前已在目标目录、失败（红色状态）、跳转中；
   - 浅色/深色外观。
3. 点击“跳转”“不跳转/关闭”、点击多窗口行选择，确认首击生效、不激活轻跳、回调与原有行为一致；确认 `StateSnapshot` 的 `floatingFrameTopLeft`/`yesButtonFrameTopLeft`/`noButtonFrameTopLeft`/`promptQuestion` 与界面一致。
4. 如本机辅助功能权限可用，运行 `PanelHelper/scripts/run-simple-confirm-integration.py` 验证点击坐标与既有流程无回归；否则在验收记录中注明未运行原因。

## 9. 风险与取舍

- **自定义 NSButton 绘制**：需要同时处理深色/浅色、禁用、hover、VoiceOver；用系统语义色与明确 font/height 常量降低偏差；若自定义绘制复杂，可用 `NSButton` + `layer` 背景而非完全重写 cell。
- **按钮坐标脚本**：`yesButtonFrameTopLeft`/`noButtonFrameTopLeft` 变为新按钮 frame，旧集成脚本仍通过状态快照坐标点击，不依赖硬编码屏幕坐标；`promptQuestion` 断言需同步更新。
- **性能**：浮窗每次更新重建/更新少量视图；多窗口行仅 1–6 行，无需虚拟化；保持现有 5 行上限与滚动。
- **不引入键盘操作**是有意取舍：确保浮窗不抢文件面板输入焦点；后续若需键盘支持，应单独设计为显式可配置项。
- **设计稿与 AppKit 渲染差异**：HTML 用于确定层级/尺寸/配色方向；实现以 AppKit 语义色与系统字体的实际渲染为准，保证对比度与 11pt 最小字号。

## 10. 明确由实现者决定的小细节

- `PillButton` 内部用 layer + `NSButton` 绘制还是自定义 `NSControl`（只要保留首击、无障碍、hover/禁用状态与 frame 暴露即可）。
- 状态行图标的具体 SF Symbol 名称（要求视觉含义与设计稿一致，如 `clock`、`exclamationmark.circle.fill`、`arrow.right`、`checkmark`）。
- 多窗口列表 `NSScrollView` 的滚动条样式细节（保持 overlay、自动隐藏）。
- 是否需要为旧 `FloatingPanelController` 视图类保留兼容别名；只要求 `AppDelegate` 与快照字段契约不变。

## 11. 范围外

- 权限页、更新页、关于页等其他设置 UI（已完成 v0.5.0 重做）。
- 应用图标、菜单栏图标、文件面板视觉。
- 任何更新/签名/发布流程。
- 其他仓库或 sibling plan。
