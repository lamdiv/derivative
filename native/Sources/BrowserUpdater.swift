import AppKit
import Combine
import Sparkle
import SwiftUI

@MainActor final class BrowserUpdater: NSObject, ObservableObject, SPUUpdaterDelegate, SPUStandardUserDriverDelegate, NSMenuItemValidation {
    static let shared = BrowserUpdater()
    @Published private(set) var canCheck = false
    @Published private(set) var automaticChecks = false
    @Published private(set) var automaticDownloads = false
    /// A newer version the feed offers; drives the sidebar's Update button.
    @Published var availableVersion: String?
    /// Already downloaded and waiting: the button restarts into it.
    @Published private(set) var readyToInstall = false
    private var installNow: (() -> Void)?
    private var controller: SPUStandardUpdaterController!
    private var started = false

    private override init() {
        super.init()
        controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: self)
        let updater = controller.updater
        updater.publisher(for: \.canCheckForUpdates).receive(on: RunLoop.main).assign(to: &$canCheck)
        updater.publisher(for: \.automaticallyChecksForUpdates).receive(on: RunLoop.main).assign(to: &$automaticChecks)
        updater.publisher(for: \.automaticallyDownloadsUpdates).receive(on: RunLoop.main).assign(to: &$automaticDownloads)
    }

    func start() {
        guard !started, ProcessInfo.processInfo.environment["DERIVATIVE_NATIVE_AUTOMATED"] != "1",
              ProcessInfo.processInfo.environment["DERIVATIVE_NATIVE_TEST_DIRECTORY"] == nil else { return }
        started = true
        controller.startUpdater()
        // Look soon after launch, every hour (Sparkle's minimum), and whenever
        // Derivative comes back to the front after a while, so a new version
        // shows up quickly as a quiet sidebar button rather than a window.
        controller.updater.updateCheckInterval = 60 * 60
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in self?.checkQuietly(olderThan: 0) }
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkQuietly(olderThan: 30 * 60) }
        }
    }

    /// A background check, unless one ran recently, one is running, or an update is already waiting.
    private func checkQuietly(olderThan age: TimeInterval) {
        let updater = controller.updater
        // Respect "Check for updates automatically" being turned off.
        guard updater.automaticallyChecksForUpdates, updater.canCheckForUpdates, availableVersion == nil else { return }
        if let last = updater.lastUpdateCheckDate, Date().timeIntervalSince(last) < age { return }
        updater.checkForUpdatesInBackground()
    }

    /// "0.1.0-preview.11" reads as "0.1.0 (11)" and "1.0.0-2" as "1.0.0 (2)": no "preview" in what people see.
    static func publicVersion(_ version: String) -> String {
        guard let range = version.range(of: "-preview.") ?? version.range(of: "-") else { return version }
        return "\(version[..<range.lowerBound]) (\(version[range.upperBound...]))"
    }

    /// The sidebar button: restart into a downloaded update, or open the update window.
    func update() {
        if let installNow { installNow(); return }
        controller.checkForUpdates(nil)
    }

    // MARK: Found / not found

    nonisolated func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        let version = item.displayVersionString
        Task { @MainActor in self.availableVersion = version }
    }
    nonisolated func updaterDidNotFindUpdate(_ updater: SPUUpdater) {
        Task { @MainActor in self.availableVersion = nil; self.readyToInstall = false; self.installNow = nil }
    }
    nonisolated func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem, immediateInstallationBlock: @escaping () -> Void) -> Bool {
        let version = item.displayVersionString
        Task { @MainActor in self.availableVersion = version; self.readyToInstall = true; self.installNow = immediateInstallationBlock }
        return true
    }

    // MARK: Gentle reminders: no surprise windows for scheduled checks

    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }
    nonisolated func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        // The sidebar button is the reminder. Sparkle's window opens only when it's pressed.
        false
    }
    nonisolated func standardUserDriverWillFinishUpdateSession() {
        Task { @MainActor in if !self.readyToInstall { self.availableVersion = nil } }
    }

    @objc func checkForUpdates(_ sender: Any?) { controller.checkForUpdates(sender) }
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool { started && controller.updater.canCheckForUpdates }
    func setAutomaticChecks(_ value: Bool) { controller.updater.automaticallyChecksForUpdates = value }
    func setAutomaticDownloads(_ value: Bool) { controller.updater.automaticallyDownloadsUpdates = value }
    func updaterWillRelaunchApplication(_ updater: SPUUpdater) { currentController?.store.flush() }
}

struct BrowserUpdateSettings: View {
    @ObservedObject private var updater = BrowserUpdater.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Version " + BrowserUpdater.publicVersion(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                Button("Check for Updates…") { updater.checkForUpdates(nil) }
                    .disabled(!updater.canCheck).buttonStyle(.bordered).controlSize(.small)
                    .accessibilityIdentifier("check-for-updates")
            }
            HStack { Text("Check for updates automatically"); Spacer()
                Toggle("Check for updates automatically", isOn: Binding(get: { updater.automaticChecks }, set: updater.setAutomaticChecks)).labelsHidden() }
            HStack { Text("Download and install updates automatically"); Spacer()
                Toggle("Download and install updates automatically", isOn: Binding(get: { updater.automaticDownloads }, set: updater.setAutomaticDownloads)).labelsHidden()
                    .disabled(!updater.automaticChecks) }
            Text("Updates are verified before installation. Your Spaces, tabs, and website sign-ins are preserved.")
                .font(.system(size: 10)).foregroundStyle(.secondary)
        }.font(.system(size: 12)).toggleStyle(.switch).controlSize(.small)
    }
}
