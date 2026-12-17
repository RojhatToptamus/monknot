import MonknotCore
import SwiftUI

struct WorkspaceQuickOpenView: View {
    @ObservedObject var state: WorkspaceQuickOpenState
    let documents: [WorkspaceDocument]
    let theme: AppTheme
    let zoomScale: Double
    let close: () -> Void
    let openDocument: (String) -> Void

    @FocusState private var isSearchFocused: Bool

    var body: some View {
        MonknotCommandOverlay(
            theme: theme,
            zoomScale: zoomScale,
            panelHeight: MonknotCommandOverlayMetrics.panelHeight(
                rows: state.matches.count,
                theme: theme,
                zoomScale: zoomScale
            ),
            close: close
        ) {
            VStack(spacing: 0) {
                MonknotCommandOverlayField(
                    icon: .search,
                    placeholder: "Open file by name…",
                    text: Binding(
                        get: { state.query },
                        set: { state.setQuery($0, documents: documents) }
                    ),
                    isFocused: $isSearchFocused,
                    theme: theme,
                    zoomScale: zoomScale,
                    submit: {
                        if let selected = state.selectedMatch {
                            openDocument(selected.id)
                        }
                    },
                    close: close
                )

                MonknotCommandOverlaySeparator(theme: theme)

                resultBody
            }
        }
        .onAppear { focusSearchField() }
        .onChange(of: state.focusSerial) { _, _ in
            focusSearchField()
        }
    }

    private var resultBody: some View {
        MonknotCommandOverlayResults(
            items: state.matches,
            selectedIndex: state.selectedIndex,
            emptyTitle: state.query.isEmpty
                ? "Open a file by name"
                : "No files match “\(state.query)”",
            emptyMessage: state.query.isEmpty ? nil : "⇧⌘F searches inside files.",
            theme: theme,
            zoomScale: zoomScale,
            hover: state.select(index:)
        ) { document, isSelected in
            MonknotCommandOverlayRow(
                leading: .glyph(document.fileGlyph.icon),
                title: document.displayName,
                detail: (document.relativePath as NSString).deletingLastPathComponent,
                isSelected: isSelected,
                theme: theme,
                zoomScale: zoomScale
            ) {
                openDocument(document.id)
            }
        }
    }

    private func focusSearchField() {
        DispatchQueue.main.async {
            isSearchFocused = true
        }
    }
}
