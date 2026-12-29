# 更新日志

**轻跳 Hop** 的所有重要变更都记录在此文件中。

格式参考 [Keep a Changelog](https://keepachangelog.com/zh-CN/1.1.0/)，
版本号遵循 [语义化版本](https://semver.org/lang/zh-CN/)。

## [0.5.4] - 2026-12-29

### 变更

- 更新说明改为原生结构化排版：标题、正文、无序/有序列表、粗体、行内代码、引用、分隔线与代码块不再以 Markdown 原文显示；支持本仓库 HTTPS 链接，其他链接不打开；自动更新提醒弹窗改用纯文本摘要。

## [0.5.3] - 2026-12-29

### 变更

- 支持跳转到存在但为空的目录：浮窗显示“目录为空，仍可跳转”并允许确认，手动导航与自动定位策略同步放行；目录不存在、无法列出内容、当前目录、权限与单次跳转限制仍按原规则拦截。

## [0.5.2] - 2026-12-27

### 修复

- 修复浮窗主按钮“跳转 →”的文字与箭头被分开定位、间距过大且箭头靠边的问题：设置 `imageHugsTitle = true`，让标题与箭头作为整体居中。

## [0.5.1] - 2026-12-26

### 变更

- 浮窗确认界面重做（方案 A“精致双行卡片”）：392pt 宽双行卡片，文件夹名标题、`~` 缩写路径与完整路径 tooltip、状态行（最近访问 / 警告 / 失败 / 跳转中）与主次胶囊按钮（`跳转` / `不跳转` / `关闭`）；多窗口改为 40pt 列表（选中高亮与勾选、`当前目录`/`空目录` 徽章、最多 5 行滚动）；保留非激活首击与 `StateSnapshot` 按钮 frame 契约，`promptQuestion` 改为显示标题。

## [0.5.0] - 2026-12-26

### 新增

- 应用内更新：在 设置 → 更新 点击“下载并安装更新”后，从 GitHub Releases 下载 `Hop-<version>.zip` 与 `.sig`，校验 SHA-256、Ed25519 签名、归档路径安全、版本/架构与代码签名，再由本地更新助手原子替换（失败自动回滚）、清除隔离属性并重启；自动检查只获取版本元数据，不自动下载或安装。
- 自签名发布证书 `Hop Release Signing`：同一证书签名的版本之间更新后 macOS 仍视为同一 App（DR 证书叶哈希跨版本不变），预期保留辅助功能授权；新增 `PANEL_HELPER_RELEASE_SIGN=1` 发布门禁（非 ad-hoc 身份、DR 含 `certificate leaf`、`HopUpdatePublicKey` 非空）与 `sign-update.sh` 更新包签名工具。
- 设置界面重做：780×600 固定窗口与 196 pt 侧边栏（权限与模式 / 更新 / 关于）；权限页含 Hero 状态卡、2×2 状态瓦片、授权模式对比卡（可折叠详细说明）与首次使用步骤条；更新页含版本 Hero、可用更新卡、下载/校验/安装进度、失败横幅（含在 Finder 中显示）、自动检查、成功横幅与签名/隐私说明；关于页重排。
- 启动展示策略：`LaunchPresentationPolicy` 统一决定首次配置引导（优先）或更新成功横幅；`lastUpdatedToVersion` 仅在本次启动内存中播种并立即清空磁盘值。
- 开发测试工具：`UpdateHarness` CLI（不进入 App 包）与 `run-update-e2e.sh` 端到端更新安装验证。
- `HelperSettings` 新增 `lastUpdatedToVersion`。

### 变更

- 更新检查只请求 GitHub Releases API 元数据；下载与安装永远由用户点击触发；网络访问仅限 `github.com` / `*.githubusercontent.com`（含重定向白名单）。
- 设置窗口菜单语义：`设置…` 保持当前栏，`辅助功能权限` 强制回到权限页，`检查更新…` 打开更新页并仅在允许时触发检查；窗口最小化时暂停状态轮询。
- 文档更新：README / README.en / PRIVACY / ARCHITECTURE / RELEASING / PanelHelper README 说明应用内更新、自签名证书、更新签名工具、测试数量（44 项）与 v0.5.0 一次性手动安装过渡。

### 修复

- 设置窗口自动展示不再使用已弃用的 `NSApp.activate(ignoringOtherApps:)`；下载/检查错误文案覆盖新的更新元数据与安装错误类型。

## [0.4.0] - 2026-12-26

### 新增

- 设置窗口（状态栏“设置…”）：三栏“权限与模式 / 更新 / 关于”，展示当前授权状态（全局覆盖 / 仅所选 App / 未授权、Finder、最近使用的 App、按键发送能力）。
- 首次使用配置引导：分步说明 macOS 27.3 的两种授权模式（覆盖系统保护 / 选取 App）与旧版 macOS 步骤；未授权首次启动和版本更新后自动打开。
- 更新提示：启动后与每 24 小时检查 GitHub Releases（可关闭；只提示并打开 release 页面，由用户手动下载，不自动下载或安装）；设置窗口展示 release notes，可跳过版本。
- `HelperSettings` 新增 `autoCheckUpdates`、`lastUpdateCheckAt`、`skippedUpdateVersion`、`notifiedUpdateVersion`、`lastLaunchedVersion`。

### 变更

- macOS 27.3+ 改为按 App 申请辅助功能权限：向 `AXIsProcessTrustedWithOptions` 传入 `kAXTrustedCheckOptionTargetBundleIdentifier`（Finder、当前 App 与正在运行的常用 App），不再发起“控制所有 App”的全局请求；权限状态采集新增全局覆盖探测（`AccessibilityStatus`）并与按 App 校验分开显示。
- 权限状态检查与导航授权改为按目标 App 查询；前台 App 变化时刷新状态栏权限状态，`NavigationCoordinator` 按面板 App 的 bundle ID 校验权限。
- 首次引导由 `NSAlert` 改为设置窗口内引导，菜单栏授权说明同时如实说明两种模式；README / README.en / PRIVACY 更新授权步骤、更新检查与隐私说明。
- 移除 GitHub Actions CI（`.github/workflows/ci.yml`）与 README CI 徽章；发布前改为本地运行测试（见 `docs/RELEASING.md`）。

## [0.3.0] - 2026-12-25

### 新增

- 多 Finder 窗口选择：浮窗会列出所有打开中的 Finder 窗口当前目录（最后活动的窗口默认选中，重复路径合并）；单窗口时保持原有紧凑显示。
- 点击列表行可切换跳转目标且不激活 轻跳；当前已在目标目录或空目录的条目会标注并禁用“是”。
- 状态快照新增 `promptTargetPaths` 字段。

### 变更

- 点“否”按当前候选目录集合记忆：集合不变保持隐藏，Finder 导航到新目录或窗口列表变化后重新提示。

### 修复

- 使用 `realpath` 规范化 Finder 路径栏中的目录链，修复 `/tmp` 等符号链接路径下窗口无法解析的问题；最多解析 16 个 Finder 窗口。

## [0.2.0] - 2026-12-24

首个公开开源版本。

### 新增

- 菜单栏小助手（`LSUIElement`，不占 Dock、不抢焦点）：检测任意 App 暴露的标准 macOS 原生打开面板，无需硬编码 App 白名单。
- 浮窗确认提示——“是否跳转到最近访问的路径？”——显示 Finder 最后活动窗口/标签页所在的目录。
- 确认流程：点 **是** 将打开面板跳到该目录，不选中文件、不点击“打开/上传”；点 **否** 只关闭本次提示。
- 面板开着时切到 Finder 换目录再切回来，提示路径自动更新；此前点过“否”时，若目标路径变化会重新提示。
- 每个面板使用 generation token，最多跳转一次；每次新的面板都会重新提示。
- 面板识别 fail-closed：Save 面板、自定义文件选择器、多面板、截断快照、无法匹配窗口或无目录证据的面板一律忽略，不提示、不发按键。
- 有界 Accessibility 读取、CGWindow 窗口匹配、前往文件夹导航核心、Return 租约、generation token 账本、跨进程锁与 0700 safety store（`PanelProbeCore`）。
- 夹具宿主 `PanelHost`（`none` / `sheet` / `window` 模式）与探针 CLI `axprobe`（`snapshot`、`detect`、`inspect-panel`、`panelhost-experiment`）。
- 构建脚本产出 ad-hoc 签名的 `轻跳.app`；GitHub Releases 提供预构建 zip。
- 开源项目文件：中英文 README、架构/隐私/发布/安全文档、贡献指南、Issue 模板、CI 工作流。

### 变更

- 整理为独立仓库：`PanelHelper/`（App 包）与 `PanelProbe/`（核心库 + 探针包）。
- Bundle ID 改为 `com.liuzhon4.hop`；PanelHost 夹具为 `com.liuzhon4.hop.panelhost`。
- 设置与共享目录状态存放于 `~/Library/Application Support/com.liuzhon4.hop/`；safety store 位于 `~/.hop/safety-store`。
- 集成脚本改为从仓库根目录推导路径，不再硬编码本机路径；辅助 Swift 源文件内置于 `PanelHelper/scripts/`。

### 已知限制

- 需要 macOS 14+；仅在 macOS 27.3（Build 26C62）arm64 上实测。
- 发布包为 ad-hoc 签名（未公证），首次打开需手动允许。
- 仅支持暴露标准原生 `open-panel` 结构的 App，其余面板 fail-closed。
