import AppKit
import SwiftUI

struct AboutSettingsView: View {
    @ObservedObject var model: SettingsViewModel

    private let repositoryURL = URL(string: "https://github.com/liuzhon4/hop")!
    private let privacyURL = URL(string: "https://github.com/liuzhon4/hop/blob/main/docs/PRIVACY.md")!

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 96, height: 96)
                    .accessibilityLabel("轻跳 Hop 图标")
                VStack(spacing: 4) {
                    Text("轻跳 Hop")
                        .font(.title2.weight(.semibold))
                    Text("版本 \(model.currentVersion)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Text("在 macOS 原生文件选择面板里，一键跳到 Finder 最近访问的文件夹。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 420)
                SettingsCard(padding: 0) {
                    VStack(spacing: 0) {
                        linkRow(icon: "chevron.left.forwardslash.chevron.right", title: "GitHub 仓库") {
                            model.openURL(repositoryURL)
                        }
                        Divider()
                            .padding(.leading, 46)
                        linkRow(icon: "hand.raised.fill", title: "隐私说明") {
                            model.openURL(privacyURL)
                        }
                        Divider()
                            .padding(.leading, 46)
                        HStack(spacing: 10) {
                            Image(systemName: "doc.text")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 20)
                                .accessibilityHidden(true)
                            Text("许可：MIT")
                                .font(.callout)
                            Spacer()
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                    }
                }
                .frame(maxWidth: 420)
                Text("无遥测、无账号；更新检查/下载只访问 GitHub。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    private func linkRow(icon: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 20)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.callout)
                Spacer()
                Image(systemName: "arrow.up.right")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
