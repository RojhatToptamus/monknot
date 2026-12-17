import AppKit
import MonknotCore
import SwiftUI

/// Settings › Workspaces (design.md §12): the saved folders in the order the switcher and ⌃⌘1–9 have
/// them. A row drags to a new place, its name is edited where it stands, and Remove takes its shortcut's
/// place under the pointer. Revert puts the list back as the page found it.
struct WorkspacesSettingsView: View {
    @ObservedObject var workspaceLibrary: WorkspaceLibraryStore
    let uiTheme: AppTheme
    let zoomScale: Double
    @State private var originalEntries: [SavedWorkspaceEntry]?
    @State private var drag: Drag?
    @State private var revertSerial: UInt = 0

    private static let rowHeightBase: CGFloat = 52

    /// A row on the move: the list shows it at `index` at once, and saves it there when it is let go.
    private struct Drag {
        let id: UUID
        let startIndex: Int
        var index: Int
        var distance: CGFloat
    }

    private func scaled(_ base: CGFloat) -> CGFloat {
        MonknotMetrics.interfaceDensity(base, theme: uiTheme, zoomScale: zoomScale)
    }

    private var rowHeight: CGFloat { scaled(Self.rowHeightBase) }

    private var entries: [SavedWorkspaceEntry] {
        var entries = workspaceLibrary.entries
        if let drag, let current = entries.firstIndex(where: { $0.id == drag.id }) {
            entries.insert(entries.remove(at: current), at: min(drag.index, entries.count))
        }
        return entries
    }

    private var isEdited: Bool {
        originalEntries.map { $0 != workspaceLibrary.entries } ?? false
    }

    var body: some View {
        SettingsPage(theme: uiTheme, zoomScale: zoomScale) {
            if !workspaceLibrary.entries.isEmpty {
                SettingsGroupCard(theme: uiTheme, zoomScale: zoomScale) {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                        row(entry, at: index)
                    }
                }
            }

            HStack(spacing: scaled(8)) {
                MonknotActionButton(
                    title: "Add Workspace…",
                    role: .secondary,
                    theme: uiTheme,
                    zoomScale: zoomScale,
                    size: .bar,
                    action: addWorkspaces
                )
                Spacer(minLength: 0)
                MonknotActionButton(
                    title: "Revert",
                    role: .quiet,
                    theme: uiTheme,
                    zoomScale: zoomScale,
                    size: .bar
                ) {
                    guard let originalEntries else { return }
                    workspaceLibrary.replaceEntries(originalEntries)
                    revertSerial &+= 1
                }
                .opacity(isEdited ? 1 : 0)
                .allowsHitTesting(isEdited)
                .accessibilityHidden(!isEdited)
            }
            .padding(.top, workspaceLibrary.entries.isEmpty ? 0 : scaled(12))
        }
        .onAppear {
            if originalEntries == nil {
                originalEntries = workspaceLibrary.entries
            }
        }
    }

    private func row(_ entry: SavedWorkspaceEntry, at index: Int) -> some View {
        let isDragged = drag?.id == entry.id
        return WorkspaceSettingsRow(
            entry: entry,
            shortcut: index < 9 ? "⌃⌘\(index + 1)" : nil,
            isDragged: isDragged,
            isAnotherDragged: drag != nil && !isDragged,
            showsDivider: index < entries.count - 1 && !isDragged,
            revertSerial: revertSerial,
            theme: uiTheme,
            zoomScale: zoomScale,
            rename: { workspaceLibrary.rename(id: entry.id, to: $0) },
            move: { offset in move(entry.id, to: index + offset) },
            remove: { workspaceLibrary.remove(id: entry.id) }
        )
        .frame(height: rowHeight)
        .offset(y: isDragged ? dragOffset : 0)
        .zIndex(isDragged ? 1 : 0)
        .gesture(
            DragGesture(minimumDistance: 4, coordinateSpace: .global)
                .onChanged { follow(entry.id, distance: $0.translation.height) }
                .onEnded { _ in endDrag() }
        )
    }

    /// Where the dragged row is, from its place in the list as it stands now.
    private var dragOffset: CGFloat {
        guard let drag else { return 0 }
        let last = CGFloat(workspaceLibrary.entries.count - 1)
        let y = min(max(CGFloat(drag.startIndex) * rowHeight + drag.distance, 0), last * rowHeight)
        return y - CGFloat(drag.index) * rowHeight
    }

    private func follow(_ id: UUID, distance: CGFloat) {
        if drag?.id != id {
            guard let index = workspaceLibrary.entries.firstIndex(where: { $0.id == id }) else { return }
            NSApp.keyWindow?.makeFirstResponder(nil)
            drag = Drag(id: id, startIndex: index, index: index, distance: 0)
        }
        guard var next = drag else { return }
        next.distance = distance
        next.index = Self.index(from: next.startIndex, movedBy: distance, rowHeight: rowHeight, count: workspaceLibrary.entries.count)
        drag = next
    }

    /// The place a row dragged `distance` from `start` takes: the one it covers most of.
    static func index(from start: Int, movedBy distance: CGFloat, rowHeight: CGFloat, count: Int) -> Int {
        guard count > 0, rowHeight > 0 else { return start }
        return min(count - 1, max(0, start + Int((distance / rowHeight).rounded())))
    }

    private func endDrag() {
        guard let drag else { return }
        if drag.index != drag.startIndex {
            workspaceLibrary.move(id: drag.id, to: drag.index)
        }
        self.drag = nil
    }

    private func move(_ id: UUID, to index: Int) {
        guard workspaceLibrary.entries.indices.contains(index) else { return }
        workspaceLibrary.move(id: id, to: index)
    }

    private func addWorkspaces() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Add"
        guard panel.runModal() == .OK else { return }
        panel.urls.forEach { workspaceLibrary.add($0) }
    }
}

