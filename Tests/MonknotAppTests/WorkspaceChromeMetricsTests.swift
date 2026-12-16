import AppKit
import MonknotCore
import SwiftUI
import WebKit
import XCTest
@testable import MonknotApp

@MainActor
final class WorkspaceChromeMetricsTests: XCTestCase {
    func testWorkspaceZoomPolicyUsesTheSpecifiedDiscreteLadder() {
        XCTAssertEqual(
            WorkspaceZoomPolicy.supportedLevels,
            [0.8, 0.9, 1.0, 1.1, 1.25, 1.5, 1.75, 2.0]
        )
        for (rawZoom, documentScale) in zip(
            WorkspaceZoomPolicy.supportedLevels,
            WorkspaceZoomPolicy.shortcutDocumentScales
        ) {
            XCTAssertEqual(
                WorkspaceZoomPolicy.documentScale(rawZoom),
                documentScale,
                accuracy: 0.001
            )
        }
        XCTAssertEqual(
            WorkspaceZoomPolicy.documentScale(WorkspaceZoomPolicy.stepped(1, by: 0.1)),
            1.1,
            accuracy: 0.001
        )
        XCTAssertEqual(
            WorkspaceZoomPolicy.documentScale(WorkspaceZoomPolicy.stepped(1, by: -0.1)),
            0.9,
            accuracy: 0.001
        )
        XCTAssertEqual(WorkspaceZoomPolicy.stepped(1.9, by: 0.1), 2.0)
        XCTAssertEqual(WorkspaceZoomPolicy.stepped(2.0, by: 0.1), 2.0)
        XCTAssertEqual(WorkspaceZoomPolicy.stepped(0.8, by: -0.1), 0.8)
        XCTAssertEqual(WorkspaceZoomPolicy.stepped(1.3, by: 0), 1.3)
        XCTAssertEqual(WorkspaceZoomPolicy.clamp(.nan), WorkspaceZoomPolicy.defaultValue)
        XCTAssertEqual(WorkspaceZoomPolicy.clamp(.infinity), WorkspaceZoomPolicy.maximum)
        XCTAssertEqual(WorkspaceZoomPolicy.clamp(-.infinity), WorkspaceZoomPolicy.minimum)
        XCTAssertEqual(WorkspaceZoomPolicy.stepped(.infinity, by: 0.1), WorkspaceZoomPolicy.maximum)
        XCTAssertEqual(WorkspaceZoomPolicy.documentScale(WorkspaceZoomPolicy.minimum), 0.8, accuracy: 0.001)
        XCTAssertEqual(WorkspaceZoomPolicy.documentScale(1), 1, accuracy: 0.001)
        XCTAssertEqual(WorkspaceZoomPolicy.documentScale(2), 2, accuracy: 0.001)
        XCTAssertEqual(WorkspaceZoomPolicy.documentScale(WorkspaceZoomPolicy.maximum), 2, accuracy: 0.001)
        for documentScale in WorkspaceZoomPolicy.shortcutDocumentScales {
            XCTAssertEqual(
                WorkspaceZoomPolicy.documentScale(
                    WorkspaceZoomPolicy.rawZoom(forDocumentScale: documentScale)
                ),
                documentScale,
                accuracy: 0.001
            )
        }
    }

