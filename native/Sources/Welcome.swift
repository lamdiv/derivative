import AppKit
import SwiftUI

/// First-launch welcome: bring bookmarks over, make Derivative the default
/// browser, and learn the three things that make it different.
struct WelcomeView: View {
    @ObservedObject var model: BrowserModel
    @ObservedObject private var importer: BrowserImportModel
    @State private var importing = false
    init(model: BrowserModel) { self.model = model; self.importer = model.browserImport }
    private let steps = 4
    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch step {
                case 0: hello
                case 1: bring
                case 2: makeDefault
                default: tour
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).padding(.horizontal, 48).padding(.top, 40)
                .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .move(edge: .leading).combined(with: .opacity)))
                .id(step)
            HStack {
                if step > 0 { Button("Back") { go(step - 1) }.buttonStyle(.bordered) }
                Spacer()
                HStack(spacing: 6) {
                    ForEach(0..<steps, id: \.self) { index in
                        Capsule().fill(model.ink.opacity(index == step ? 0.75 : 0.18)).frame(width: index == step ? 16 : 6, height: 6)
                    }
                }.animation(.easeOut(duration: 0.2), value: step)
                Spacer()
                if step < steps - 1 {
                    if step > 0 { Button("Skip") { go(step + 1) }.buttonStyle(.plain).foregroundStyle(.secondary).padding(.trailing, 8) }
                    Button(step == 0 ? "Get started" : "Continue") { go(step + 1) }.buttonStyle(WelcomePrimaryButtonStyle(dark: model.dark)).keyboardShortcut(.defaultAction).accessibilityIdentifier("welcome-next")
                } else {
                    Button("Start browsing") { model.send("welcome.done") }.buttonStyle(WelcomePrimaryButtonStyle(dark: model.dark)).keyboardShortcut(.defaultAction).accessibilityIdentifier("welcome-done")
                }
            }.controlSize(.large).padding(.horizontal, 28).padding(.vertical, 20)
        }
        .foregroundStyle(model.ink).background(Color(nsColor: .windowBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(model.ink.opacity(0.1), lineWidth: 1))
        .preferredColorScheme(model.dark ? .dark : .light)
        .onChange(of: importer.preview?.bookmarks.count) { _, _ in
            // One button does both: read, then bring it in.
            if importing, importer.preview != nil { importing = false; importer.commit(to: model.store) }
        }
        .task { if importer.spaceID.isEmpty { importer.spaceID = model.store.state.activeSpaceId }; await importer.discover() }
    }
    private var step: Int { model.welcomeStep }
    private func go(_ next: Int) { withAnimation(.spring(response: 0.38, dampingFraction: 0.9)) { model.welcomeStep = max(0, min(steps - 1, next)) } }
    private func title(_ text: String, _ detail: String) -> some View {
        VStack(spacing: 8) {
            Text(text).font(.system(size: 26, weight: .bold)).multilineTextAlignment(.center)
            Text(detail).font(.system(size: 14)).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: 460)
    }

    private var hello: some View {
        VStack(spacing: 22) {
            Spacer()
            NativeBrand().scaleEffect(1.4).frame(width: 84, height: 84)
            title("Welcome to Derivative", "A calmer way to browse: your tabs live in the sidebar, grouped into Spaces, and tidy themselves up.")
            Spacer()
        }
    }

    private var bring: some View {
        VStack(spacing: 22) {
            title("Bring your stuff", "Import bookmarks and history from the browser you use now. Passwords can come later from Settings → Import.")
            let sources = importer.sources.filter { $0.kind != .html }
            if sources.isEmpty {
                Text("No other browsers found. You can import a bookmarks file later from Settings → Import.").font(.system(size: 12)).foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                    ForEach(sources) { source in
                        let selected = importer.selectedID == source.id
                        Button { importer.selectedID = source.id; importer.message = ""; importer.failure = "" } label: {
                            HStack(spacing: 10) {
                                if let app = BrowserImportModel.appURL(for: BrowserImportModel.browserName(source)) {
                                    Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable().frame(width: 28, height: 28)
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(BrowserImportModel.browserName(source)).font(.system(size: 12, weight: .semibold))
                                    Text(BrowserImportModel.profileName(source)).font(.system(size: 10)).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                                if selected { Image(systemName: "checkmark.circle.fill") }
                            }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
                                .background(model.ink.opacity(selected ? 0.10 : 0.04), in: RoundedRectangle(cornerRadius: 12))
                                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(model.ink.opacity(selected ? 0.5 : 0), lineWidth: 1.5))
                                .contentShape(RoundedRectangle(cornerRadius: 12))
                        }.buttonStyle(.plain)
                    }
                }.frame(maxWidth: 520)
                HStack(spacing: 10) {
                    if importer.busy || importing { ProgressView().controlSize(.small) }
                    if let source = importer.source, source.locked {
                        Button("Allow access to \(BrowserImportModel.browserName(source))…") { importer.allowAccess(source) }.buttonStyle(.bordered).controlSize(.large)
                    } else {
                        Button("Import bookmarks and history") { importing = true; importer.load() }.buttonStyle(.bordered).controlSize(.large)
                            .disabled(importer.source == nil || importer.busy || importing)
                    }
                }
                if !importer.message.isEmpty { Label(importer.message, systemImage: "checkmark.circle.fill").font(.system(size: 12)).multilineTextAlignment(.center) }
                if !importer.failure.isEmpty { Text(importer.failure).font(.system(size: 12)).foregroundStyle(.red).multilineTextAlignment(.center) }
            }
            Spacer()
        }
    }

    private var makeDefault: some View {
        VStack(spacing: 22) {
            title("Make it your default", "Links from Mail, Messages and other apps open in Derivative, in a peek card you can keep or close.")
            DefaultBrowserRow(model: model).padding(16).frame(maxWidth: 460)
                .background(model.ink.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(model.ink.opacity(0.1), lineWidth: 1))
            Text("macOS asks you to confirm. You can change it any time in Settings.").font(.system(size: 11)).foregroundStyle(.secondary)
            Spacer()
        }
    }

    private var tour: some View {
        VStack(spacing: 22) {
            title("Three things to know", "That's it. Everything else is where you'd expect.")
            VStack(spacing: 10) {
                tip("square.stack.3d.up", "Spaces", "Keep work, personal and study apart, each with its own tabs, favorites and sign-ins. Swipe with two fingers or press ⌃1, ⌃2…")
                tip("command", "⌘T does everything", "Open a site, search, switch to a tab, or run a command like \"new space\" or \"archive\".")
                tip("rectangle.on.rectangle", "Peek with ⇧-click", "Shift-click a link to glance at it in a card. Keep it as a tab, or press Esc.")
            }.frame(maxWidth: 520)
            Spacer()
        }
    }
    private func tip(_ icon: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon).font(.system(size: 18)).foregroundStyle(.secondary).frame(width: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }.padding(14).background(model.ink.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(model.ink.opacity(0.1), lineWidth: 1))
    }
}

