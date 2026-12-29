# 空目录跳转支持设计

日期：2026-12-29
状态：用户已确认需要支持空目录跳转

## 意图

当前“目录为空”同时被浮窗和导航协调器拦截，导致用户无法在新建的空目录中定位文件。空目录本身可以安全作为 macOS“前往文件夹”的目标，因此将“空目录”从错误状态改为可确认状态。

## 决策

- 空目录存在且不在当前面板目录时，允许用户点击“跳转”。
- 浮窗状态文案改为“目录为空，仍可跳转”，保留橙色信息提示，主按钮可用；多窗口中的“空目录”徽章保留。
- `NavigationCoordinator` 在点击时再次检查目标目录；`.empty` 不再阻断，`.missing` 仍阻断。
- `AutoLocatePolicy` 与 `FloatingContentBuilder` 同步允许空目录，避免保留策略与主流程行为矛盾。
- 目录不存在、无权限、已在目标目录、面板 token 已消费/已解决的既有拦截不变。
- 不新增设置项，不自动打开新目录，不改变 Finder 或文件面板选中状态。

## 实现范围

修改 `ConfirmPrompt.swift`、`NavigationCoordinator.swift`、`AutoLocate.swift`、`Models.swift` 中对应分支；扩展现有单元测试；更新 README、README.en、ARCHITECTURE、CHANGELOG 及旧集成脚本中的空目录预期。历史设计文档与已发布 release notes 不改写。
