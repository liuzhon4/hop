# PanelProbe

`PanelProbe` 是 **轻跳 Hop** 的核心库与探针包（Swift Package）。产品介绍见仓库根目录的 [README.md](../README.md)。

## 安全边界

- `snapshot` 和 `detect` 只读取 Accessibility 数据，不发送键盘或鼠标事件。
- 分类器要求 `open-panel` 标识与原生 Cancel/Open 结构同时存在，保存面板和普通窗口不会通过。
- AX 遍历有深度和节点上限，并跳过文件列表容器；所有窗口共享节点预算，子元素逐个解码。
- 快照明确记录实际访问节点数与截断状态；截断快照不能通过分类。
- 实时导航只在用户确认、且 manifest 经授权后才会执行，受 `ReturnLease`、generation token ledger 与跨进程锁约束。

## 构建与测试

```bash
swift build --package-path . --product axprobe
swift run --package-path . PanelProbeCoreTests
./scripts/build.sh
```

当前 Command Line Tools 没有 XCTest/Swift Testing 模块，因此测试使用本地可执行断言测试器。`PanelProbeCoreTests` 中涉及 CLI 的测试会查找与测试可执行文件同目录的 `axprobe`，所以请先执行 `swift build --product axprobe`。

## 只读实测

```bash
./scripts/run-detection.sh panelhost window 30
./scripts/run-detection.sh panelhost sheet 30
./scripts/run-detection.sh panelhost none 30
```

结果写入仓库根目录的 `logs/panel-probe/`。每个 PanelHost 进程由脚本启动并仅按 PID 结束。

对已存在的目标进程：

```bash
./scripts/run-detection.sh existing TextEdit <pid> 30
```

## 主要接口

- `PanelHost --open-mode none|sheet|window --status-file <path> [--initial-directory <path>]`
- `axprobe snapshot --pid <pid> --output <path>`
- `axprobe detect --pid <pid> --iterations 30 --interval-ms 250 --output <path>`
- `axprobe inspect-panel --pid <pid> --status-file <path> --target-path <directory>`
- `axprobe panelhost-experiment --manifest <approved-manifest.json> --output <path>`

## 组成

- `Sources/PanelProbeCore/` — AX 读取、面板分类、目录证据、导航安全核心（manifest / authorization / ledger / lease / audit）
- `Sources/PanelHost/` — 测试用 PanelHost 夹具 App
- `Sources/axprobe/` — 只读探针与受约束实验 CLI
- `Tests/PanelProbeCoreTests/` — 核心单元测试（159 项）
- `fixtures/` — 端到端测试夹具（上传页、目标目录）
- `scripts/` — 构建脚本与只读检测脚本

## 安全存储与约束

产品 safety store 位于 `~/.hop/safety-store`（`0700`）；测试注入独立的临时 store。真实导航写入需要先通过 `ExperimentAuthorization` 校验，默认 `SystemNavigationDriver` 禁用所有 mutation；只有精确匹配的 PanelHost manifest 才能在受控实验路径内执行。详细设计见 [docs/ARCHITECTURE.md](../docs/ARCHITECTURE.md)。