extension BrowserController {
    /// Shown once, on a brand-new profile. Tests and existing users skip it.
    var shouldWelcome: Bool {
        store.isFirstLaunch && ProcessInfo.processInfo.environment["DERIVATIVE_NATIVE_TEST_DIRECTORY"] == nil
            && ProcessInfo.processInfo.environment["DERIVATIVE_NATIVE_AUTOMATED"] == nil
    }
    func showWelcome() {
        closeOverlay(focus: false)
        model.welcomeStep = 0
        let panel = NSHostingView(rootView: WelcomeView(model: model)); panel.safeAreaRegions = []; panel.sizingOptions = []
        auxiliaryPanel = panel; overlayKind = "welcome"; hideWork?.cancel(); layout(); animateIn(panel)
        window.makeFirstResponder(panel)
    }
    func finishWelcome() {
        guard overlayKind == "welcome" else { return }
        let panel = auxiliaryPanel
        NSAnimationContext.runAnimationGroup({ context in context.duration = 0.18; panel?.animator().alphaValue = 0; scrim.animator().alphaValue = 0 },
            completionHandler: { MainActor.assumeIsolated { self.scrim.alphaValue = 1; self.closeOverlay() } })
    }
}

/// Solid black-or-white pill, readable in both themes.
struct WelcomePrimaryButtonStyle: ButtonStyle {
    let dark: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13, weight: .semibold))
            .foregroundStyle(dark ? Color.black : Color.white)
            .padding(.horizontal, 18).padding(.vertical, 9)
            .background(Capsule().fill(dark ? Color.white : Color.black).opacity(configuration.isPressed ? 0.75 : 1))
            .contentShape(Capsule())
    }
}
