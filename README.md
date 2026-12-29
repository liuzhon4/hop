<p align="center">
  <img src="docs/images/icon.png" width="128" height="128" alt="轻跳 Hop 图标">
</p>

<h1 align="center">轻跳 Hop</h1>

<p align="center">在 macOS 原生文件选择面板里，一键跳到 Finder 最近访问的文件夹。</p>

<p align="center">
  <a href="https://github.com/liuzhon4/hop/releases/latest"><img src="https://img.shields.io/github/v/release/liuzhon4/hop?label=release" alt="Latest release"></a>
  <a href="https://github.com/liuzhon4/hop/releases"><img src="https://img.shields.io/github/downloads/liuzhon4/hop/total" alt="Downloads"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-black?logo=apple&logoColor=white" alt="macOS 14+">
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-blue.svg" alt="License: MIT"></a>
</p>

<p align="center">
  <strong>简体中文</strong> · <a href="README.en.md">English</a>
</p>

## 为什么会有轻跳

上传文件、⌘O 打开文件时，macOS 会弹出一个文件选择面板。它通常停在上次用过的目录，而你要找的文件往往就在刚才 Finder 里看的那个文件夹。于是你得在面板里一层层点回去。

**轻跳**是一个常驻菜单栏的小助手（不占 Dock、不抢焦点）。当支持的原生“打开”文件面板出现时，它会浮出一个小窗，只问一句：

> **是否跳转到最近访问的路径？**（列出所有 Finder 窗口当前所在的目录，默认选中最后活动的窗口/标签页）

- 选中目标后点 **是**：文件面板自动跳到该目录，不选中文件、不点击“打开/上传”、不改变前台 App。
- 点 **否**：只关闭本次提示，面板保持原样。

## 功能

- **一次点击**：把“在面板里翻目录”变成一次确认。
- **通用结构识别**：不维护 App 白名单，支持所有暴露标准 macOS 原生 `open-panel` 结构的 App。
- **跟随 Finder**：列出所有 Finder 窗口当前所在的目录（最后活动的窗口/标签页默认选中，重复路径自动合并）；上传面板开着时切到 Finder 换目录再切回来，提示会自动更新为新路径（之前点过“否”，目录列表变化后也会重新提示）。
- **不可跳转标注**：多个窗口时点选任一行即可切换目标；当前已在目标目录的条目会标注并禁用“跳转”，空目录会标注但仍可确认跳转，不会自动跳过你的选择。
- **每个面板只提示一次、最多跳一次**：同一面板不会重复跳转。
- **安全失败（fail-closed）**：Save 面板、自定义文件选择器、多面板、快照截断、无法匹配窗口或拿不到目录证据的面板一律不提示、不发按键；目标目录不存在或没有 Finder 窗口时不提示跳转；当前已在目标目录时只提示“已在该目录”。
- **设置窗口**：状态栏“设置…”打开 780×600 侧边栏设置窗口——权限与模式（两种授权方式说明、实时状态卡与首次配置步骤）、更新（应用内下载安装、进度、失败与成功提示）、关于；首次使用或版本变化后未授权时自动打开首次配置引导。菜单栏“设置…”保持当前栏，“辅助功能权限”直达权限与模式栏。
- **应用内更新**：启动后与每 24 小时检查一次 GitHub Releases（可在设置里关闭）；发现新版本后在“更新”栏点击“下载并安装更新”，轻跳会下载 `Hop-<version>.zip` 与 `.sig`，校验 SHA-256、Ed25519 签名、归档路径、版本/架构与代码签名后，由本地更新助手原子替换（失败自动回滚）并重启，无需浏览器或手动替换 App。自动检查只请求版本元数据，下载与安装永远只在你点击后发生。
- **自签名发布证书**：v0.5.0 起发布构建使用自签名代码签名证书（`Hop Release Signing`）。同一证书签名的版本之间更新后 macOS 仍视为同一 App（已在本机验证 DR 证书叶哈希跨版本不变），预期保留辅助功能授权；真实 TCC 授权留存仍需实机授予后确认。
- **本地运行、无遥测**：只用公开的 Accessibility / CoreGraphics API；不需要屏幕录制、输入监控、完全磁盘访问或 Apple Events。仅更新检查与更新下载访问 GitHub（`github.com` 与 `*.githubusercontent.com` 重定向），不发送账号或设备信息。

## 下载安装

### 从 Releases 下载

