# 空目录跳转支持实施计划

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 允许用户跳转到存在但为空的 Finder 目录，同时保留目录缺失、当前目录、权限与 token 的既有安全拦截。

**Architecture:** 保留 `FolderCheckResult.empty` 作为信息状态；`ConfirmPromptBuilder` 将其映射为可确认的警告提示，`NavigationCoordinator` 与 `AutoLocatePolicy` 不再把它当阻断条件。点击时仍重新检查目录，缺失才拒绝。

**Tech Stack:** Swift 6 / AppKit / PanelHelperCore / PanelHelperCoreTests

**Spec:** `docs/superpowers/specs/2026-12-29-empty-folder-jump-design.md`

## Global Constraints

- 空目录提示统一为“目录为空，仍可跳转”；主按钮可用，`statusKind == .warning`。
- `.missing`、无权限、已在目标目录、已消费 token 的行为不变。
- 不新增设置项，不改变导航执行器、文件选择或 Finder 状态。
- 扩展现有测试函数，不新增测试框架或依赖。
- 不提交、不推送、不发布版本，除非用户另行要求。

## Review Focus

- 空目录允许确认与真正执行导航，而不是只修改按钮文案。
- 目录在提示后被删除时，点击仍应被 `.missing` 拦截。
- 当前目录本身为空时，仍只显示“当前已在目标目录”，不得重复跳转。
- 多窗口空目录徽章保留，选中空目录后主按钮可用。

---

### Task 1: 空目录提示与导航行为

**Files:**
- Modify: `PanelHelper/Sources/PanelHelperCore/ConfirmPrompt.swift`
- Modify: `PanelHelper/Sources/PanelHelperCore/NavigationCoordinator.swift`
- Modify: `PanelHelper/Sources/PanelHelperCore/AutoLocate.swift`
- Modify: `PanelHelper/Sources/PanelHelperCore/Models.swift`
- Test: `PanelHelper/Tests/PanelHelperCoreTests/main.swift`

**Interfaces:**
- Consumes: 现有 `ConfirmTargetState.empty`、`FolderCheckResult.empty`、`NavigationCoordinator.handleLocateClick`、`AutoLocatePolicy.decide`、`FloatingContentBuilder.make`
- Produces: 空目录可确认/可执行；目录缺失仍阻断

- [ ] **Step 1: 修改测试，先证明旧行为失败**

更新 `testCoordinatorGuards`：空目录预期 `.completed`，executor 调用一次且目标为传入目录；缺失目录新增 `.blockedNoFolder` 断言。
更新 `testFloatingContent`：空目录预期“目录为空，仍可跳转”、`canLocate == true`、`canCopy == true`。
更新 `testAutoPolicy`：空目录预期 `.trigger`；空目录且当前目录已相同时预期 `.skipAlreadyAtTarget`。
更新 `testConfirmPrompt`：空目录预期可见、`canConfirm == true`、`canDismiss == true`、`statusKind == .warning`、文案“目录为空，仍可跳转”；多窗口空目录仍可确认。
保留 `FolderInspector.inspect` 空目录识别测试。

- [ ] **Step 2: 运行测试确认失败**

Run: `swift run --package-path PanelHelper PanelHelperCoreTests`
Expected: 上述新断言失败，证明测试能捕获旧拦截行为。

- [ ] **Step 3: 实现最小修改**

- `ConfirmPromptBuilder` 的 `.empty` 分支改为 `visible(status: "目录为空，仍可跳转", statusKind: .warning, canConfirm: true, canDismiss: true)`。
- `NavigationCoordinator` 的 `.empty` 与 `.ok` 均继续执行后续当前目录/token/导航检查；`.missing` 仍返回 `.blockedNoFolder`。
- `AutoLocatePolicy` 删除 `.empty` 阻断 guard，保留 `.missing` 与当前目录判断。
- `FloatingContentBuilder` 的空目录分支改为可定位且文案“目录为空，仍可跳转”。
- 删除不再可达的 `NavigationClickResult.blockedEmptyFolder` 及 AppDelegate 旧提示分支；`AutoLocateDecision.skipFolderEmpty` 暂保留用于旧统计兼容。
- `FolderInspector` 将目录列举失败按 `.missing` 处理，避免把不可读目录误当作可跳转的空目录。

- [ ] **Step 4: 运行测试确认通过**

Run: `swift run --package-path PanelHelper PanelHelperCoreTests`
Expected: 全部测试通过（当前基线为 44 项）。

---

### Task 2: 文档、脚本与验证

**Files:**
- Modify: `README.md`
- Modify: `README.en.md`
- Modify: `docs/ARCHITECTURE.md`
- Modify: `CHANGELOG.md`
- Modify: `PanelHelper/scripts/run-r2p1-integration.py`（仅空目录预期）

- [ ] **Step 1: 更新文档与脚本**

将“空目录不支持/不提示/不可确认”的描述改为“空目录可确认跳转；不存在、当前目录与无证据仍拦截”。旧集成脚本的空目录预期改为可定位与新文案。

- [ ] **Step 2: 运行完整验证**

Run:
```bash
swift run --package-path PanelHelper PanelHelperCoreTests
swift run --package-path PanelProbe PanelProbeCoreTests
PANEL_HELPER_SIGN_IDENTITY="Hop Release Signing" PANEL_HELPER_RELEASE_SIGN=1 ./PanelHelper/scripts/build.sh
```
Expected: PanelHelper 全部通过、PanelProbe 159 tests passed、签名构建成功且 DR 满足。

- [ ] **Step 3: 报告验证结果与未覆盖项**

说明单元测试和构建结果；如需真实 Finder/UI 验证，在辅助功能权限可用时再做，不以未运行集成脚本冒充通过。
