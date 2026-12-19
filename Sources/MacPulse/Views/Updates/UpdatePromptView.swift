import AppKit
import SwiftUI
import MacPulseCore

struct UpdatePromptView: View {
    let release: UpdateRelease
    let currentVersion: String
    let onInstall: () -> Void
    let onLater: () -> Void
    let onSkip: () -> Void

    private let blocks: [ReleaseNotesBlock]

    init(
        release: UpdateRelease,
        currentVersion: String,
        onInstall: @escaping () -> Void,
        onLater: @escaping () -> Void,
        onSkip: @escaping () -> Void
    ) {
        self.release = release
        self.currentVersion = currentVersion
        self.onInstall = onInstall
        self.onLater = onLater
        self.onSkip = onSkip
        self.blocks = ReleaseNotesParser.parse(release.notes, releaseTag: release.tagName)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            headerSection

            if !blocks.isEmpty {
                releaseNotesSection
            } else {
                emptyNotesFooter
            }

            Divider()

            actionBar
        }
        .padding(20)
        .frame(minWidth: 460, idealWidth: 540, minHeight: blocks.isEmpty ? 200 : 360)
    }

    private var headerSection: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 56, height: 56)

            VStack(alignment: .leading, spacing: 5) {
                Text("Nueva versión de MacPulse disponible")
                    .font(.title3.weight(.semibold))

                HStack(spacing: 6) {
                    Text("v\(currentVersion)")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)

                    Image(systemName: "arrow.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)

                    Text(release.tagName)
                        .font(.callout.weight(.semibold).monospacedDigit())
                        .foregroundStyle(Color.accentColor)

                    if let publishedAt = release.publishedAt {
                        Text("·")
                            .foregroundStyle(.tertiary)
                        Text(publishedAt, format: .dateTime.day().month(.abbreviated).year())
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }

                Text("¿Quieres descargarla e instalarla ahora? MacPulse se reiniciará automáticamente al finalizar.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
        }
    }

    private var releaseNotesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Novedades")
                    .font(.headline)

                Spacer()

                Link(destination: release.htmlURL) {
                    Label("Ver en GitHub", systemImage: "arrow.up.right.square")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                        blockView(block, isFirst: index == 0)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .textSelection(.enabled)
            }
            .frame(minHeight: 160, maxHeight: 340)
            .background(
                Color(nsColor: .textBackgroundColor).opacity(0.6),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.1), lineWidth: 1)
            )
        }
    }

    private var emptyNotesFooter: some View {
        HStack {
            Text("Esta versión no incluye notas detalladas.")
                .font(.callout)
                .foregroundStyle(.secondary)

            Spacer()

            Link(destination: release.htmlURL) {
                Label("Ver en GitHub", systemImage: "arrow.up.right.square")
                    .font(.callout)
            }
        }
        .padding(.vertical, 4)
    }

    private var actionBar: some View {
        HStack(spacing: 10) {
            Button("Omitir esta versión") {
                onSkip()
            }

            Spacer()

            Button("Más tarde") {
                onLater()
            }
            .keyboardShortcut(.cancelAction)

            Button("Actualizar ahora") {
                onInstall()
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
        }
    }

    @ViewBuilder
    private func blockView(_ block: ReleaseNotesBlock, isFirst: Bool) -> some View {
        switch block {
        case .heading(let level, let text):
            Text(text)
                .font(level <= 2 ? .subheadline.weight(.semibold) : .callout.weight(.semibold))
                .foregroundStyle(.primary)
                .padding(.top, isFirst ? 0 : 10)
                .padding(.bottom, 2)

        case .bulletItem(let text, let indentLevel):
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(indentLevel == 0 ? "•" : "◦")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.secondary)

                Text(inlineAttributed(text))
                    .font(.callout)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, CGFloat(indentLevel) * 14)

        case .orderedItem(let number, let text, let indentLevel):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(number).")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)

                Text(inlineAttributed(text))
                    .font(.callout)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, CGFloat(indentLevel) * 14)

        case .paragraph(let text):
            Text(inlineAttributed(text))
                .font(.callout)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, isFirst ? 0 : 2)
        }
    }

    private func inlineAttributed(_ markdown: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace
        )
        if let parsed = try? AttributedString(markdown: markdown, options: options) {
            return parsed
        }
        return AttributedString(markdown)
    }
}