private struct WorkspaceSettingsRow: View {
    let entry: SavedWorkspaceEntry
    let shortcut: String?
    let isDragged: Bool
    let isAnotherDragged: Bool
    let showsDivider: Bool
    let revertSerial: UInt
    let theme: AppTheme
    let zoomScale: Double
    let rename: (String) -> Void
    /// Moves the row this many places down, or up.
    let move: (Int) -> Void
    let remove: () -> Void
    @State private var name = ""
    @State private var isHovered = false
    @State private var isNameHovered = false
    @State private var isRemoveFocused = false
    @FocusState private var isNameFocused: Bool
    @FocusState private var isGripFocused: Bool

    private func scaled(_ base: CGFloat) -> CGFloat {
        MonknotMetrics.interfaceDensity(base, theme: theme, zoomScale: zoomScale)
    }

    private var isRaised: Bool { isDragged || (isHovered && !isAnotherDragged) }

    var body: some View {
        HStack(spacing: scaled(12)) {
            grip

            VStack(alignment: .leading, spacing: scaled(1)) {
                nameField
                Text((entry.path as NSString).abbreviatingWithTildeInPath)
                    .font(MonknotTypography.rowDetail(theme: theme, zoomScale: zoomScale))
                    .foregroundStyle(theme.tertiaryForegroundColor)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(entry.path)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            trailing
        }
        .padding(.horizontal, scaled(SettingsRow<EmptyView>.horizontalPaddingBase))
        .frame(maxHeight: .infinity)
        .background {
            // Lifted off the list while it moves, as the sidebar's dragged copy is.
            if isDragged {
                Color.clear.monknotFloatingSurface(
                    .e2,
                    cornerRadius: theme.chromeRadius(MonknotMetrics.iconCornerRadiusBase, zoomScale: zoomScale),
                    fill: theme.elevatedSurfaceColor,
                    theme: theme
                )
            }
        }
        .overlay(alignment: .bottom) {
            if showsDivider {
                Rectangle()
                    .fill(theme.separatorColor)
                    .frame(height: 1)
                    .padding(.leading, scaled(SettingsRow<EmptyView>.horizontalPaddingBase))
            }
        }
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onAppear { name = entry.displayName }
        .onChange(of: entry.displayName) { _, displayName in
            if !isNameFocused { name = displayName }
        }
        .onChange(of: revertSerial) { _, _ in
            isNameFocused = false
            name = entry.displayName
        }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Move Up") { move(-1) }
        .accessibilityAction(named: "Move Down") { move(1) }
        .accessibilityAction(named: "Remove", remove)
    }

    /// The monogram, and in its place under the pointer the grip that says the row drags. With Full
    /// Keyboard Access it takes focus, and ↑ and ↓ move the row.
    private var grip: some View {
        ZStack {
            MonknotMonogram(name: entry.displayName, size: .large, isCurrent: false, theme: theme, zoomScale: zoomScale)
                .monknotStateOpacity(isRaised || isGripFocused ? 0 : 1)
            MonknotGlyph(icon: .grip, size: .small, theme: theme, zoomScale: zoomScale)
                .foregroundStyle(theme.tertiaryForegroundColor)
                .monknotStateOpacity(isRaised || isGripFocused ? 1 : 0)
        }
        .monknotFocusRing(
            isVisible: isGripFocused,
            cornerRadius: theme.chromeRadius(MonknotMetrics.iconCornerRadiusBase, zoomScale: zoomScale),
            theme: theme
        )
        .focusable(NSApp.isFullKeyboardAccessEnabled)
        .focused($isGripFocused)
        .focusEffectDisabled()
        .onMoveCommand { direction in
            switch direction {
            case .up: move(-1)
            case .down: move(1)
            default: break
            }
        }
        .accessibilityHidden(true)
    }

    /// The name as text, which a click edits where it stands. It is as wide as the name, so the rest of
    /// the row drags.
    private var nameField: some View {
        Text(name.isEmpty ? " " : name)
            .lineLimit(1)
            .opacity(0)
            .padding(.trailing, scaled(6))
            .overlay {
                TextField("Name", text: $name)
                    .textFieldStyle(.plain)
                    .focused($isNameFocused)
                    .foregroundStyle(theme.foregroundColor)
                    .onSubmit { isNameFocused = false }
            }
            .font(MonknotTypography.rowTitle(theme: theme, zoomScale: zoomScale))
            .padding(.horizontal, scaled(6))
            .padding(.vertical, scaled(2))
            .background {
                RoundedRectangle(cornerRadius: theme.chromeRadius(6, zoomScale: zoomScale))
                    .monknotStateStyle(isNameFocused || (isNameHovered && !isDragged) ? theme.hoverFillColor : .clear)
            }
            .padding(.leading, -scaled(6))
            .onHover { isNameHovered = $0 }
            .onChange(of: name) { _, name in
                if isNameFocused { rename(name) }
            }
            .onChange(of: isNameFocused) { _, isFocused in
                // An empty name goes back to the folder's.
                if !isFocused { name = entry.displayName }
            }
            .accessibilityLabel("Name of \(entry.displayName)")
    }

    private var trailing: some View {
        let showsRemove = (isHovered && !isDragged && !isAnotherDragged) || isRemoveFocused
        return ZStack(alignment: .trailing) {
            if let shortcut {
                MonknotShortcutLabel(shortcut: shortcut, theme: theme, zoomScale: zoomScale)
                    .monknotStateOpacity(showsRemove ? 0 : 1)
            }
            MonknotIconButton(
                icon: .close,
                label: "Remove \(entry.displayName)",
                theme: theme,
                zoomScale: zoomScale,
                size: .small,
                onFocusChange: { isRemoveFocused = $0 },
                action: remove
            )
            // Its glyph ends where the shortcut's last character does.
            .offset(x: scaled(4))
            .monknotStateOpacity(showsRemove ? 1 : 0)
            .allowsHitTesting(showsRemove)
        }
    }
}
