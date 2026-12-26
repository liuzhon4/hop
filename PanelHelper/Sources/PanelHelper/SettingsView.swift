import AppKit
import PanelHelperCore
import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: SettingsViewModel

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle()
                .fill(Color(nsColor: .separatorColor))
                .frame(width: 0.5)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(width: 780, height: 600)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 36, height: 36)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("轻跳 Hop")
                        .font(.headline)
                    Text("v\(model.currentVersion)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 18)
            .padding(.bottom, 16)

            VStack(spacing: 4) {
                sidebarItem(
                    tab: .permissions,
                    title: "权限与模式",
                    icon: "checkmark.shield.fill",
                    color: .blue,
                    showsUpdateDot: false
                )
                sidebarItem(
                    tab: .updates,
                    title: "更新",
                    icon: "arrow.down.circle.fill",
                    color: .green,
                    showsUpdateDot: model.updateState.hasPendingUpdate
                )
                sidebarItem(
                    tab: .about,
                    title: "关于",
                    icon: "info.circle.fill",
                    color: .gray,
                    showsUpdateDot: false
                )
            }
            .padding(.horizontal, 10)
            Spacer(minLength: 0)
        }
        .frame(width: 196)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(.regularMaterial)
    }

    private func sidebarItem(
        tab: SettingsViewModel.Tab,
        title: String,
        icon: String,
        color: Color,
        showsUpdateDot: Bool
    ) -> some View {
        let isSelected = model.selectedTab == tab
        return Button {
            withAnimation(.snappy(duration: 0.2)) {
                model.selectedTab = tab
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [color, color.opacity(0.78)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                    )
                    .accessibilityHidden(true)
                Text(title)
                    .font(.callout.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                Spacer(minLength: 0)
                if showsUpdateDot {
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 8, height: 8)
                        .accessibilityLabel("有可用更新")
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.14) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(showsUpdateDot ? "\(title)，有可用更新" : title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private var content: some View {
        switch model.selectedTab {
        case .permissions:
            PermissionsSettingsView(model: model)
        case .updates:
            UpdatesSettingsView(model: model)
        case .about:
            AboutSettingsView(model: model)
        }
    }
}
