import AppKit
import Combine
import Sparkle
import SwiftUI

@MainActor final class BrowserUpdater: NSObject, ObservableObject, SPUUpdaterDelegate, NSMenuItemValidation {
    static let shared = BrowserUpdater()
    @Published private(set) var canCheck = false
    @Published private(set) var automaticChecks = false
    @Published private(set) var automaticDownloads = false
    private var controller: SPUStandardUpdaterController!
    private var started = false

    private override init() {
        super.init()
        controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)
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
                Text("Version " + (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""))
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
