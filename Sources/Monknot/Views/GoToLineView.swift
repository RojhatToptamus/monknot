import MonknotCore
import SwiftUI

struct GoToLineView: View {
    let theme: AppTheme
    let zoomScale: Double
    let close: () -> Void
    let go: (String) -> String?

    @State private var input = ""
    @State private var errorMessage: String?
    @FocusState private var isInputFocused: Bool

    private func scaled(_ base: CGFloat) -> CGFloat {
        MonknotMetrics.interfaceDensity(base, theme: theme, zoomScale: zoomScale)
    }

    var body: some View {
        MonknotCommandOverlay(
            theme: theme,
            zoomScale: zoomScale,
            panelHeight: scaled(
                MonknotCommandOverlayMetrics.headerHeightBase
                    + (errorMessage == nil ? 0 : MonknotCommandOverlayMetrics.noteHeightBase)
            ),
            close: close
        ) {
            VStack(spacing: 0) {
                MonknotCommandOverlayField(
                    icon: .goToLine,
                    placeholder: "Line or line:column",
                    text: $input,
                    isFocused: $isInputFocused,
                    theme: theme,
                    zoomScale: zoomScale,
                    accessibilityHint: "Line and column numbers start at 1",
                    submit: submit,
                    close: close
                )

                if let errorMessage {
                    Text(errorMessage)
                        .font(MonknotTypography.rowDetail(theme: theme, zoomScale: zoomScale))
                        .foregroundStyle(theme.dangerColor)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, scaled(MonknotCommandOverlayMetrics.contentInsetBase))
                        .frame(height: scaled(MonknotCommandOverlayMetrics.noteHeightBase))
                        .overlay(alignment: .top) {
                            MonknotCommandOverlaySeparator(theme: theme)
                        }
                        .accessibilityLabel("Go to line error: \(errorMessage)")
                }
            }
        }
        .onAppear {
            DispatchQueue.main.async {
                isInputFocused = true
            }
        }
    }

    private func submit() {
        errorMessage = go(input)
    }
}