前往 **[Releases](https://github.com/liuzhon4/hop/releases/latest)** 下载 `Hop-*.zip`，解压后把 `轻跳.app` 拖到“应用程序”文件夹。

> **v0.5.0 一次性过渡**：从 v0.4.x（ad-hoc 签名）升级到 v0.5.0（自签名证书）需要手动下载安装一次，并重新完成一次首次授权。从 v0.5.0 起，在 **设置 → 更新** 点“下载并安装更新”即可自动完成，无需浏览器或手动替换；自签名版本之间的应用内更新预期保留辅助功能授权（DR 证书叶哈希不随版本变化）。
>
> 发布包由自签名证书 `Hop Release Signing` 签名（没有 Apple Developer ID，未公证）。首次打开请右键 `轻跳.app` → **打开**；如果仍被系统拦截，可在终端执行：
>
> ```bash
> xattr -dr com.apple.quarantine /Applications/轻跳.app
> ```
>
> 应用内更新在替换完成后会自动清除新版本的隔离属性。

### 从源码构建

环境要求：macOS 14 及以上、Swift 6（Xcode 16 或对应的 Command Line Tools）。

```bash
./PanelHelper/scripts/build.sh
open PanelHelper/build/轻跳.app
```

首次启动（未授权时）会自动打开 **轻跳设置** 窗口的“权限与模式”栏；点“打开系统设置”进入 **系统设置 → 隐私与安全性**。

**macOS 27.3 及以上**：系统会在“System & App Protection Override（系统与 App 保护覆盖）”中询问“选取‘轻跳’可控制的 App”。两种模式按需要选一种：

- **要所有 App 生效**：点 **覆盖系统保护（Override System Protections）** → 逐项点 5 个 OK → 点 **Allow System & App Protection Override**。之后所有 App 以及以后新装的 App 都会生效。这 5 项是系统对“控制整台 Mac 和所有 App”的统一风险说明，不是轻跳申请的权限；轻跳实际只读 Finder 窗口路径和前台 App 的打开面板，并且只在你点击“是”后发送跳转按键。
- **只要部分 App**：点 **选取 App（Choose Apps）** → 在“轻跳.app”列表里点“＋”→ 在打开的应用选择器右上角搜索并添加 Finder（选中 Finder.app）以及 TextEdit、Chrome、Safari 等 → 点 Done。只对勾选的 App 生效，新 App 需再次添加；按 App 授权不包含全局按键发送，跳转可能无法完成。

若没有自动弹出“Choose Apps for ‘轻跳.app’ to Control”，点系统设置列表左下角“＋”→ Recently Requested → 轻跳.app。配置后回到设置窗口点“重新检测”，顶部显示“已授权 · 所有 App”或“已授权 · 仅所选 App”即完成。轻跳在 macOS 27.3 上通过 `AXIsProcessTrustedWithOptions` + `kAXTrustedCheckOptionTargetBundleIdentifier` 按目标校验权限，不会主动请求“控制所有 App”。

**较早的 macOS**：到 **系统设置 → 隐私与安全性 → 辅助功能** 勾选 `轻跳`。授权后如未生效，从菜单栏退出再打开一次。未授权时不会检测面板、不会显示浮窗、不会发送任何按键。

## 使用

1. 在 Finder 里打开你要上传/打开文件所在的文件夹（可开多个窗口，最后活动的窗口/标签页默认选中）。
2. 在目标 App 中打开原生文件选择面板（如 TextEdit `⌘O`、Chrome/Safari 的上传按钮）。
3. 浮窗列出所有 Finder 窗口当前目录；只有一个窗口时直接显示该路径。选择目标后点击 **是** 或 **否**。
4. 想换目录：保持面板打开，切到 Finder 浏览到新文件夹，再切回面板；提示路径会自动更新，点 **是** 即可。

菜单栏图标提供四个入口：**辅助功能权限**、**设置…**、**检查更新…** 与 **退出 轻跳**。

## 支持范围

- **已实测**：TextEdit、Chrome、Safari、Claude、Kimi（Electron，由系统 `Open and Save Panel Service` 后台渲染，但宿主 AX 暴露标准面板代理）。
- **结构识别条件**：唯一 `AXWindow`/`AXSheet` 且 identifier = `open-panel`；包含原生 Cancel/Open（或中文“取消/打开”）按钮对；`ListView` 文件行 `AXURL` 可证明目录一致；无选中行；AX 面板 frame 与目标 App 的 `CGWindow` 唯一匹配；前台 PID/bundle 与 token 一致。
- **不提示/不跳转**：Save 面板、自定义文件选择器、多面板/截断快照、无法匹配窗口或无目录证据的面板；不存在的目录；无 Finder 窗口。空目录仍可确认跳转；当前已在目标目录时仅显示状态且不可重复确认。

## 权限与隐私

- 仅申请 **辅助功能（Accessibility）** 权限（macOS 27.3 及以上按目标 App 校验，也可由你在系统设置里选择全局覆盖），不申请屏幕录制、输入监控、完全磁盘访问或 Apple Events。
- 设置窗口只读取授权状态，不会触发系统授权弹窗；只有点击“打开系统设置”才会发起授权请求。
- 无遥测、无静默下载、无自动安装；自动检查只请求 GitHub Releases 元数据，只有你点击“下载并安装更新”才会下载更新包与签名文件并替换 App。仅访问 `github.com` / `*.githubusercontent.com`，不发送账号或设备信息。
- v0.5.0 起发布构建由自签名证书 `Hop Release Signing` 签名：自签名版本之间的应用内更新预期保留辅助功能授权（DR 证书叶哈希跨版本不变）；从旧 ad-hoc 版本（≤ 0.4.x）升级到 v0.5.0 需要重新完成一次授权（设置窗口会自动打开引导）。
- 只有在你点击 **是** 之后才发送导航按键（`⌘⇧G` → 写入路径 → `Return`）。
- 日志中的路径默认脱敏（只保留最后一级目录名）；详细路径默认不记录。
- 详见 [docs/PRIVACY.md](docs/PRIVACY.md)。

## 已知限制

- 每个 Finder 窗口只解析**当前激活标签页**的目录；同一窗口内未激活的标签页不会单独列出（Accessibility 不暴露其完整路径，模拟切换标签会改动 Finder 状态，因此不做）。
- 最近使用、AirDrop、标签、搜索结果等无法解析出单一目录的 Finder 窗口会被跳过；全部无法解析时按“无 Finder 窗口”处理。
- 仅在 macOS 27.3（Build 26C62）arm64 上实测；最低支持 macOS 14。
- 无 Apple Developer ID、未公证：首次安装仍需右键打开或手动清除隔离属性；自签名证书不受系统信任，但可保证更新后 TCC/辅助功能授权沿用。
- macOS 27.3 的“覆盖系统保护”确认页会列出读取所有数据、照片、网站浏览记录、监控输入等 5 项全局风险。这是系统对“控制整台 Mac 和所有 App”的统一警告，不是轻跳申请的权限；只在你想让轻跳对所有 App 生效时才需要选择它，否则用“选取 App”。
- 仅支持暴露标准原生 `open-panel` 结构的 App，其他形态的面板会安全失败（不提示）。
- 切到 Finder 时浮窗暂时隐藏，回到上传面板后显示同步后的最新路径；Finder 跨屏独立 Space、Stage Manager、全屏未单独验证。
- 从 Finder 切回后若极快（约 100ms 内）点击“是”，Safari 可能尚未准备好接收快捷键而 fail-closed 显示“定位未执行”；已消费的面板不重试，重开面板即可。
- Claude 的面板由系统 `Open and Save Panel Service` 后台渲染，依赖 AppKit 在宿主进程提供的标准 AX 代理；其他不提供宿主代理的进程外面板需另行评估。
- 精简 UI 已移除旧版的手动目录、共享文件来源、逐 App 自动模式、停用列表、统计、登录项、复制路径菜单；底层安全核心保留。

## 项目结构

```
hop/
├── PanelHelper/     # macOS App（Swift Package）：菜单栏助手、浮窗 UI、面板检测与导航协调
├── PanelProbe/      # 核心库 + 探针（Swift Package）：AX 读取、面板分类、导航安全核心、PanelHost / axprobe
├── docs/            # 架构、隐私、发布流程与 Release 说明
├── dist/            # 本地构建的发布产物（未纳入 Git）
├── CHANGELOG.md
├── CONTRIBUTING.md
├── SECURITY.md
└── LICENSE
```

更多细节见 [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)。

## 开发与测试

```bash
# PanelHelper 核心测试（44 项）
swift run --package-path PanelHelper PanelHelperCoreTests

# 更新安装端到端验证（临时目录内模拟下载/签名/校验/原子替换/失败回滚）
./PanelHelper/scripts/run-update-e2e.sh

# PanelProbe 核心测试（159 项）：先构建测试所需的 axprobe
swift build --package-path PanelProbe --product axprobe
swift run --package-path PanelProbe PanelProbeCoreTests
```

> 单元测试是纯逻辑测试，不会触碰真实 UI。端到端集成测试（`PanelHelper/scripts/run-simple-confirm-integration.py` 等）会启动真实 App、打开 TextEdit / Chrome / Safari 面板，需要辅助功能权限，跑之前请先阅读脚本头部注释。

## 参与贡献

欢迎提 Issue 和 PR，请先阅读 [CONTRIBUTING.md](CONTRIBUTING.md)。安全相关问题请按 [SECURITY.md](SECURITY.md) 私下报告。

## 许可证

[MIT](LICENSE) © 2026 liuzhon4
