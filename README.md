<p align="center">
  <img src="docs/images/icon.png" width="128" height="128" alt="轻跳 Hop 图标">
</p>

<h1 align="center">轻跳 Hop</h1>

<p align="center">在 macOS 原生文件选择面板里，一键跳到 Finder 最近访问的文件夹。</p>

<p align="center">
  <a href="https://github.com/liuzhon4/hop/releases/latest"><img src="https://img.shields.io/github/v/release/liuzhon4/hop?label=release" alt="Latest release"></a>
  <a href="https://github.com/liuzhon4/hop/actions/workflows/ci.yml"><img src="https://github.com/liuzhon4/hop/actions/workflows/ci.yml/badge.svg?branch=main" alt="CI"></a>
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
- **不可跳转标注**：多个窗口时点选任一行即可切换目标；当前已在目标目录或空目录的条目会标注并禁用“是”，不会自动跳过你的选择。
- **每个面板只提示一次、最多跳一次**：同一面板不会重复跳转。
- **安全失败（fail-closed）**：Save 面板、自定义文件选择器、多面板、快照截断、无法匹配窗口或拿不到目录证据的面板一律不提示、不发按键；目标目录为空或没有 Finder 窗口时不提示跳转；当前已在目标目录时只提示“已在该目录”。
- **纯本地**：只用公开的 Accessibility / CoreGraphics API；不需要屏幕录制、输入监控、完全磁盘访问或 Apple Events；不联网、无遥测。

## 下载安装

### 从 Releases 下载

前往 **[Releases](https://github.com/liuzhon4/hop/releases/latest)** 下载 `Hop-*.zip`，解压后把 `轻跳.app` 拖到“应用程序”文件夹。

> 目前的发布包是 **ad-hoc 签名**的开发版（没有 Apple Developer ID，未公证）。首次打开请右键 `轻跳.app` → **打开**；如果仍被系统拦截，可在终端执行：
>
> ```bash
> xattr -dr com.apple.quarantine /Applications/轻跳.app
> ```

### 从源码构建

环境要求：macOS 14 及以上、Swift 6（Xcode 16 或对应的 Command Line Tools）。

```bash
./PanelHelper/scripts/build.sh
open PanelHelper/build/轻跳.app
```

首次启动（未授权时）会弹出一次权限引导，并打开 **系统设置 → 隐私与安全性**。

**macOS 27.3 及以上**：系统会在“System & App Protection Override（系统与 App 保护覆盖）”中询问“选取‘轻跳’可控制的 App”。

1. 点 **选取 App（Choose Apps）**（蓝色默认按钮），勾选 **Finder** 和你用来打开文件面板的 App（如 TextEdit、Chrome、Safari、Claude）。
2. **不要点“覆盖系统保护（Override System Protections）”**：那是“控制整台 Mac 和所有 App”的全局授权，系统会逐项要求确认读取所有数据、照片、网站浏览记录、监控输入等；轻跳用不到这些权限，也不会申请。

轻跳在 macOS 27.3 上只按 App 申请辅助功能权限（`AXIsProcessTrustedWithOptions` + `kAXTrustedCheckOptionTargetBundleIdentifier`）：读取 Finder 窗口路径，并在你授权的 App 中识别打开面板、发送跳转按键。之后如果在别的 App 里用轻跳而该 App 尚未授权，点击菜单栏图标 → **辅助功能权限：未授权（点击授权）**，在系统设置里把它加入“选取 App”列表即可。

**较早的 macOS**：到 **系统设置 → 隐私与安全性 → 辅助功能** 勾选 `轻跳`。授权后如未生效，从菜单栏退出再打开一次。未授权时不会检测面板、不会显示浮窗、不会发送任何按键。

## 使用

1. 在 Finder 里打开你要上传/打开文件所在的文件夹（可开多个窗口，最后活动的窗口/标签页默认选中）。
2. 在目标 App 中打开原生文件选择面板（如 TextEdit `⌘O`、Chrome/Safari 的上传按钮）。
3. 浮窗列出所有 Finder 窗口当前目录；只有一个窗口时直接显示该路径。选择目标后点击 **是** 或 **否**。
4. 想换目录：保持面板打开，切到 Finder 浏览到新文件夹，再切回面板；提示路径会自动更新，点 **是** 即可。

菜单栏图标仅保留两个入口：**辅助功能权限** 与 **退出 轻跳**。

## 支持范围

- **已实测**：TextEdit、Chrome、Safari、Claude、Kimi（Electron，由系统 `Open and Save Panel Service` 后台渲染，但宿主 AX 暴露标准面板代理）。
- **结构识别条件**：唯一 `AXWindow`/`AXSheet` 且 identifier = `open-panel`；包含原生 Cancel/Open（或中文“取消/打开”）按钮对；`ListView` 文件行 `AXURL` 可证明目录一致；无选中行；AX 面板 frame 与目标 App 的 `CGWindow` 唯一匹配；前台 PID/bundle 与 token 一致。
- **不提示/不跳转**：Save 面板、自定义文件选择器、多面板/截断快照、无法匹配窗口或无目录证据的面板；空目录；无 Finder 窗口。当前已在目标目录或空目录时仅显示状态且不可确认。

## 权限与隐私

- 仅申请 **辅助功能（Accessibility）** 权限；macOS 27.3 及以上按 App 授权（Finder + 你选定的 App），不申请屏幕录制、输入监控、完全磁盘访问或 Apple Events。
- 无网络代码、无遥测、无自动更新。
- 只有在你点击 **是** 之后才发送导航按键（`⌘⇧G` → 写入路径 → `Return`）。
- 日志中的路径默认脱敏（只保留最后一级目录名）；详细路径默认不记录。
- 详见 [docs/PRIVACY.md](docs/PRIVACY.md)。

## 已知限制

- 每个 Finder 窗口只解析**当前激活标签页**的目录；同一窗口内未激活的标签页不会单独列出（Accessibility 不暴露其完整路径，模拟切换标签会改动 Finder 状态，因此不做）。
- 最近使用、AirDrop、标签、搜索结果等无法解析出单一目录的 Finder 窗口会被跳过；全部无法解析时按“无 Finder 窗口”处理。
- 仅在 macOS 27.3（Build 26C62）arm64 上实测；最低支持 macOS 14。
- macOS 27.3 的“覆盖系统保护”确认页会列出读取所有数据、照片、网站浏览记录、监控输入等 5 项全局风险。这是系统对“控制整台 Mac 和所有 App”的统一警告，不是轻跳申请的权限；按上文选择“选取 App”即可，无需覆盖系统保护。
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
# PanelHelper 核心测试（29 项）
swift run --package-path PanelHelper PanelHelperCoreTests

# PanelProbe 核心测试（159 项）：先构建测试所需的 axprobe
swift build --package-path PanelProbe --product axprobe
swift run --package-path PanelProbe PanelProbeCoreTests
```

> 单元测试是纯逻辑测试，不会触碰真实 UI。端到端集成测试（`PanelHelper/scripts/run-simple-confirm-integration.py` 等）会启动真实 App、打开 TextEdit / Chrome / Safari 面板，需要辅助功能权限，跑之前请先阅读脚本头部注释。

## 参与贡献

欢迎提 Issue 和 PR，请先阅读 [CONTRIBUTING.md](CONTRIBUTING.md)。安全相关问题请按 [SECURITY.md](SECURITY.md) 私下报告。

## 许可证

[MIT](LICENSE) © 2026 liuzhon4
