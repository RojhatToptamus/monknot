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
            SettingsSectionHeader(theme: uiTheme, zoomScale: zoomScale, title: "Behavior", isFirst: true)
            SettingsGroupCard(theme: uiTheme, zoomScale: zoomScale) {
                SettingsToggleRow(
                    theme: uiTheme,
                    zoomScale: zoomScale,
                    title: "Pointing hand over buttons",
                    detail: "As on web pages; Mac apps keep the arrow",
                    isOn: $usePointerCursors
                )

                SettingsToggleRow(
                    theme: uiTheme,
                    zoomScale: zoomScale,
                    title: "Reopen last workspace on launch",
                    isOn: $reopenLastWorkspace
                )

                SettingsToggleRow(
                    theme: uiTheme,
                    zoomScale: zoomScale,
                    title: "Review changes made outside Monknot",
                    detail: "Compare both versions of an unsaved file before you keep one",
                    isOn: $visualExternalChangeReviewEnabled
                )

                SettingsToggleRow(
                    theme: uiTheme,
                    zoomScale: zoomScale,
                    title: "Font smoothing",
                    detail: "Smooth the edges of text in documents and the terminal",
                    showsDivider: false,
                    isOn: $fontSmoothing
                )
            }

            SettingsSectionHeader(theme: uiTheme, zoomScale: zoomScale, title: "Updates")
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

            SettingsSectionHeader(theme: uiTheme, zoomScale: zoomScale, title: "Reading")
            SettingsGroupCard(theme: uiTheme, zoomScale: zoomScale) {
                SettingsSliderRow(
                    theme: uiTheme,
                    zoomScale: zoomScale,
                    title: "Content width",
                    detail: "How wide text runs; 100% fills the pane",
                    showsDivider: false,
                    value: $contentWidthPercent,
                    range: ContentWidthPreference.allowedRange,
                    suffix: "%"
                )

            }

            SettingsSectionHeader(theme: uiTheme, zoomScale: zoomScale, title: "Terminal")
            SettingsGroupCard(theme: uiTheme, zoomScale: zoomScale) {
                SettingsRow(
                    theme: uiTheme,
                    zoomScale: zoomScale,
                    title: "Working directory",
                    detail: "Where a new terminal starts",
                    showsDivider: false
                ) {
                    MonknotPopUpButton(
                        label: "Terminal working directory",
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
