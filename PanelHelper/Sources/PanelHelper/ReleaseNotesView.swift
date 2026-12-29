import AppKit
import PanelHelperCore
import SwiftUI

struct ReleaseNotesView: View {
    let markdown: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(ReleaseNotesMarkdown.blocks(from: markdown).enumerated()), id: \.offset) { _, block in
                blockView(block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .tint(.accentColor)
        .environment(\.openURL, OpenURLAction { url in
            if ReleaseNotesLinkPolicy.isAllowed(url) {
                NSWorkspace.shared.open(url)
            }
            return .handled
        })
    }

    @ViewBuilder
    private func blockView(_ block: ReleaseNotesBlock) -> some View {
        switch block {
        case .heading(let level, let text):
            InlineReleaseNotesText(text)
                .font(headingFont(level: level))
                .foregroundStyle(.primary)
                .padding(.top, level == 1 ? 0 : 2)
        case .paragraph(let text):
            InlineReleaseNotesText(text)
                .font(.callout)
                .foregroundStyle(.primary)
        case .bullet(let text):
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text("•")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                InlineReleaseNotesText(text)
                    .font(.callout)
            }
        case .numbered(let index, let text):
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text("\(index).")
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                InlineReleaseNotesText(text)
                    .font(.callout)
            }
        case .quote(let text):
            HStack(alignment: .top, spacing: 8) {
                RoundedRectangle(cornerRadius: 1)
                    .fill(Color.accentColor.opacity(0.45))
                    .frame(width: 2)
                InlineReleaseNotesText(text)
                    .font(.callout.italic())
                    .foregroundStyle(.secondary)
            }
        case .codeBlock(let code):
            Text(code)
                .font(.caption.monospaced())
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(0.055))
                )
        case .divider:
            Divider()
                .padding(.vertical, 2)
        }
    }

    private func headingFont(level: Int) -> Font {
        switch level {
        case 1:
            return .headline
        case 2:
            return .subheadline.weight(.semibold)
        default:
            return .subheadline.weight(.medium)
        }
    }
}

private struct InlineReleaseNotesText: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(ReleaseNotesMarkdown.inline(text))
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
