import AppKit
import SwiftUI

/// First-launch welcome. It fills the whole window with a slowly moving
/// aurora in the chosen Space color: hello, pick a color, bring bookmarks
/// over, make Derivative the default, and three things worth knowing.
struct WelcomeView: View {
    @ObservedObject var model: BrowserModel
    @ObservedObject private var importer: BrowserImportModel
    @State private var importing = false
    @State private var isDefault = DefaultBrowser.isCurrent
    @State private var askingDefault = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    init(model: BrowserModel) { self.model = model; self.importer = model.browserImport }
    private let steps = 5
    private var step: Int { model.welcomeStep }
    private var palette: SpacePalette { SpacePalette.named(model.store.space.color) }

    var body: some View {
        ZStack {
            WelcomeAurora(palette: palette, step: step, still: reduceMotion)
            VStack(spacing: 0) {
                Group {
                    switch step {
                    case 0: hello
                    case 1: color
                    case 2: bring
                    case 3: makeDefault
                    default: tour
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 56)
                .id(step)
                .transition(.asymmetric(
                    insertion: .opacity.combined(with: .offset(y: 24)).combined(with: .scale(scale: 0.98)),
                    removal: .opacity.combined(with: .offset(y: -16))))
                footer
            }
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .onChange(of: importer.preview?.bookmarks.count) { _, _ in
            // One button reads the browser and brings everything in.
            if importing, importer.preview != nil { importing = false; importer.commit(to: model.store) }
        }
        .task {
            if importer.spaceID.isEmpty { importer.spaceID = model.store.state.activeSpaceId }
            await importer.discover()
        }
    }

    // MARK: Steps

    private var hello: some View {
        WelcomeHello(palette: palette, still: reduceMotion)
    }

    private var color: some View {
        VStack(spacing: 34) {
            Spacer()
            heading("Pick a color", "It tints your sidebar. Every Space can have its own, so you always know where you are.")
            HStack(spacing: 18) {
                ForEach(SpacePalette.all) { option in
                    let selected = model.store.space.color == option.id
                    Button {
                        WelcomeSound.shared.tap()
                        withAnimation(.easeInOut(duration: 0.6)) { model.send("space.color", id: model.store.space.id, ["color": option.id]) }
                    } label: {
                        Circle().fill(LinearGradient(colors: [option.accent, option.glow], startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: selected ? 58 : 46, height: selected ? 58 : 46)
                            .overlay(Circle().strokeBorder(.white.opacity(selected ? 0.95 : 0.25), lineWidth: selected ? 3 : 1))
                            .shadow(color: option.accent.opacity(selected ? 0.9 : 0), radius: 18)
                            .frame(width: 62, height: 62)
                            .contentShape(Circle())
                    }.buttonStyle(.plain).accessibilityLabel(option.name)
                        .animation(.spring(response: 0.35, dampingFraction: 0.7), value: selected)
                }
            }
            Text(palette.name).font(.system(size: 15, weight: .semibold)).opacity(0.75).contentTransition(.opacity)
            Spacer(); Spacer()
        }
    }

    private var bring: some View {
        VStack(spacing: 30) {
            Spacer()
            heading("Bring your stuff", "Your bookmarks and history, from the browser you use now. Passwords can follow later in Settings.")
            let sources = importer.sources.filter { $0.kind != .html }
            if sources.isEmpty {
                Text("No other browsers found on this Mac. You can import a bookmarks file later from Settings.")
                    .font(.system(size: 14)).opacity(0.7)
            } else {
                HStack(spacing: 14) {
                    ForEach(sources.prefix(4)) { source in
                        let selected = importer.selectedID == source.id
                        Button { WelcomeSound.shared.tap(); importer.selectedID = source.id; importer.message = ""; importer.failure = "" } label: {
                            VStack(spacing: 10) {
                                if let app = BrowserImportModel.appURL(for: BrowserImportModel.browserName(source)) {
                                    Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable().frame(width: 52, height: 52)
                                } else {
                                    Image(systemName: "globe").font(.system(size: 34)).frame(width: 52, height: 52)
                                }
                                VStack(spacing: 2) {
                                    Text(BrowserImportModel.browserName(source)).font(.system(size: 14, weight: .semibold))
                                    Text(BrowserImportModel.profileName(source)).font(.system(size: 11)).opacity(0.6).lineLimit(1)
                                }
                            }
                            .frame(width: 132, height: 132)
                            .glassCard(selected: selected)
                        }.buttonStyle(.plain)
                    }
                }
                Group {
                    if let source = importer.source, source.locked {
                        Button("Allow access to \(BrowserImportModel.browserName(source))") { importer.allowAccess(source) }
                    } else if !importer.message.isEmpty {
                        Label(importer.message, systemImage: "checkmark.circle.fill").font(.system(size: 14, weight: .medium))
                    } else {
                        Button { importing = true; importer.load() } label: {
                            HStack(spacing: 8) {
                                if importer.busy || importing { ProgressView().controlSize(.small).tint(.white) }
                                Text(importer.busy || importing ? "Importing…" : "Import")
                            }
                        }.disabled(importer.source == nil || importer.busy || importing)
                    }
                }.buttonStyle(WelcomeGlassButtonStyle())
                if !importer.failure.isEmpty { Text(importer.failure).font(.system(size: 13)).foregroundStyle(Color(red: 1, green: 0.6, blue: 0.6)).multilineTextAlignment(.center) }
            }
            Spacer(); Spacer()
        }
    }

    private var makeDefault: some View {
        VStack(spacing: 30) {
            Spacer()
            Image(systemName: isDefault ? "checkmark.seal.fill" : "link").font(.system(size: 54, weight: .light))
                .shadow(color: palette.accent, radius: 24).contentTransition(.symbolEffect(.replace))
            heading("Make it your default", "Links from Mail, Messages and everywhere else open in Derivative, in a peek you can keep or close.")
            if isDefault {
                Label("Derivative is your default browser", systemImage: "checkmark").font(.system(size: 15, weight: .medium))
            } else {
                Button(askingDefault ? "Waiting for macOS…" : "Make default") {
                    askingDefault = true
                    DefaultBrowser.makeCurrent { ok in askingDefault = false; withAnimation { isDefault = ok || DefaultBrowser.isCurrent } }
                }.buttonStyle(WelcomeGlassButtonStyle()).disabled(askingDefault)
            }
            Spacer(); Spacer()
        }
    }

    private var tour: some View {
        VStack(spacing: 34) {
            Spacer()
            heading("Three things to know", "Everything else is where you'd expect.")
            HStack(alignment: .top, spacing: 16) {
                tip("square.stack.3d.up.fill", "Spaces", "Work, personal, study. Each keeps its own tabs and sign-ins. Swipe between them.", "⌃ 1  ⌃ 2")
                tip("command", "⌘T does it all", "Open a site, search, jump to a tab, or type a command like \"new space\".", "⌘ T")
                tip("rectangle.on.rectangle", "Peek", "Shift-click a link to glance at it. Keep it as a tab, or press Esc.", "⇧ click")
            }.frame(maxWidth: 820)
            Spacer(); Spacer()
        }
    }

    // MARK: Pieces

    private func heading(_ title: String, _ detail: String) -> some View {
        VStack(spacing: 14) {
            Text(title).font(.system(size: 46, weight: .bold, design: .rounded)).tracking(-1.2).multilineTextAlignment(.center)
            Text(detail).font(.system(size: 17)).opacity(0.7).multilineTextAlignment(.center).frame(maxWidth: 520)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
    private func tip(_ icon: String, _ title: String, _ detail: String, _ keys: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: icon).font(.system(size: 26)).shadow(color: palette.accent, radius: 12)
            Text(title).font(.system(size: 18, weight: .semibold))
            Text(detail).font(.system(size: 13)).opacity(0.7).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Text(keys).font(.system(size: 12, weight: .semibold, design: .monospaced)).padding(.horizontal, 9).padding(.vertical, 5)
                .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
        }.padding(20).frame(maxWidth: .infinity, minHeight: 210, alignment: .topLeading).glassCard(selected: false)
    }

    private var footer: some View {
        HStack {
            Button("Back") { go(step - 1) }.buttonStyle(.plain).font(.system(size: 14, weight: .medium)).opacity(step > 0 ? 0.7 : 0).disabled(step == 0)
            Spacer()
            HStack(spacing: 7) {
                ForEach(0..<steps, id: \.self) { index in
                    Capsule().fill(.white.opacity(index == step ? 0.95 : 0.3)).frame(width: index == step ? 22 : 7, height: 7)
                }
            }.animation(.spring(response: 0.4, dampingFraction: 0.8), value: step)
            Spacer()
            if step < steps - 1 {
                Button(step == 0 ? "Get started" : (step >= 2 ? "Continue" : "Next")) { go(step + 1) }
                    .buttonStyle(WelcomePrimaryButtonStyle()).keyboardShortcut(.defaultAction).accessibilityIdentifier("welcome-next")
            } else {
                Button("Start browsing") { model.send("welcome.done") }
                    .buttonStyle(WelcomePrimaryButtonStyle()).keyboardShortcut(.defaultAction).accessibilityIdentifier("welcome-done")
            }
        }.padding(.horizontal, 40).padding(.bottom, 34)
    }
    private func go(_ next: Int) {
        let target = max(0, min(steps - 1, next))
        if target != step { WelcomeSound.shared.step(target) }
        withAnimation(reduceMotion ? nil : .spring(response: 0.55, dampingFraction: 0.88)) { model.welcomeStep = target }
    }
}

/// Soft colored light drifting across a near-black canvas.
struct WelcomeAurora: View {
    let palette: SpacePalette
    let step: Int
    let still: Bool
    var body: some View {
        TimelineView(.animation(minimumInterval: 1/30, paused: still)) { timeline in
            let t = still ? 0 : timeline.date.timeIntervalSinceReferenceDate
            GeometryReader { geometry in
                let size = geometry.size
                let drift = CGFloat(step) * 0.12
                ZStack {
                    Color(red: 0.035, green: 0.035, blue: 0.05)
                    blob(palette.accent, size: size, scale: 0.95, x: 0.25 + 0.12*sin(t/7) + drift*0.4, y: 0.30 + 0.10*cos(t/9))
                    blob(palette.glow, size: size, scale: 0.85, x: 0.78 - 0.10*cos(t/8) - drift*0.3, y: 0.68 + 0.12*sin(t/6))
                    blob(palette.accent.opacity(0.7), size: size, scale: 0.6, x: 0.62 + 0.15*sin(t/5 + 1), y: 0.18 + 0.08*cos(t/7 + 2))
                    blob(palette.glow.opacity(0.55), size: size, scale: 0.55, x: 0.18 + 0.08*cos(t/6 + 3), y: 0.82 - 0.06*sin(t/8))
                }
                .compositingGroup()
                .overlay(LinearGradient(colors: [.black.opacity(0.0), .black.opacity(0.45)], startPoint: .top, endPoint: .bottom))
                .overlay(WelcomeGrain().opacity(0.06).blendMode(.overlay))
            }
        }
        .animation(.easeInOut(duration: 0.9), value: palette.id)
        .ignoresSafeArea()
    }
    private func blob(_ color: Color, size: CGSize, scale: CGFloat, x: CGFloat, y: CGFloat) -> some View {
        // A radial falloff instead of a blur: soft at any size and cheap to draw.
        let diameter = max(size.width, size.height) * scale * 1.5
        return Circle().fill(RadialGradient(colors: [color.opacity(0.85), color.opacity(0.35), color.opacity(0)], center: .center, startRadius: 0, endRadius: diameter / 2))
            .frame(width: diameter, height: diameter)
            .position(x: size.width * x, y: size.height * y)
            .blendMode(.screen)
    }
}

/// A fine noise texture that keeps large gradients from banding.
struct WelcomeGrain: View {
    var body: some View {
        Canvas { context, size in
            var generator = SystemRandomNumberGenerator()
            for _ in 0..<Int(size.width * size.height / 90) {
                let point = CGPoint(x: .random(in: 0..<size.width, using: &generator), y: .random(in: 0..<size.height, using: &generator))
                context.fill(Path(CGRect(origin: point, size: CGSize(width: 1, height: 1))), with: .color(.white))
            }
        }.allowsHitTesting(false).drawingGroup()
    }
}

private extension View {
    func glassCard(selected: Bool) -> some View {
        background(.white.opacity(selected ? 0.22 : 0.09), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.white.opacity(selected ? 0.9 : 0.14), lineWidth: selected ? 2 : 1))
            .scaleEffect(selected ? 1.03 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: selected)
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

/// Solid white pill: the one thing to press on each step.
struct WelcomePrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 15, weight: .semibold)).foregroundStyle(.black)
            .padding(.horizontal, 26).padding(.vertical, 12)
            .background(Capsule().fill(.white))
            .shadow(color: .black.opacity(0.25), radius: 12, y: 4)
            .scaleEffect(configuration.isPressed ? 0.96 : 1).animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .contentShape(Capsule())
    }
}
/// Frosted pill for the action inside a step.
struct WelcomeGlassButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
            .padding(.horizontal, 24).padding(.vertical, 12)
            .background(.white.opacity(configuration.isPressed ? 0.3 : 0.18), in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.3), lineWidth: 1))
            .opacity(enabled ? 1 : 0.5)
            .contentShape(Capsule())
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
        auxiliaryPanel = panel; overlayKind = "welcome"; hideWork?.cancel(); layout()
        WelcomeSound.shared.chime()
        panel.alphaValue = 0
        NSAnimationContext.runAnimationGroup { context in context.duration = 0.35; panel.animator().alphaValue = 1 }
        window.makeFirstResponder(panel)
    }
    func finishWelcome() {
        guard overlayKind == "welcome" else { return }
        let panel = auxiliaryPanel
        WelcomeSound.shared.finish()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { WelcomeSound.shared.stop() }
        NSAnimationContext.runAnimationGroup({ context in context.duration = 0.45; panel?.animator().alphaValue = 0 },
            completionHandler: { MainActor.assumeIsolated { self.closeOverlay() } })
    }
}

