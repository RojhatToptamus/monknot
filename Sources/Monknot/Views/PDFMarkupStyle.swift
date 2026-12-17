import AppKit
import MonknotCore
import SwiftUI

/// A colour markup is drawn in. Its name is for VoiceOver and the tooltip: the colour shows itself.
struct PDFAnnotationPaletteColor: Identifiable, Equatable {
    let id: String
    let name: String
    let hex: String

    var color: Color {
        Color(hex: hex)
    }

    var nsColor: NSColor {
        NSColor(hex: hex)
    }

    static let yellow = PDFAnnotationPaletteColor(id: "yellow", name: "Yellow", hex: "#ffd84d")
    static let green = PDFAnnotationPaletteColor(id: "green", name: "Green", hex: "#76d672")
    static let blue = PDFAnnotationPaletteColor(id: "blue", name: "Blue", hex: "#66b8ff")
    static let pink = PDFAnnotationPaletteColor(id: "pink", name: "Pink", hex: "#ff6fae")
    static let red = PDFAnnotationPaletteColor(id: "red", name: "Red", hex: "#ef5350")
    static let graphite = PDFAnnotationPaletteColor(id: "graphite", name: "Graphite", hex: "#d8dee9")

    static let all: [PDFAnnotationPaletteColor] = [.yellow, .green, .blue, .pink, .red, .graphite]
}

/// The PDF and image bar's markup style (design.md §10.7a): a pop-up showing the colour, which opens
/// the colours in a row and, while drawing, the stroke's width below them.
struct PDFMarkupStyleButton: View {
    @Binding var color: PDFAnnotationPaletteColor
    /// Nil where markup has no stroke: a highlight, an underline.
    let strokeWidth: Binding<Double>?
    @Binding var isPresented: Bool
    let theme: AppTheme
    let zoomScale: Double

    @State private var isHovered = false
    @State private var isPressed = false
    @FocusState private var isFocused: Bool
    @Environment(\.isEnabled) private var isEnabled

    private var label: String {
        strokeWidth == nil ? "Markup Color" : "Color and Stroke Width"
    }

    private var listRows: [MonknotPopoverListRow] {
        PDFAnnotationPaletteColor.all.map { option in
            MonknotPopoverListRow(id: option.id, title: option.name, choose: { color = option })
        }
    }

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            MonknotPopUpLabel(
                theme: theme,
                zoomScale: zoomScale,
                isHovered: isHovered,
                isOpen: isPresented || isPressed,
                leadingPaddingBase: 8
            ) {
                MonknotColorSwatch(color: color.color, theme: theme, zoomScale: zoomScale)
            }
            .monknotFocusRing(
                isVisible: isFocused && isEnabled,
                cornerRadius: theme.chromeRadius(MonknotMetrics.iconCornerRadiusBase, zoomScale: zoomScale),
                theme: theme
            )
        }
        .buttonStyle(MonknotPressTrackingButtonStyle(isPressed: $isPressed))
        .focusable(isEnabled && NSApp.isFullKeyboardAccessEnabled)
        .focused($isFocused)
        .focusEffectDisabled()
        .fixedSize()
        .onHover { isHovered = $0 }
        .help(label)
        .accessibilityLabel(label)
        .accessibilityValue(strokeWidth.map { "\(color.name), \(Int($0.wrappedValue)) points" } ?? color.name)
        .monknotPointerCursor(enabled: isEnabled)
        .monknotPopover(
            isPresented: $isPresented,
            label: label,
            contentKind: .strip,
            listRows: listRows,
            theme: theme,
            zoomScale: zoomScale
        ) {
            PDFMarkupStylePopover(
                color: $color,
                strokeWidth: strokeWidth,
                close: { isPresented = false },
                theme: theme,
                zoomScale: zoomScale
            )
        }
    }
}

/// The colours side by side, the current one ringed, and for a drawing tool its stroke, shown as it
/// draws, beside the slider that sets it.
struct PDFMarkupStylePopover: View {
    @Binding var color: PDFAnnotationPaletteColor
    let strokeWidth: Binding<Double>?
    let close: () -> Void
    let theme: AppTheme
    let zoomScale: Double
    @EnvironmentObject private var list: MonknotPopoverListModel
    @FocusState private var focusedColor: String?
    @State private var isSliderFocused = false

    private func scaled(_ base: CGFloat) -> CGFloat {
        MonknotMetrics.interfaceDensity(base, theme: theme, zoomScale: zoomScale)
    }

    var body: some View {
        VStack(spacing: scaled(6)) {
            HStack(spacing: scaled(MonknotMetrics.barItemGapBase)) {
                ForEach(PDFAnnotationPaletteColor.all) { option in
                    swatch(option)
                }
            }

            if let strokeWidth {
                HStack(spacing: scaled(10)) {
                    Capsule()
                        .fill(color.color)
                        .frame(width: scaled(28), height: CGFloat(strokeWidth.wrappedValue) * CGFloat(zoomScale))
                        .frame(height: scaled(10))
                        .accessibilityHidden(true)
                    MonknotSlider(
                        title: "Stroke Width",
                        value: strokeWidth,
                        range: 1...10,
                        step: 1,
                        valueDescription: "\(Int(strokeWidth.wrappedValue)) points",
                        onFocusChange: { isSliderFocused = $0 },
                        theme: theme,
                        zoomScale: zoomScale
                    )
                    .help("\(Int(strokeWidth.wrappedValue)) pt")
                }
                .padding(.horizontal, scaled(5))
                .padding(.bottom, scaled(2))
            }
        }
        .padding(scaled(MonknotMetrics.menuListInsetBase))
        .fixedSize(horizontal: true, vertical: true)
        .onChange(of: focusedColor) { _, _ in reportFocus() }
        .onChange(of: isSliderFocused) { _, _ in reportFocus() }
    }

    private func reportFocus() {
        list.focusMoved(to: focusedColor.map { .row($0) } ?? (isSliderFocused ? .control : nil))
    }

    private func swatch(_ option: PDFAnnotationPaletteColor) -> some View {
        let isCurrent = option == color
        return Button {
            color = option
            // With a stroke to set, the popover stays for it.
            if strokeWidth == nil { close() }
        } label: {
            Circle()
                .fill(option.color)
                .overlay { Circle().strokeBorder(theme.borderColor, lineWidth: 1) }
                .frame(width: scaled(16), height: scaled(16))
                .overlay {
                    Circle()
                        .stroke(theme.foregroundColor, lineWidth: 1.5)
                        .padding(-scaled(3))
                        .opacity(isCurrent ? 1 : 0)
                }
                .frame(width: scaled(MonknotMetrics.iconButtonSizeBase), height: scaled(MonknotMetrics.iconButtonSizeBase))
                .background(
                    list.highlighted == option.id ? theme.chromeSelectedFillColor : .clear,
                    in: RoundedRectangle(cornerRadius: theme.chromeRadius(MonknotMetrics.iconCornerRadiusBase, zoomScale: zoomScale))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focused($focusedColor, equals: option.id)
        .focusEffectDisabled()
        .monknotPopoverListHover(option.id, in: list)
        .help(option.name)
        .accessibilityLabel(option.name)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
        .monknotPointerCursor()
    }
}