    func testCombinedFontAndZoomExtremesKeepOneWorkspaceFactor() {
        var largestConfiguration = ThemeConfiguration(theme: .defaultDark)
        largestConfiguration.uiFontSize = 24
        let largestTheme = largestConfiguration.applied(to: .defaultDark)
        var smallestConfiguration = ThemeConfiguration(theme: .defaultDark)
        smallestConfiguration.uiFontSize = 12
        let smallestTheme = smallestConfiguration.applied(to: .defaultDark)

        XCTAssertEqual(
            largestTheme.layoutScale(zoomScale: WorkspaceZoomPolicy.maximum),
            2.0,
            accuracy: 0.001
        )
        XCTAssertEqual(
            smallestTheme.layoutScale(zoomScale: WorkspaceZoomPolicy.minimum),
            0.8,
            accuracy: 0.001
        )
        XCTAssertGreaterThanOrEqual(
            MonknotMetrics.interfaceControl(
                MonknotMetrics.iconButtonSizeBase,
                theme: smallestTheme,
                zoomScale: WorkspaceZoomPolicy.minimum
            ),
            22
        )

        XCTAssertEqual(
            largestTheme.interfaceTextScale(zoomScale: WorkspaceZoomPolicy.maximum),
            2.5,
            accuracy: 0.001
        )
        XCTAssertEqual(
            largestTheme.interfaceControlScale(zoomScale: WorkspaceZoomPolicy.maximum),
            2.0,
            accuracy: 0.001
        )
        XCTAssertEqual(
            largestTheme.interfaceRowScale(zoomScale: WorkspaceZoomPolicy.maximum),
            2.0,
            accuracy: 0.001
        )
        XCTAssertEqual(
            largestTheme.interfaceDensityScale(zoomScale: WorkspaceZoomPolicy.maximum),
            2.0,
            accuracy: 0.001
        )
        XCTAssertGreaterThanOrEqual(
            smallestTheme.interfaceTextScale(zoomScale: WorkspaceZoomPolicy.minimum),
            0.70
        )
    }

    func testSettingsRowsScaleTheirCompleteLayoutWithInterfaceZoom() {
        func fittingHeight(zoomScale: Double) -> CGFloat {
            let row = SettingsRow(
                theme: .defaultDark,
                zoomScale: zoomScale,
                title: "Workspace zoom",
                detail: "Scale typography, controls, padding, and spacing together",
                showsDivider: false
            ) {
                Text("100%")
            }
            .frame(width: 520)

            return NSHostingView(rootView: row).fittingSize.height
        }

        let normalHeight = fittingHeight(zoomScale: 1)
        let maximumHeight = fittingHeight(zoomScale: 2)

        XCTAssertGreaterThan(maximumHeight, normalHeight * 1.75)
    }

    func testSegmentButtonsUseReferenceWidthAndShorterReferenceHeight() {
        for theme in [AppTheme.defaultLight, AppTheme.defaultDark] {
            for zoomScale in WorkspaceZoomPolicy.supportedLevels {
                let segment = MonknotSegmentButton(
                    systemImage: "text.alignleft",
                    accessibilityLabel: "Write",
                    isSelected: true,
                    theme: theme,
                    zoomScale: zoomScale,
                    action: {}
                )
                let toolbarButton = MonknotIconButton(
                    systemImage: "sidebar.right",
                    label: "Show Right Drawer",
                    theme: theme,
                    zoomScale: zoomScale,
                    action: {}
                )
                let segmentHost = NSHostingView(rootView: segment)
                let toolbarButtonHost = NSHostingView(rootView: toolbarButton)

                XCTAssertEqual(
                    segmentHost.fittingSize.width,
                    toolbarButtonHost.fittingSize.width,
                    accuracy: 0.01,
                    "Segment width diverged from toolbar buttons at zoom \(zoomScale)"
                )
                XCTAssertLessThan(
                    segmentHost.fittingSize.height,
                    toolbarButtonHost.fittingSize.height,
                    "Reference segments must remain 24pt high inside the 28pt shell"
                )
            }
        }
    }

