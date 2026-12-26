# PanelHelper

`PanelHelper` 是 **轻跳 Hop** 的 macOS 主程序包（Swift Package）。完整介绍、安装与使用说明见仓库根目录的 [README.md](../README.md)。

## 组成

- `Sources/PanelHelper/` — 菜单栏 App 可执行文件（AppKit + SwiftUI，`LSUIElement`，不占 Dock、不抢焦点；含 780×600 侧边栏设置窗口：权限与模式 / 更新 / 关于）
- `Sources/PanelHelperCore/` — 纯逻辑核心：面板检测（`PanelDetector`）、Finder 目录解析（`FolderSourceResolver`）、浮窗内容（`ConfirmPrompt`）、导航协调（`NavigationCoordinator`）、授权状态（`AccessibilityStatus`）、更新检查（`UpdateChecking`）、更新校验（`UpdateVerification`）、下载（`UpdateDownloading`）、安装器（`UpdateInstaller`）、更新状态机与启动展示策略（`UpdateState`）、设置/日志/状态快照
- `Sources/UpdateHarness/` — 开发/测试用 CLI（仅校验与启动安装助手，不包含进 `轻跳.app`）
- `Tests/PanelHelperCoreTests/` — 核心单元测试（44 项）
- `Resources/AppIcon.icns`、`design/` — 图标资源与设计稿
- `scripts/` — 构建脚本、更新签名脚本（`sign-update.sh`）、更新安装 E2E（`run-update-e2e.sh`）、端到端集成脚本与其辅助 Swift 工具

`PanelHelperCore` 通过路径依赖引用同仓库的 `../PanelProbe`（`PanelProbeCore` 产品）。

## 构建

```bash
./scripts/build.sh
open build/轻跳.app
```

默认输出 ad-hoc 签名的开发版。发布构建使用自签名证书 `Hop Release Signing`，并开启发布门禁（要求非 ad-hoc 身份、DR 含 `certificate leaf`、`Info.plist` 含非空 `HopUpdatePublicKey`）：

```bash
PANEL_HELPER_SIGN_IDENTITY="Hop Release Signing" \
PANEL_HELPER_RELEASE_SIGN=1 \
./scripts/build.sh
```

设置 `PANEL_HELPER_SIGN_IDENTITY` / `PANEL_HELPER_NOTARY_PROFILE` / `PANEL_HELPER_ENTITLEMENTS` 也可用于 Developer ID 签名与公证。更新包签名工具见 `scripts/sign-update.sh`（私钥位于仓库外，详见 `docs/RELEASING.md`）。

## 测试

```bash
swift run --package-path . PanelHelperCoreTests
./scripts/run-update-e2e.sh
```

`run-update-e2e.sh` 在临时目录内构建新旧版本 App、生成临时 Ed25519 密钥签名、校验、通过 `UpdateHarness` 完成原子替换，并注入错误公钥/缺失签名验证失败回滚。`PanelProbeCore` 的 `AppSignature`（运行签名类型检测）也由核心测试覆盖。

端到端集成测试（会启动真实 App 并操作真实窗口，需要辅助功能权限）：

```bash
# 先构建 App 与探针
./scripts/build.sh
../PanelProbe/scripts/build.sh

# 确认浮窗 / Finder 路径动态同步 / TextEdit+Chrome+Safari+Claude / 首次权限引导
PANEL_HELPER_INTEGRATION_OUT="$PWD/../logs/panel-probe/simple-confirm-integration" \
python3 scripts/run-simple-confirm-integration.py
```

`run-r2p*.py` 为历史迭代的集成/压力脚本，保留作参考；输出统一写入仓库根目录的 `logs/`（已加入 `.gitignore`）。
