import Combine
import MonknotCore
import Sparkle
import SwiftUI

enum VisualExternalChangeReviewPreference {
    static let key = "Monknot.visualExternalChangeReview"
    static let defaultValue = true
}

@MainActor
final class SparkleUpdateSettings: ObservableObject {
    private let updater: SPUUpdater
    private var cancellables: Set<AnyCancellable> = []

    var automaticallyChecksForUpdates: Bool {
        get { updater.automaticallyChecksForUpdates }
        set { updater.automaticallyChecksForUpdates = newValue }
    }

    var automaticallyDownloadsUpdates: Bool {
        get { updater.automaticallyDownloadsUpdates }
        set { updater.automaticallyDownloadsUpdates = newValue }
    }

    var canChangeAutomaticallyDownloadsUpdates: Bool {
        updater.automaticallyChecksForUpdates && updater.allowsAutomaticUpdates
    }

    init(updater: SPUUpdater) {
        self.updater = updater

        updater.publisher(for: \.automaticallyChecksForUpdates, options: [.new])
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        updater.publisher(for: \.automaticallyDownloadsUpdates, options: [.new])
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        updater.publisher(for: \.allowsAutomaticUpdates, options: [.new])
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
    }
}

struct GeneralSettingsView: View {
    let uiTheme: AppTheme
    let zoomScale: Double
    @StateObject private var updateSettings: SparkleUpdateSettings
    @StoredPreference("Monknot.usePointerCursors") private var usePointerCursors = false
    @StoredPreference("Monknot.reopenLastWorkspace") private var reopenLastWorkspace = true
    @StoredPreference(VisualExternalChangeReviewPreference.key)
    private var visualExternalChangeReviewEnabled = VisualExternalChangeReviewPreference.defaultValue
    @StoredPreference("Monknot.fontSmoothing") private var fontSmoothing = true
    @StoredPreference(ContentWidthPreference.key) private var contentWidthPercent = ContentWidthPreference.initialValue()
    @StoredPreference(TerminalWorkingDirectoryPreference.key)
    private var terminalWorkingDirectory = TerminalWorkingDirectoryPreference.defaultValue.rawValue

    @MainActor
    init(uiTheme: AppTheme, zoomScale: Double, updater: SPUUpdater) {
        self.uiTheme = uiTheme
        self.zoomScale = zoomScale
        _updateSettings = StateObject(
            wrappedValue: SparkleUpdateSettings(updater: updater)
        )
    }

    var body: some View {
        SettingsPage(theme: uiTheme, zoomScale: zoomScale) {
            SettingsGroupCard(theme: uiTheme, zoomScale: zoomScale) {
                SettingsToggleRow(
                    theme: uiTheme,
                    zoomScale: zoomScale,
                    title: "Pointing hand over buttons",
                    isOn: $usePointerCursors
                )

                SettingsToggleRow(
                    theme: uiTheme,
                    zoomScale: zoomScale,
                    title: "Reopen last workspace",
                    isOn: $reopenLastWorkspace
                )

                SettingsToggleRow(
                    theme: uiTheme,
                    zoomScale: zoomScale,
                    title: "Review changes made outside Monknot",
                    detail: "Compare both versions before you keep one",
                    isOn: $visualExternalChangeReviewEnabled
                )

                SettingsToggleRow(
                    theme: uiTheme,
                    zoomScale: zoomScale,
                    title: "Font smoothing",
                    showsDivider: false,
                    isOn: $fontSmoothing
                )
            }

            SettingsGroupGap(theme: uiTheme, zoomScale: zoomScale)
            SettingsGroupCard(theme: uiTheme, zoomScale: zoomScale) {
                SettingsToggleRow(
                    theme: uiTheme,
                    zoomScale: zoomScale,
                    title: "Automatically check for updates",
                    isOn: Binding(
                        get: { updateSettings.automaticallyChecksForUpdates },
                        set: { updateSettings.automaticallyChecksForUpdates = $0 }
                    )
                )

                SettingsToggleRow(
                    theme: uiTheme,
                    zoomScale: zoomScale,
                    title: "Automatically download updates",
                    showsDivider: false,
                    isDisabled: !updateSettings.canChangeAutomaticallyDownloadsUpdates,
                    isOn: Binding(
                        get: { updateSettings.automaticallyDownloadsUpdates },
                        set: { updateSettings.automaticallyDownloadsUpdates = $0 }
                    )
                )
            }

            SettingsGroupGap(theme: uiTheme, zoomScale: zoomScale)
            SettingsGroupCard(theme: uiTheme, zoomScale: zoomScale) {
                SettingsSliderRow(
                    theme: uiTheme,
                    zoomScale: zoomScale,
                    title: "Content width",
                    value: $contentWidthPercent,
                    range: ContentWidthPreference.allowedRange,
                    suffix: "%"
                )

                SettingsRow(
                    theme: uiTheme,
                    zoomScale: zoomScale,
                    title: "New terminals start in",
                    showsDivider: false
                ) {
                    MonknotPopUpButton(
                        label: "New terminals start in",
                        selection: $terminalWorkingDirectory,
                        items: TerminalWorkingDirectoryPreference.allCases.map {
                            MonknotPopUpItem(id: $0.rawValue, title: $0.title)
                        },
                        theme: uiTheme,
                        zoomScale: zoomScale
                    )
                }
            }
        }
    }
}