    /// design.md §5.1: one fill at a time. Pressed, or open while its menu or popover shows, wins over
    /// on, and on over hover; a search option that is on shows it in its glyph alone; a disabled button
    /// is an `ink4` glyph and nothing else, whatever its state.
    func testAnIconButtonsFillAndGlyphFollowItsState() {
        typealias State = (active: Bool, open: Bool, drawsActive: Bool, hovered: Bool, pressed: Bool, disabled: Bool)
        let rows: [(name: String, state: State, fill: MonknotIconButton.Fill?)] = [
            ("at rest", (false, false, true, false, false, false), nil),
            ("hovered", (false, false, true, true, false, false), .hover),
            ("pressed", (false, false, true, true, true, false), .pressed),
            ("on", (true, false, true, false, false, false), .on),
            ("on and pressed", (true, false, true, false, true, false), .pressed),
            ("open", (false, true, true, false, false, false), .pressed),
            ("on, open and hovered", (true, true, true, true, false, false), .pressed),
            ("a search option that is on", (true, false, false, false, false, false), nil),
            ("a search option that is on, hovered", (true, false, false, true, false, false), .hover),
            ("disabled", (false, false, true, true, true, true), nil),
            ("disabled while on", (true, false, true, true, true, true), nil),
            ("disabled while open", (false, true, true, false, false, true), nil),
        ]
        for row in rows {
            let state = row.state
            XCTAssertEqual(MonknotIconButton.fill(
                isActive: state.active, isOpen: state.open, drawsActiveBackground: state.drawsActive,
                isHovered: state.hovered, isPressed: state.pressed, isDisabled: state.disabled
            ), row.fill, row.name)
            for theme in [AppTheme.defaultLight, .defaultDark] {
                let glyph = MonknotIconButton.iconColor(
                    theme: theme, isActive: state.active, isOpen: state.open, isHovered: state.hovered, isDisabled: state.disabled
                )
                if state.disabled {
                    XCTAssertEqual(glyph, theme.disabledForegroundColor, row.name)
                } else if state.open {
                    XCTAssertEqual(glyph, theme.foregroundColor, row.name)
                } else if row.name == "at rest" {
                    XCTAssertEqual(glyph, theme.tertiaryForegroundColor, row.name)
                }
            }
        }
    }

    func testSharedShortcutLabelKeepsModifierClustersAtOneReadableHeight() {
        let shortcuts = ["⇧⌘F", "⌘,", "⌃⌘T"]

        XCTAssertEqual(MonknotShortcutLabel.fontSizeBase, 12)
        XCTAssertEqual(MonknotShortcutLabel.fontWeight, .regular)
        XCTAssertEqual(MonknotShortcutLabel.fontDesign, .rounded)

        for theme in [AppTheme.defaultLight, AppTheme.defaultDark] {
            for zoomScale in [1.0, WorkspaceZoomPolicy.maximum] {
                let heights = shortcuts.map { shortcut in
                    NSHostingView(rootView: MonknotShortcutLabel(
                        shortcut: shortcut,
                        theme: theme,
                        zoomScale: zoomScale
                    )).fittingSize.height
                }
                let minimumHeight = MonknotMetrics.interfaceText(
                    MonknotShortcutLabel.fontSizeBase,
                    theme: theme,
                    zoomScale: zoomScale
                )

                XCTAssertEqual(
                    heights.max() ?? 0,
                    heights.min() ?? 0,
                    accuracy: 0.01
                )
                XCTAssertGreaterThanOrEqual(heights[0], minimumHeight)
            }
        }
    }

    /// Close in an overlay's header is the small icon button (design.md §5.1), 11 from the top and
    /// trailing edges of the 44 header.
    func testCommandOverlayCloseIsTheSmallIconButton() {
        for theme in [AppTheme.defaultLight, AppTheme.defaultDark] {
            let size = NSHostingView(rootView: MonknotCommandOverlayCloseButton(
                theme: theme,
                zoomScale: 1,
                close: {}
            )).fittingSize

            XCTAssertEqual(size.width, 22, accuracy: 0.01)
            XCTAssertEqual(size.height, 22, accuracy: 0.01)
        }
    }

