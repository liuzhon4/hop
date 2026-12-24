## What & why

<!-- 描述改了什么，以及为什么要改。 -->

## How tested

- [ ] `swift run --package-path PanelHelper PanelHelperCoreTests`
- [ ] `swift build --package-path PanelProbe --product axprobe && swift run --package-path PanelProbe PanelProbeCoreTests`
- [ ] 手动验证（请说明 macOS 版本、架构、使用的 App 面板）

## Safety checklist (only if touching detection / classification / navigation)

- [ ] fail-closed 保证未被削弱：唯一面板身份、目录证据、无选中行、无重试已消费 token
- [ ] 不会选中文件、不会点击“打开/上传”、不会切换前台 App
- [ ] 未增加新的系统权限要求
