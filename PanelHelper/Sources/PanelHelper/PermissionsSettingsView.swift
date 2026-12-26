import AppKit
import PanelHelperCore
import SwiftUI

struct PermissionsSettingsView: View {
    @ObservedObject var model: SettingsViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("权限与模式")
                        .font(.title2.weight(.semibold))
                    Text("管理轻跳可以控制哪些 App")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                heroCard
                statusTiles
                if model.status.showsPostEventWarning {
                    postEventWarning
                }
                modeSection
                setupSection
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .animation(.snappy(duration: 0.2), value: model.status)
    }

    private var statusTitle: String {
        switch model.status.mode {
        case .globalOverride: return "已授权 · 所有 App"
        case .perApp: return "已授权 · 仅所选 App"
        case .legacy: return "已授权"
        case .notAuthorized: return "未授权"
        }
    }

    private var statusDescription: String {
        switch model.status.mode {
        case .globalOverride: return "所有 App 以及以后新装的 App 都可以使用轻跳"
        case .perApp: return "仅你在系统设置中勾选的 App 可以使用轻跳"
        case .legacy: return "此版本 macOS 使用统一的辅助功能授权"
        case .notAuthorized: return "完成下方配置后即可使用"
        }
    }

    private var statusColor: Color {
        switch model.status.mode {
        case .globalOverride, .legacy: return .green
        case .perApp: return .orange
        case .notAuthorized: return .red
        }
    }

    private var statusIcon: String {
        switch model.status.mode {
        case .globalOverride, .perApp, .legacy: return "checkmark.shield.fill"
        case .notAuthorized: return "exclamationmark.shield.fill"
        }
    }

    private var scopeText: String {
        switch model.status.mode {
        case .globalOverride: return "所有 App（覆盖系统保护）"
        case .perApp: return "仅所选 App（选取 App）"
        case .legacy: return "全部 App（旧版授权）"
        case .notAuthorized: return "未授权"
        }
    }

    private var finderText: String {
        model.status.inputs.finderTrusted ? "已授权" : "未授权"
    }

    private var lastExternalText: String {
        guard let bundle = model.status.inputs.lastExternalBundleIdentifier else { return "—" }
        let name = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first?.localizedName ?? bundle
        return "\(name)：\(model.status.inputs.lastExternalTrusted ? "已授权" : "未授权")"
    }

    private var postEventsText: String {
        model.status.inputs.canPostEvents ? "允许" : "不允许"
    }

    private func permissionColor(trusted: Bool) -> Color {
        if trusted { return .green }
        return model.status.mode == .notAuthorized ? .red : .orange
    }

    private var lastExternalColor: Color {
        guard model.status.inputs.lastExternalBundleIdentifier != nil else { return .gray }
        return permissionColor(trusted: model.status.inputs.lastExternalTrusted)
    }

    private var heroCard: some View {
        SettingsCard(padding: 18) {
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: statusIcon)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(statusColor)
                    .frame(width: 44, height: 44)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(statusColor.opacity(0.12))
                    )
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(statusTitle)
                        .font(.title3.weight(.semibold))
                    Text(statusDescription)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                VStack(alignment: .trailing, spacing: 8) {
                    Button("打开系统设置") {
                        model.openSystemSettings()
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .frame(width: 132)
                    Button("重新检测") {
                        model.refreshStatus()
                    }
                    .buttonStyle(.bordered)
                    .frame(width: 132)
                }
            }
            .accessibilityElement(children: .contain)
        }
    }

    private var statusTiles: some View {
        LazyVGrid(
            columns: [
                GridItem(.flexible(), spacing: 12),
                GridItem(.flexible(), spacing: 12)
            ],
            spacing: 12
        ) {
            StatusTile(
                icon: "globe",
                label: "控制范围",
                value: scopeText,
                color: statusColor
            )
            StatusTile(
                icon: "folder",
                label: "Finder",
                value: finderText,
                color: permissionColor(trusted: model.status.inputs.finderTrusted)
            )
            StatusTile(
                icon: "app.badge",
                label: "最近使用的 App",
                value: lastExternalText,
                color: lastExternalColor
            )
            StatusTile(
                icon: "keyboard",
                label: "按键发送",
                value: postEventsText,
                color: model.status.inputs.canPostEvents ? .green : .orange
            )
        }
    }

    private var postEventWarning: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.callout)
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            Text("按 App 授权不包含全局按键发送，跳转可能无法完成；需要跳转请改用“覆盖系统保护”。")
                .font(.callout)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.orange.opacity(0.12))
        )
    }

    @ViewBuilder
    private var modeSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingsSectionTitle(
                title: "授权模式",
                subtitle: "两种模式控制范围不同；按需选择并在系统设置中确认"
            )
            if model.status.inputs.perTargetSupported {
                LazyVGrid(
                    columns: [
                        GridItem(.adaptive(minimum: 240), spacing: 12)
                    ],
                    spacing: 12
                ) {
                    ModeComparisonCard(
                        icon: "globe",
                        title: "覆盖系统保护（全局）",
                        isCurrent: model.status.mode == .globalOverride,
                        accent: .green,
                        points: [
                            ("生效范围", "所有 App 以及以后新装的 App"),
                            ("按键发送", "支持"),
                            ("适合", "想在任何 App 里使用轻跳")
                        ],
                        details: "在系统设置里选择 Override System Protections 并逐项确认后开启。所有 App 以及以后新装的 App 都会生效。系统会列出读取所有数据、照片、浏览记录等 5 项全局风险说明——这是系统对所有全局辅助功能 App 的统一提示；轻跳实际只读 Finder 窗口路径和前台 App 的打开面板，并且只在你点击“是”后发送跳转按键。"
                    )
                    ModeComparisonCard(
                        icon: "app.badge.checkmark",
                        title: "选取 App（按 App）",
                        isCurrent: model.status.mode == .perApp,
                        accent: .orange,
                        points: [
                            ("生效范围", "仅你勾选的 App，新 App 需再次添加"),
                            ("按键发送", "不支持（跳转可能无法完成）"),
                            ("适合", "只想在少数 App 里使用")
                        ],
                        details: "只对你在系统设置里勾选的 App 生效（至少需要加入 Finder 和要打开文件面板的 App）。新安装的 App 需要再次手动添加；按 App 授权不包含全局按键发送，轻跳的“跳转”可能无法完成。适合只想在小范围 App 里使用的情况。"
                    )
                }
            } else {
                legacyModeCard
            }
        }
    }

    private var legacyModeCard: some View {
        SettingsCard(padding: 16) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.shield.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.green)
                        .frame(width: 30, height: 30)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.green.opacity(0.12))
                        )
                        .accessibilityHidden(true)
                    Text("旧版 macOS")
                        .font(.headline)
                }
                Text("此版本 macOS 使用单一的辅助功能开关：请到 系统设置 → 隐私与安全性 → 辅助功能 勾选 轻跳。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var setupSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingsSectionTitle(title: "首次使用配置")
            SetupStepper(steps: setupSteps)
        }
    }

    private var setupSteps: [SetupStep] {
        if model.status.inputs.perTargetSupported {
            return [
                SetupStep("点“打开系统设置”，进入 隐私与安全性 → System & App Protection Override（旧系统为“辅助功能”）。"),
                SetupStep("若弹出“Choose Apps for ‘轻跳.app’ to Control”窗口，直接看下一步；否则点列表左下角“＋”→ Recently Requested → 轻跳.app。"),
                SetupStep(
                    "选择模式：",
                    alternatives: [
                        SetupAlternative(
                            title: "所有 App",
                            text: "Override System Protections → 逐项点 5 个 OK → Allow System & App Protection Override"
                        ),
                        SetupAlternative(
                            title: "部分 App",
                            text: "Choose Apps → 点“＋”搜索 Finder（选中 Finder.app）以及 TextEdit、Chrome、Safari 等 → Done"
                        )
                    ]
                ),
                SetupStep("回到本页点“重新检测”（Hero 卡右侧按钮），确认顶部状态变为“已授权 · 所有 App”或“已授权 · 仅所选 App”。"),
                SetupStep("在任意 App 打开文件面板测试；若跳转未完成，展开上方“详细说明”确认模式限制。")
            ]
        }
        return [
            SetupStep("点“打开系统设置”，在 系统设置 → 隐私与安全性 → 辅助功能 中勾选 轻跳。"),
            SetupStep("回到本页点“重新检测”，确认顶部显示“已授权”。")
        ]
    }
}