/// The opening moment: the icon lands with a ripple of light, floats and
/// tilts toward the pointer, and the headline arrives word by word out of a blur.
struct WelcomeHello: View {
    let palette: SpacePalette
    let still: Bool
    @State private var shown = false
    @State private var ripple = false
    @State private var tilt = CGSize.zero
    @State private var shine = false
    private let words = ["Welcome", "to", "Derivative"]
    var body: some View {
        VStack(spacing: 34) {
            Spacer()
            ZStack {
                // Rings of light that spread out as the icon lands.
                ForEach(0..<3, id: \.self) { ring in
                    Circle().strokeBorder(.white.opacity(0.5), lineWidth: 1.5)
                        .frame(width: 150, height: 150)
                        .scaleEffect(ripple ? 2.6 + CGFloat(ring) * 0.5 : 0.8)
                        .opacity(ripple ? 0 : 0.7)
                        .animation(still ? nil : .easeOut(duration: 2.2).delay(0.55 + Double(ring) * 0.22), value: ripple)
                }
                Circle().fill(RadialGradient(colors: [palette.accent.opacity(0.7), palette.accent.opacity(0)], center: .center, startRadius: 0, endRadius: 170)).frame(width: 340, height: 340)
                    .scaleEffect(shown ? 1 : 0.4).opacity(shown ? 1 : 0)
                TimelineView(.animation(paused: still)) { timeline in
                    let t = timeline.date.timeIntervalSinceReferenceDate
                    Image(nsImage: NativeBrand.image).resizable().interpolation(.high).frame(width: 156, height: 156)
                        .overlay(
                            // A soft highlight that glides across the icon once.
                            LinearGradient(colors: [.clear, .white.opacity(0.45), .clear], startPoint: .leading, endPoint: .trailing)
                                .frame(width: 70).rotationEffect(.degrees(20))
                                .offset(x: shine ? 160 : -160)
                                .blendMode(.plusLighter)
                                .mask(Image(nsImage: NativeBrand.image).resizable().frame(width: 156, height: 156))
                        )
                        .shadow(color: .black.opacity(0.35), radius: 30, y: 18)
                        .offset(y: still ? 0 : 6 * sin(t * 1.1))
                        // Leans toward the pointer: a small drift and turn.
                        .offset(x: tilt.width * 18, y: tilt.height * 12)
                        .rotationEffect(.degrees(Double(tilt.width) * 6))
                }
                .scaleEffect(shown ? 1 : 0.3).opacity(shown ? 1 : 0)
                .rotationEffect(.degrees(shown ? 0 : -18))
                .blur(radius: shown ? 0 : 12)
            }.frame(height: 200)
            VStack(spacing: 16) {
                HStack(spacing: 14) {
                    ForEach(Array(words.enumerated()), id: \.offset) { index, word in
                        Text(word).font(.system(size: 60, weight: .bold, design: .rounded)).tracking(-1.6)
                            .opacity(shown ? 1 : 0).blur(radius: shown ? 0 : 14)
                            .offset(y: shown ? 0 : 26).scaleEffect(shown ? 1 : 0.9, anchor: .bottom)
                            .animation(still ? nil : .spring(response: 0.7, dampingFraction: 0.75).delay(0.75 + Double(index) * 0.14), value: shown)
                    }
                }
                Text("The browser that tidies up after you.").font(.system(size: 21, weight: .medium)).opacity(shown ? 0.72 : 0)
                    .offset(y: shown ? 0 : 10)
                    .animation(still ? nil : .easeOut(duration: 0.9).delay(1.35), value: shown)
            }
            Spacer(); Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
        .onContinuousHover { phase in
            guard !still else { return }
            switch phase {
            case .active(let point):
                // Tilt toward the pointer, measured from the middle of the window.
                withAnimation(.interactiveSpring(response: 0.5, dampingFraction: 0.7)) {
                    tilt = CGSize(width: (point.x / 700) - 0.6, height: (point.y / 500) - 0.7)
                }
            case .ended: withAnimation(.spring(response: 0.8, dampingFraction: 0.6)) { tilt = .zero }
            }
        }
        .onAppear {
            guard !still else { shown = true; return }
            withAnimation(.spring(response: 0.9, dampingFraction: 0.62).delay(0.15)) { shown = true }
            ripple = true
            withAnimation(.easeInOut(duration: 1.1).delay(1.6)) { shine = true }
        }
    }
}
