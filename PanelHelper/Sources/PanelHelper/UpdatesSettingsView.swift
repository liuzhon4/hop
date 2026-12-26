import AppKit
import PanelHelperCore
import SwiftUI

struct UpdatesSettingsView: View {
    @ObservedObject var model: SettingsViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("更新")
                    .font(.title2.weight(.semibold))
                versionHero
                phaseContent
                autoCheckCard
                successBanner
                footer
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .animation(.snappy(duration: 0.2), value: model.updateState.phase)
    }

    private var statusInfo: (text: String, color: Color, showsProgress: Bool) {
        switch model.updateState.phase {
        case .idle:
            return ("尚未检查", .gray, false)
        case .checking:
            return ("正在检查…", .accentColor, true)
        case .upToDate:
            return ("已是最新", .green, false)
        case .available(let release, _):
            return ("发现新版本 v\(release.version.description)", .accentColor, false)
        case .downloading, .verifying, .installing:
            return ("正在更新…", .accentColor, false)
        case .failed:
            return ("更新失败", .red, false)
        }
    }

    private var lastCheckedText: String {
        guard let date = model.updateState.lastCheckedAt else { return "尚未检查" }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return "上次检查：\(formatter.string(from: date))"
    }

    private var versionHero: some View {
        SettingsCard(padding: 18) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 12) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 44, height: 44)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("轻跳 Hop")
                            .font(.headline)
                        Text("v\(model.currentVersion)")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Spacer(minLength: 8)
                    statusCapsule
                    Button("立即检查") {
                        model.checkUpdates()
                    }
                    .buttonStyle(.bordered)
                    .disabled(!model.updateState.canStartCheck)
                }
                Text(lastCheckedText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var statusCapsule: some View {
        let info = statusInfo
        return HStack(spacing: 5) {
            if info.showsProgress {
                ProgressView()
                    .controlSize(.small)
                    .scaleEffect(0.65)
                    .frame(width: 12, height: 12)
            }
            Text(info.text)
                .font(.caption.weight(.medium))
        }
        .foregroundStyle(info.color)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(
            Capsule(style: .continuous)
                .fill(info.color.opacity(0.12))
        )
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var phaseContent: some View {
        switch model.updateState.phase {
        case .available(let release, let skipped):
            availableCard(release: release, skipped: skipped)
        case .downloading(_, let progress):
            downloadingCard(progress: progress)
        case .verifying:
            verifyingCard
        case .installing:
            installingCard
        case .failed(let release, let message, let downloadedFile):
            failureBanner(release: release, message: message, downloadedFile: downloadedFile)
        case .idle, .checking, .upToDate:
            EmptyView()
        }
    }

    private func availableCard(release: ReleaseInfo, skipped: Bool) -> some View {
        SettingsCard(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text("发现新版本 v\(release.version.description)" + (skipped ? "（已跳过自动提醒）" : ""))
                        .font(.headline)
                    Spacer(minLength: 8)
                    if let publishedAt = release.publishedAt {
                        Text(publishedAt.formatted(date: .abbreviated, time: .omitted))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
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
                            .fill(Color(nsColor: .windowBackgroundColor))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(Color(nsColor: .separatorColor), lineWidth: 0.5)
                    )
                }
                HStack(spacing: 10) {
                    Button {
                        model.downloadAndInstall(release)
                    } label: {
                        Label("下载并安装更新", systemImage: "arrow.down.circle.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    Button(skipped ? "恢复此版本提醒" : "跳过此版本") {
                        if skipped {
                            model.unskipUpdate()
                        } else {
                            model.skipUpdate(release)
                        }
                    }
                    .buttonStyle(.bordered)
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private func downloadingCard(progress: Double) -> some View {
        let clamped = max(0, min(1, progress))
        let percent = max(0, min(100, Int((clamped * 100).rounded(.down))))
        return SettingsCard(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                Text("正在下载更新")
                    .font(.headline)
                ProgressView(value: clamped)
                    .progressViewStyle(.linear)
                    .animation(.linear(duration: 0.15), value: clamped)
                HStack {
                    Text("下载中 \(percent)%…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Spacer()
                    Button("取消") {
                        model.cancelDownload()
                    }
                }
            }
        }
    }

    private var verifyingCard: some View {
        SettingsCard(padding: 16) {
            HStack(alignment: .center, spacing: 12) {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 20, height: 20)
                VStack(alignment: .leading, spacing: 3) {
                    Text("正在校验更新…")
                        .font(.headline)
                    Text("摘要、签名、解压校验")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Button("取消") {
                    model.cancelDownload()
                }
            }
        }
    }

    private var installingCard: some View {
        SettingsCard(padding: 16) {
            HStack(alignment: .center, spacing: 12) {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 20, height: 20)
                VStack(alignment: .leading, spacing: 3) {
                    Text("正在准备安装…")
                        .font(.headline)
                    Text("即将重启以完成更新")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func failureBanner(release: ReleaseInfo?, message: String, downloadedFile: URL?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.red)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(release == nil ? "检查失败" : "更新失败")
                        .font(.headline)
                    Text(message)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 10) {
                Button("重试") {
                    retry(release: release)
                }
                .buttonStyle(.bordered)
                if let downloadedFile {
                    Button("在 Finder 中显示") {
                        model.reveal(downloadedFile)
                    }
                    .buttonStyle(.bordered)
                }
                if let release {
                    Button("在 GitHub 上查看") {
                        model.openURL(release.releasePageURL)
                    }
                    .buttonStyle(.bordered)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.red.opacity(0.12))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.red.opacity(0.25), lineWidth: 0.5)
        )
    }

    private func retry(release: ReleaseInfo?) {
        if let release {
            model.downloadAndInstall(release)
        } else {
            model.checkUpdates()
        }
    }

    private var autoCheckCard: some View {
        SettingsCard(padding: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Toggle(
                    "启动时自动检查更新",
                    isOn: Binding(
                        get: { model.updateState.autoCheckEnabled },
                        set: { model.setAutoCheckEnabled($0) }
                    )
                )
                .toggleStyle(.switch)
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text("每 24 小时检查一次；只访问 GitHub Releases API 获取版本与更新包信息，不会自动下载或安装")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Text(lastCheckedText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
        }
    }

    @ViewBuilder
    private var successBanner: some View {
        if let updated = model.updateState.lastUpdatedToVersion, updated == model.currentVersion {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.green)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("已更新到 v\(updated)")
                        .font(.headline)
                    Text(successSubtitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Button {
                    model.clearLastUpdatedBanner()
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel("关闭更新成功提示")
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.green.opacity(0.12))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Color.green.opacity(0.25), lineWidth: 0.5)
            )
        }
    }

    private var successSubtitle: String {
        if !model.status.isAuthorized {
            return "请按引导完成辅助功能授权。"
        }
        switch model.signingKind {
        case .selfSigned:
            return "辅助功能授权已保留。"
        case .adHoc:
            return "当前为 ad-hoc 构建：之后的更新可能需要重新授权。"
        case .developerID, .unknown:
            return "更新完成。"
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(footerLines, id: \.self) { line in
                Text(line)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var footerLines: [String] {
        var lines = [
            "更新下载自 GitHub Releases 并通过 SHA-256 与签名校验；安装由轻跳的更新助手完成，替换前会校验新版本。"
        ]
        switch model.signingKind {
        case .selfSigned:
            lines.append("当前构建由自签名证书签名：更新后辅助功能授权保留。")
        case .adHoc:
            lines.append("当前构建为 ad-hoc 签名：更新后需要重新完成一次授权。")
        case .developerID:
            lines.append("当前构建由 Developer ID 签名。")
        case .unknown:
            break
        }
        if !model.publicKeyConfigured {
            lines.append("未配置更新签名公钥（仅 SHA-256 校验）。")
        }
        return lines
    }
}
