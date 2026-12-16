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

    func testIconButtonsFillOnlyWhileEnabledAndPressedReplacesHover() {
        func fill(active: Bool = false, drawsActive: Bool = true, hovered: Bool = false, pressed: Bool = false, disabled: Bool = false) -> MonknotIconButton.Fill? {
            MonknotIconButton.fill(
                isActive: active,
                drawsActiveBackground: drawsActive,
                isHovered: hovered,
                isPressed: pressed,
                isDisabled: disabled
            )
        }

        XCTAssertNil(fill(), "Idle controls must not create a background")
        XCTAssertNil(fill(hovered: true, pressed: true, disabled: true), "Disabled controls never fill")
        XCTAssertEqual(fill(hovered: true), .hover)
        // design.md §5.1: pressed is its own fill, replacing hover rather than stacking on it.
        XCTAssertEqual(fill(hovered: true, pressed: true), .pressed)
        XCTAssertEqual(fill(active: true), .on, "A control that is on takes the neutral on fill, never accent")
        XCTAssertEqual(fill(active: true, pressed: true), .pressed)
    }

    func testSearchOptionButtonsUseAccentOnlyActiveAppearance() {
        XCTAssertNil(
            MonknotIconButton.fill(isActive: true, drawsActiveBackground: false, isHovered: false, isPressed: false, isDisabled: false),
            "An active search option must remain unfilled at rest"
        )
        XCTAssertEqual(
            MonknotIconButton.fill(isActive: true, drawsActiveBackground: false, isHovered: true, isPressed: false, isDisabled: false),
            .hover,
            "An active search option must use the standard hover surface"
        )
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

    func testTopNavigationControlsUseSharedChromeHeightAcrossSidebarStatesAndZooms() {
        let theme = AppTheme.defaultDark

        for zoomScale in WorkspaceZoomPolicy.supportedLevels {

            for isSidebarVisible in [false, true] {
                let topBar = TopNavigationBar(
                    editorMode: .constant(.source),
                    isSplitViewEnabled: .constant(false),
                    selectedDocument: nil,
                    isBusy: false,
                    isDocumentLoading: false,
                    isSaving: false,
                    theme: theme,
                    zoomScale: zoomScale,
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
                let host = NSHostingView(rootView: topBar.frame(width: 2_000))

                XCTAssertEqual(
                    host.fittingSize.height,
                    MonknotMetrics.chromeHeight(theme: theme, zoomScale: zoomScale),
                    accuracy: 0.01,
                    "Top bar height drifted at zoom \(zoomScale), sidebar visible: \(isSidebarVisible)"
                )
            }
        }
    }
}