    func testCommandOverlayPanelFitsItsRowsHeaderAndFooter() {
        let theme = AppTheme.defaultDark
        // 44 header + 1 rule + three 34 menu rows 1 apart + the menu's 6 inset above and below + the
        // menu's 32 footer (its rule is drawn inside it). Summed in parts: one long sum of literals is
        // more than Swift 6.2 type-checks.
        let header: CGFloat = 44 + 1
        let threeRowMenu: CGFloat = 3 * 34 + 2 + 12
        let threeRows = header + threeRowMenu + 32
        XCTAssertEqual(
            MonknotCommandOverlayMetrics.panelHeight(rows: 3, hasFooter: true, theme: theme, zoomScale: 1),
            threeRows,
            accuracy: 0.01
        )
        // At most eight rows show (8 × 34 + 7 × 1 + 12); the rest scroll.
        let eightRowMenu: CGFloat = 8 * 34 + 7 + 12
        let eightRows = header + eightRowMenu
        XCTAssertEqual(
            MonknotCommandOverlayMetrics.panelHeight(rows: 20, hasFooter: false, theme: theme, zoomScale: 1),
            eightRows,
            accuracy: 0.01
        )
    }

    /// The titlebar's parts are one 44 pt band and a card's bar is 40 (design.md §10.1, §10.6), at
    /// every zoom, whatever they hold.
    func testEveryBarKeepsItsHeightAtEveryZoom() {
        let theme = AppTheme.defaultDark
        let sessions = TerminalSessionCollectionStore()
        let tab = WorkspaceTabItem(documentID: "/README.md", displayName: "README.md", relativePath: "README.md", kind: .markdown)

        for zoom in WorkspaceZoomPolicy.supportedLevels {
            func topBar(isSidebarVisible: Bool) -> some View {
                TopNavigationBar(
                    editorMode: .constant(.source),
                    isSplitViewEnabled: .constant(false),
                    selectedDocument: nil,
                    isBusy: false,
                    isDocumentLoading: false,
                    isSaving: false,
                    theme: theme,
                    zoomScale: zoom,
                    isTerminalPresented: true,
                    isSidebarVisible: isSidebarVisible,
                    toggleTerminal: {},
                    toggleSidebar: {},
                    toggleSplitView: {},
                    documentSearch: .constant(DocumentSearchState()),
                    searchOptions: .constant(MonknotSearchOptions()),
                    dismissDocumentSearch: {},
                    documentSearchFocusChanged: { _ in },
                    tabs: [],
                    activeTabID: nil,
                    missingTabIDs: [],
                    saveState: { _ in .clean },
                    selectTab: { _ in },
                    closeTab: { _ in },
                    togglePinTab: { _ in },
                    reorderTab: { _, _ in }
                )
            }
            let bars: [(name: String, view: AnyView, height: CGFloat)] = [
                ("titlebar", AnyView(topBar(isSidebarVisible: false).frame(width: 2_000)), 44),
                ("titlebar beside the sidebar", AnyView(topBar(isSidebarVisible: true).frame(width: 2_000)), 44),
                ("Back and Forward", AnyView(WindowNavigationControls(
                    navigateBack: {}, navigateForward: {}, canNavigateBack: true, canNavigateForward: true, theme: theme, zoomScale: zoom
                )), 44),
                ("tabs", AnyView(DocumentTabBar(
                    tabs: [tab],
                    selectedDocumentID: tab.documentID,
                    missingDocumentIDs: [],
                    theme: theme,
                    zoomScale: zoom,
                    isDisabled: false,
                    saveState: { _ in .clean },
                    selectTab: { _ in },
                    closeTab: { _ in },
                    togglePin: { _ in },
                    reorderTab: { _, _ in }
                ).frame(width: 600)), 44),
                ("the terminal's bar", AnyView(TerminalDrawerChromeRow(
                    sessions: sessions, workingDirectory: nil, theme: theme, zoomScale: zoom, close: {}
                ).frame(width: 420)), 40),
            ]
            for bar in bars {
                XCTAssertEqual(
                    NSHostingView(rootView: bar.view).fittingSize.height,
                    (bar.height * CGFloat(zoom)).rounded(),
                    accuracy: 0.01,
                    "\(bar.name) at zoom \(zoom)"
                )
            }
        }
    }
}
