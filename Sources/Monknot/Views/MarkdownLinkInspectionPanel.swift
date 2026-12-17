import MonknotCore
import SwiftUI

struct MarkdownLinkInspectionPanel: View {
    @ObservedObject var state: MarkdownLinkInspectionState
    let document: WorkspaceDocument
    let documentsByID: [String: WorkspaceDocument]
    let theme: AppTheme
    let zoomScale: Double
    let refresh: () -> Void
    let close: () -> Void
    let openSource: (String, MarkdownSourceLocation) -> Void
    let openTarget: (String) -> Void

    private func scaled(_ base: CGFloat) -> CGFloat {
        MonknotMetrics.interfaceDensity(base, theme: theme, zoomScale: zoomScale)
    }


    private var panelWidth: CGFloat {
        min(scaled(340), 420)
    }

    var body: some View {
        VStack(spacing: 0) {
            // A panel header is a bar: no rule under it, as the sidebar's (design.md §10.6).
            header
            content
        }
        .frame(width: panelWidth)
        .frame(maxHeight: .infinity)
        .background(theme.chromeSurfaceColor)
        // A structural edge takes `line`, not the in-container `line2` (design.md §3).
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(theme.borderColor)
                .frame(width: 1)
        }
        .onExitCommand(perform: close)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Link inspection for \(document.displayName)")
    }

    /// The sidebar header's geometry (a bar in the list inset): the title on the rows' glyph edge, the
    /// actions 2 apart ending on the list's edge.
    private var header: some View {
        MonknotBar(theme: theme, zoomScale: zoomScale, inset: .list) {
            Text("Links")
                .font(MonknotTypography.panelTitle(theme: theme, zoomScale: zoomScale))
                .foregroundStyle(theme.foregroundColor)
                .padding(.leading, scaled(MonknotMetrics.rowPaddingBase))
                .help(document.relativePath)

            Spacer(minLength: scaled(8))

            MonknotIconButton(
                icon: .reload,
                label: "Refresh Links",
                theme: theme,
                zoomScale: zoomScale,
                isDisabled: state.isLoading,
                action: refresh
            )
            MonknotIconButton(
                icon: .close,
                label: "Close Links",
                theme: theme,
                zoomScale: zoomScale,
                action: close
            )
        }
    }

    @ViewBuilder
    private var content: some View {
        if state.isLoading {
            MonknotProgressIndicator(
                size: MonknotMetrics.interfaceControl(MonknotMetrics.loadingSpinnerSizeBase, theme: theme, zoomScale: zoomScale),
                theme: theme
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let errorMessage = state.errorMessage {
            MonknotEmptyState(
                icon: .warning,
                title: "Links could not be checked",
                detail: errorMessage,
                theme: theme,
                zoomScale: zoomScale
            ) {
                MonknotActionButton(
                    title: "Try Again",
                    role: .secondary,
                    theme: theme,
                    zoomScale: zoomScale,
                    size: .bar,
                    action: refresh
                )
            }
        } else if let inspection = state.inspection {
            MonknotScrollView(theme: theme) {
                LazyVStack(alignment: .leading, spacing: scaled(16)) {
                    incomingSection(inspection.incomingLinks)
                    outgoingSection(inspection.outgoingIssues)
                    if inspection.skippedDocumentCount > 0 {
                        Text("Skipped \(inspection.skippedDocumentCount) unreadable or large Markdown file\(inspection.skippedDocumentCount == 1 ? "" : "s").")
                            .font(MonknotTypography.rowDetail(theme: theme, zoomScale: zoomScale))
                            .foregroundStyle(theme.tertiaryForegroundColor)
                            .padding(.horizontal, scaled(MonknotMetrics.rowPaddingBase))
                    }
                }
                // The list gutter, as in the sidebar.
                .padding(.horizontal, scaled(MonknotMetrics.listGutterBase))
                .padding(.top, scaled(MonknotMetrics.listTopInsetBase))
                .padding(.bottom, scaled(12))
            }
        } else {
            EmptyView()
        }
    }

    private func incomingSection(_ links: [MarkdownIncomingLink]) -> some View {
        linkSection(title: "Incoming") {
            if links.isEmpty {
                emptyRow("None")
            } else {
                ForEach(links) { link in
                    Button {
                        openSource(link.sourceDocumentID, link.location)
                    } label: {
                        MarkdownLinkRowLabel(
                            icon: .leadsTo,
                            title: link.sourceRelativePath,
                            detail: link.label,
                            theme: theme,
                            zoomScale: zoomScale
                        )
                    }
                    .buttonStyle(MonknotListRowButtonStyle(theme: theme, zoomScale: zoomScale))
                    .accessibilityLabel("Incoming link from \(link.sourceRelativePath), line \(link.location.line), column \(link.column)")
                }
            }
        }
    }

    private func outgoingSection(_ issues: [MarkdownOutgoingLinkIssue]) -> some View {
        linkSection(title: "Outgoing issues") {
            if issues.isEmpty {
                emptyRow("None")
            } else {
                ForEach(issues) { issue in
                    VStack(alignment: .leading, spacing: scaled(4)) {
                        Button {
                            openSource(document.id, issue.location)
                        } label: {
                            MarkdownLinkRowLabel(
                                icon: issueIcon(issue.kind),
                                title: issue.label,
                                detail: "\(issueTitle(issue.kind)), line \(issue.location.line)",
                                theme: theme,
                                zoomScale: zoomScale
                            )
                        }
                        .buttonStyle(MonknotListRowButtonStyle(theme: theme, zoomScale: zoomScale))
                        .accessibilityLabel("\(issueTitle(issue.kind)) link \(issue.label), line \(issue.location.line), column \(issue.column)")

                        if issue.kind == .ambiguous {
                            ForEach(issue.candidateDocumentIDs, id: \.self) { documentID in
                                if let candidate = documentsByID[documentID] {
                                    // A candidate is a row under its issue, one indent in.
                                    Button {
                                        openTarget(documentID)
                                    } label: {
                                        MonknotListRowLabel(
                                            leading: .kind(icon: .forward),
                                            title: candidate.relativePath,
                                            depth: 1,
                                            theme: theme,
                                            zoomScale: zoomScale
                                        )
                                    }
                                    .buttonStyle(MonknotListRowButtonStyle(theme: theme, zoomScale: zoomScale))
                                    .accessibilityLabel("Open ambiguous target \(candidate.relativePath)")
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func linkSection<Rows: View>(
        title: String,
        @ViewBuilder rows: () -> Rows
    ) -> some View {
        VStack(alignment: .leading, spacing: scaled(5)) {
            Text(title)
                .font(MonknotTypography.groupHeader(theme: theme, zoomScale: zoomScale))
                .foregroundStyle(theme.tertiaryForegroundColor)
                .padding(.horizontal, scaled(MonknotMetrics.rowPaddingBase))
            rows()
        }
    }

    private func emptyRow(_ text: String) -> some View {
        Text(text)
            .font(MonknotTypography.rowDetail(theme: theme, zoomScale: zoomScale))
            .foregroundStyle(theme.tertiaryForegroundColor)
            .padding(.horizontal, scaled(MonknotMetrics.rowPaddingBase))
            .padding(.vertical, scaled(6))
    }

    private func issueTitle(_ kind: MarkdownOutgoingLinkIssueKind) -> String {
        switch kind {
        case .missing: return "Unresolved"
        case .ambiguous: return "Ambiguous"
        }
    }

    private func issueIcon(_ kind: MarkdownOutgoingLinkIssueKind) -> MonknotIcon {
        switch kind {
        case .missing: return .unlink
        case .ambiguous: return .ambiguous
        }
    }
}

/// A link row: the list row's glyph column and label with a 12 `ink3` detail under the title, so it
/// takes two lines. Its glyph rests at `ink3` and its title at `ink2`, both `ink` while the row is
/// hovered or held, as every list row's (`MonknotListRowLabel`).
private struct MarkdownLinkRowLabel: View {
    let icon: MonknotIcon
    let title: String
    let detail: String
    let theme: AppTheme
    let zoomScale: Double
    @Environment(\.monknotRowIsHighlighted) private var isHighlighted

    private func scaled(_ base: CGFloat) -> CGFloat {
        MonknotMetrics.interfaceDensity(base, theme: theme, zoomScale: zoomScale)
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: scaled(MonknotMetrics.rowGlyphGapBase)) {
            MonknotRowGlyph(icon: icon, theme: theme, zoomScale: zoomScale)
                .foregroundStyle(theme.sidebarColor(
                    theme.foregroundColor,
                    opacity: isHighlighted ? 1 : theme.glyphInkOpacity
                ))
            VStack(alignment: .leading, spacing: scaled(2)) {
                MonknotRowName(name: title, theme: theme, zoomScale: zoomScale)
                    .foregroundStyle(theme.sidebarColor(
                        theme.foregroundColor,
                        opacity: isHighlighted ? 1 : theme.labelInkOpacity
                    ))
                Text(detail)
                    .font(MonknotTypography.rowDetail(theme: theme, zoomScale: zoomScale))
                    .foregroundStyle(theme.tertiaryForegroundColor)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, scaled(MonknotMetrics.rowPaddingBase))
        .padding(.vertical, scaled(6))
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}
