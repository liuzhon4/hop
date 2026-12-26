import AppKit
import PanelHelperCore
import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: SettingsViewModel

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $model.selectedTab) {
                Text("权限与模式").tag(SettingsViewModel.Tab.permissions)
                Text("更新").tag(SettingsViewModel.Tab.updates)
                Text("关于").tag(SettingsViewModel.Tab.about)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            Divider()

            Group {
                switch model.selectedTab {
                case .permissions:
                    PermissionsTabView(model: model)
                case .updates:
                    UpdatesTabView(model: model)
                case .about:
                    AboutTabView(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(width: 680, height: 620)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

private struct PermissionsTabView: View {
    @ObservedObject var model: SettingsViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                statusCard
                if model.status.inputs.perTargetSupported {
                    modeCards
                    setupSteps
                } else {
                    legacyNote
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var statusTitle: String {
        switch model.status.mode {
        case .globalOverride: return "已授权 · 所有 App"
        case .perApp: return "已授权 · 仅所选 App"
        case .legacy: return "已授权"
        case .notAuthorized: return "未授权"
        }
    }

    private var statusColor: Color {
        switch model.status.mode {
        case .globalOverride, .legacy: return .green
        case .perApp: return .orange
        case .notAuthorized: return .red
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

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Circle().fill(statusColor).frame(width: 10, height: 10)
                Text(statusTitle).font(.title3).fontWeight(.semibold)
                Spacer()
                Button("重新检测") { model.refreshStatus() }
            }
            if model.status.mode == .notAuthorized {
                Text("完成下方配置后即可使用")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Divider()
            statusRow("控制范围", scopeText)
            statusRow("Finder", finderText)
            statusRow("最近使用的 App", lastExternalText)
            statusRow("按键发送（⌘⇧G / Return）", postEventsText)
            if model.status.showsPostEventWarning {
                Text("按 App 授权不包含全局按键发送，跳转可能无法完成；需要跳转请改用“覆盖系统保护”。")
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color(nsColor: .separatorColor), lineWidth: 0.5)
        )
    }

    private func statusRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(width: 190, alignment: .leading)
            Text(value)
                .font(.callout)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
    }

    private var modeCards: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("授权模式说明").font(.headline)
            modeCard(
                title: "覆盖系统保护（全局）",
                text: "在系统设置里选择 Override System Protections 并逐项确认后开启。所有 App 以及以后新装的 App 都会生效。系统会列出读取所有数据、照片、浏览记录等 5 项全局风险说明——这是系统对所有全局辅助功能 App 的统一提示；轻跳实际只读 Finder 窗口路径和前台 App 的打开面板，并且只在你点击“是”后发送跳转按键。"
            )
            modeCard(
                title: "选取 App（按 App）",
                text: "只对你在系统设置里勾选的 App 生效（至少需要加入 Finder 和要打开文件面板的 App）。新安装的 App 需要再次手动添加；按 App 授权不包含全局按键发送，轻跳的“跳转”可能无法完成。适合只想在小范围 App 里使用的情况。"
            )
        }
    }

    private func modeCard(title: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            Text(text)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
    }

    private var setupSteps: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("首次使用配置").font(.headline)
            stepRow(1, "点下方“打开系统设置”，进入 隐私与安全性 → System & App Protection Override（旧系统为“辅助功能”）。")
            stepRow(2, "若弹出“Choose Apps for “轻跳.app” to Control”窗口，直接看下一步；否则点系统设置列表左下角“＋”，选择 Recently Requested → 轻跳.app。")
            stepRow(3, "选择模式：\n• 要所有 App 生效：点 Override System Protections（覆盖系统保护）→ 逐项点 5 个 OK → 点 Allow System & App Protection Override。\n• 只要部分 App：点 Choose Apps（选取 App）→ 在“轻跳.app”列表里点“＋”→ 在打开的应用选择器右上角搜索 Finder（选中 Finder.app）以及 TextEdit、Chrome、Safari 等 → 点 Done。")
            stepRow(4, "回到本页点“重新检测”，确认顶部显示“已授权 · 所有 App”或“已授权 · 仅所选 App”。")
            stepRow(5, "在任意 App 打开文件面板测试；若跳转未完成，查看上面的模式说明。")
            HStack(spacing: 10) {
                Button("打开系统设置") { model.openSystemSettings() }
                    .keyboardShortcut(.defaultAction)
                Button("重新检测") { model.refreshStatus() }
            }
        }
    }

    private var legacyNote: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("授权模式说明").font(.headline)
            modeCard(
                title: "旧版 macOS",
                text: "此版本 macOS 使用单一的辅助功能开关：请到 系统设置 → 隐私与安全性 → 辅助功能 勾选 轻跳。"
            )
            Text("首次使用配置").font(.headline)
            stepRow(1, "点下方“打开系统设置”，在 系统设置 → 隐私与安全性 → 辅助功能 中勾选 轻跳。")
            stepRow(2, "回到本页点“重新检测”，确认顶部显示“已授权”。")
            HStack(spacing: 10) {
                Button("打开系统设置") { model.openSystemSettings() }
                    .keyboardShortcut(.defaultAction)
                Button("重新检测") { model.refreshStatus() }
            }
        }
    }

    private func stepRow(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text("\(number).")
                .font(.callout)
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Text(text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct UpdatesTabView: View {
    @ObservedObject var model: SettingsViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("当前版本 v\(model.currentVersion)")
                    .font(.title3)
                    .fontWeight(.semibold)
                Toggle(
                    "启动时自动检查更新",
                    isOn: Binding(
                        get: { model.updateState.autoCheckEnabled },
                        set: { model.setAutoCheckEnabled($0) }
                    )
                )
                .toggleStyle(.switch)
                HStack(spacing: 10) {
                    Button(isChecking ? "正在检查…" : "立即检查") {
                        model.checkUpdates()
                    }
                    .disabled(!model.updateState.canStartCheck || isChecking)
                    Text(lastCheckedText)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                resultView
                Divider()
                Text("当前构建为 ad-hoc 签名：手动下载安装新版后，macOS 会把新版视为新的 App，需要重新完成一次授权。\n更新检查只访问 GitHub Releases API，不发送任何账号或设备信息。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var isChecking: Bool {
        if case .checking = model.updateState.phase { return true }
        return false
    }

    private var lastCheckedText: String {
        guard let date = model.updateState.lastCheckedAt else { return "尚未检查" }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return "上次检查：\(formatter.string(from: date))"
    }

    @ViewBuilder
    private var resultView: some View {
        switch model.updateState.phase {
        case .checking:
            Text("正在检查…")
                .font(.callout)
                .foregroundStyle(.secondary)
        case .idle:
            EmptyView()
        case .upToDate(let version):
            Text("已是最新版本（v\(version)）")
                .font(.callout)
                .foregroundStyle(.green)
        case .available(let release, let skipped):
            availableView(release, skipped: skipped)
        case .downloading(let release, let progress):
            Text("正在下载 v\(release.version)… \(Int((progress * 100).rounded(.down)))%")
                .font(.callout)
                .foregroundStyle(.secondary)
        case .verifying:
            Text("正在校验更新…")
                .font(.callout)
                .foregroundStyle(.secondary)
        case .installing:
            Text("正在安装更新…")
                .font(.callout)
                .foregroundStyle(.secondary)
        case .failed(_, let message, _):
            Text("更新失败：\(message)")
                .font(.callout)
                .foregroundStyle(.red)
        }
    }

    private func availableView(_ release: ReleaseInfo, skipped: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("发现新版本 v\(release.version)" + (skipped ? "（已跳过自动提醒）" : ""))
                .font(.headline)
            if let publishedAt = release.publishedAt {
                Text("发布日期：\(publishedAt.formatted(date: .abbreviated, time: .omitted))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            let notes = release.notes.trimmingCharacters(in: .whitespacesAndNewlines)
            if !notes.isEmpty {
                ScrollView {
                    Text(notes)
                        .font(.callout)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                }
                .frame(maxHeight: 180)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color(nsColor: .controlBackgroundColor))
                )
            }
            HStack(spacing: 10) {
                Button("前往 GitHub 下载") {
                    model.openURL(release.releasePageURL)
                }
                .keyboardShortcut(.defaultAction)
                Button(skipped ? "恢复此版本提醒" : "跳过此版本") {
                    if skipped {
                        model.unskipUpdate()
                    } else {
                        model.skipUpdate(release)
                    }
                }
            }
        }
    }
}

private struct AboutTabView: View {
    @ObservedObject var model: SettingsViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text("轻跳 Hop")
                        .font(.title2)
                        .fontWeight(.semibold)
                    Text("版本 \(model.currentVersion)")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            Text("在 macOS 原生文件选择面板里，一键跳到 Finder 最近访问的文件夹。")
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Button("GitHub 仓库") {
                if let url = URL(string: "https://github.com/liuzhon4/hop") {
                    model.openURL(url)
                }
            }
            Divider()
            Text("无遥测、无账号；仅在你开启自动检查更新时访问 GitHub Releases API。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("许可：MIT")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
