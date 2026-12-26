# PanelHelper

`PanelHelper` 是 **轻跳 Hop** 的 macOS 主程序包（Swift Package）。完整介绍、安装与使用说明见仓库根目录的 [README.md](../README.md)。

## 组成

- `Sources/PanelHelper/` — 菜单栏 App 可执行文件（AppKit + SwiftUI，`LSUIElement`，不占 Dock、不抢焦点；含设置窗口）
- `Sources/PanelHelperCore/` — 纯逻辑核心：面板检测（`PanelDetector`）、Finder 目录解析（`FolderSourceResolver`）、浮窗内容（`ConfirmPrompt`）、导航协调（`NavigationCoordinator`）、授权状态（`AccessibilityStatus`）、更新检查（`UpdateChecking`）、设置/日志/状态快照
- `Tests/PanelHelperCoreTests/` — 核心单元测试（34 项）
- `Resources/AppIcon.icns`、`design/` — 图标资源与设计稿
- `scripts/` — 构建脚本、端到端集成脚本与其辅助 Swift 工具

`PanelHelperCore` 通过路径依赖引用同仓库的 `../PanelProbe`（`PanelProbeCore` 产品）。

## 构建

```bash
./scripts/build.sh
open build/轻跳.app
```

默认输出 ad-hoc 签名的开发版。设置 `PANEL_HELPER_SIGN_IDENTITY` / `PANEL_HELPER_NOTARY_PROFILE` / `PANEL_HELPER_ENTITLEMENTS` 可启用 Developer ID 签名与公证。

## 测试

```bash
swift run --package-path . PanelHelperCoreTests
```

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
