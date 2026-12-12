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

    private var hello: some View { WelcomeIntro(palette: palette, still: reduceMotion) }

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
                .drawingGroup()
            }
        }
        .overlay(LinearGradient(colors: [.black.opacity(0.0), .black.opacity(0.45)], startPoint: .top, endPoint: .bottom))
        .overlay(WelcomeGrain().opacity(0.05))
        .animation(.easeInOut(duration: 0.9), value: palette.id)
        .ignoresSafeArea()
    }
    private func blob(_ color: Color, size: CGSize, scale: CGFloat, x: CGFloat, y: CGFloat) -> some View {
        // A radial falloff instead of a blur: soft at any size and cheap to draw.
        let diameter = max(size.width, size.height) * scale * 1.5
        return Circle().fill(RadialGradient(colors: [color.opacity(0.85), color.opacity(0.35), color.opacity(0)], center: .center, startRadius: 0, endRadius: diameter / 2))
            .frame(width: diameter, height: diameter)
            .position(x: size.width * x, y: size.height * y)
    }
}

/// A fine noise texture that keeps large gradients from banding. Rendered
/// once into a small tile and repeated, so it costs nothing per frame.
struct WelcomeGrain: View {
    private static let tile: NSImage = {
        let side = 128
        let image = NSImage(size: NSSize(width: side, height: side))
        image.lockFocus()
        NSColor.white.setFill()
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<(side * side / 9) {
            NSRect(x: Int.random(in: 0..<side, using: &generator), y: Int.random(in: 0..<side, using: &generator), width: 1, height: 1).fill()
        }
        image.unlockFocus()
        return image
    }()
    var body: some View {
        Image(nsImage: Self.tile).resizable(resizingMode: .tile).allowsHitTesting(false)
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

/// The d′ from the Dusk app icon on its own, without the tile, drawn from
/// assets/icon.svg so it stays sharp at any size.
struct DuskMark: View {
    /// 0 draws nothing, 1 the whole mark: the stem and bowl first, then the fold, then the prime.
    var progress: CGFloat = 1
    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            // The icon's own placement: translate(512 512) scale(0.9) translate(-495 -508).
            let scale = side / 1024 * 0.9
            let map = { (x: CGFloat, y: CGFloat) in CGPoint(x: side / 2 + (x - 495) * scale, y: side / 2 + (y - 508) * scale) }
            let body = Path { path in
                path.move(to: map(620, 220)); path.addLine(to: map(620, 620))
                path.addArc(center: map(445, 620), radius: 175 * scale, startAngle: .degrees(0), endAngle: .degrees(270), clockwise: false)
            }
            let tick = Path { path in path.move(to: map(748, 228)); path.addLine(to: map(718, 322)) }
            let fold = Path { path in path.move(to: map(445, 445)); path.addCurve(to: map(616, 546), control1: map(530, 445), control2: map(588, 488)) }
            let main = LinearGradient(colors: [.white, Color(red: 0.918, green: 0.875, blue: 1)], startPoint: UnitPoint(x: map(560, 220).x / side, y: map(560, 220).y / side), endPoint: UnitPoint(x: map(330, 800).x / side, y: map(330, 800).y / side))
            let blush = LinearGradient(colors: [Color(red: 1, green: 0.98, blue: 0.992), Color(red: 1, green: 0.784, blue: 0.886)], startPoint: UnitPoint(x: map(445, 445).x / side, y: map(445, 445).y / side), endPoint: UnitPoint(x: map(620, 560).x / side, y: map(620, 560).y / side))
            ZStack {
                body.trim(from: 0, to: min(1, progress / 0.7)).stroke(main, style: StrokeStyle(lineWidth: 104 * scale, lineCap: .round, lineJoin: .round))
                tick.trim(from: 0, to: max(0, min(1, (progress - 0.8) / 0.2))).stroke(main, style: StrokeStyle(lineWidth: 64.48 * scale, lineCap: .round))
                fold.trim(from: 0, to: max(0, min(1, (progress - 0.6) / 0.25))).stroke(blush, style: StrokeStyle(lineWidth: 104 * scale, lineCap: .round))
            }.frame(width: side, height: side)
        }.aspectRatio(1, contentMode: .fit).accessibilityLabel("Derivative")
    }
}

/// The opening: calculus drifts in the dark, a curve is plotted while its
/// tangent (its derivative) slides along it, and then the curve gathers itself
/// into the d′, whose prime is the derivative mark.
struct WelcomeIntro: View {
    let palette: SpacePalette
    let still: Bool
    @State private var start = Date()
    /// After the opening plays, nothing here needs to redraw every frame.
    @State private var finished = false
    private static func ease(_ x: Double) -> Double { let v = min(1, max(0, x)); return v * v * (3 - 2 * v) }
    private static func span(_ e: Double, _ from: Double, _ to: Double) -> Double { ease((e - from) / (to - from)) }
    var body: some View {
        TimelineView(.animation(paused: still || finished)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let e = still || finished ? 10 : timeline.date.timeIntervalSince(start)
            ZStack {
                WelcomeMath(time: t, appear: Self.span(e, 0, 1.2)).drawingGroup()
                VStack(spacing: 30) {
                    Spacer()
                    ZStack {
                        if e < 3 {
                            WelcomeGraph(elapsed: e, accent: palette.glow)
                            .frame(width: 460, height: 230)
                            .opacity(1 - Self.span(e, 2.3, 2.9))
                            .scaleEffect(1 - 0.45 * Self.span(e, 2.3, 2.9))
                            .blur(radius: 8 * Self.span(e, 2.4, 2.9))
                        }
                        DuskMark(progress: Self.span(e, 2.45, 3.6))
                            .frame(width: 230, height: 230)
                            .shadow(color: palette.accent.opacity(0.9 * Self.span(e, 3.0, 3.8)), radius: 36)
                            .scaleEffect(0.9 + 0.1 * Self.span(e, 2.45, 3.8))
                    }.frame(width: 460, height: 230)
                    VStack(spacing: 14) {
                        Text("Welcome to Derivative").font(.system(size: 56, weight: .bold, design: .rounded)).tracking(-1.5)
                            .multilineTextAlignment(.center)
                            .opacity(Self.span(e, 3.4, 4.1)).offset(y: 14 * (1 - Self.span(e, 3.4, 4.1)))
                        Text("The browser that tidies up after you.").font(.system(size: 20, weight: .medium))
                            .opacity(0.7 * Self.span(e, 3.8, 4.6)).offset(y: 10 * (1 - Self.span(e, 3.8, 4.6)))
                    }
                    Spacer(); Spacer()
                }
            }
        }
        .onAppear {
            start = Date()
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { finished = true }
        }
    }
}

/// Formulas drifting slowly through the background, like notes on a chalkboard.
struct WelcomeMath: View {
    let time: Double
    let appear: Double
    private static let notes: [(String, CGFloat, CGFloat, CGFloat, Double)] = [
        ("f′(x) = lim  f(x+h) − f(x)", 0.10, 0.16, 22, 0.0), ("h→0         h", 0.13, 0.205, 13, 0.0),
        ("d/dx eˣ = eˣ", 0.78, 0.12, 26, 1.1), ("∫ f′(x) dx = f(x) + C", 0.70, 0.86, 22, 2.3),
        ("Δy / Δx", 0.18, 0.72, 30, 3.1), ("∂f / ∂x", 0.88, 0.48, 24, 4.0),
        ("d/dx sin x = cos x", 0.24, 0.90, 18, 5.2), ("x²  ↦  2x", 0.08, 0.46, 26, 6.1),
        ("dy/dx", 0.60, 0.07, 20, 7.4), ("∇f", 0.93, 0.78, 28, 8.2), ("π", 0.44, 0.94, 22, 9.0), ("∞", 0.36, 0.10, 26, 9.7)
    ]
    var body: some View {
        GeometryReader { geometry in
            ForEach(Array(Self.notes.enumerated()), id: \.offset) { index, note in
                Text(note.0).font(.system(size: note.3, weight: .regular, design: .serif)).italic()
                    .foregroundStyle(.white)
                    .fixedSize()
                    .opacity((0.16 + 0.08 * sin(time * 0.4 + note.4)) * appear)
                    .position(x: geometry.size.width * note.1 + 14 * sin(time * 0.12 + note.4),
                              y: geometry.size.height * note.2 + 10 * cos(time * 0.1 + note.4 * 1.3))
            }
        }.allowsHitTesting(false)
    }
}

/// A function being plotted on faint axes, with its tangent riding along.
struct WelcomeGraph: View {
    let elapsed: Double
    let accent: Color
    private func f(_ x: Double) -> Double { sin(x) * 0.8 + 0.25 * sin(2.2 * x + 0.6) }
    private func slope(_ x: Double) -> Double { cos(x) * 0.8 + 0.55 * cos(2.2 * x + 0.6) }
    var body: some View {
        Canvas { context, size in
            func ease(_ v: Double) -> Double { let v = min(1, max(0, v)); return v * v * (3 - 2 * v) }
            let grid = ease(elapsed / 0.7), plot = ease((elapsed - 0.2) / 1.2), ride = ease((elapsed - 0.7) / 1.6)
            let range = (-Double.pi * 1.1, Double.pi * 1.1)
            let sx = Double(size.width) / (range.1 - range.0), sy = Double(size.height) * 0.36
            func point(_ x: Double) -> CGPoint { CGPoint(x: (x - range.0) * sx, y: Double(size.height) / 2 - f(x) * sy) }
            // Axes and a few ticks.
            var axes = Path()
            axes.move(to: CGPoint(x: 0, y: size.height / 2)); axes.addLine(to: CGPoint(x: size.width * grid, y: size.height / 2))
            axes.move(to: CGPoint(x: size.width / 2, y: size.height)); axes.addLine(to: CGPoint(x: size.width / 2, y: size.height * (1 - grid)))
            context.stroke(axes, with: .color(.white.opacity(0.22)), lineWidth: 1)
            for i in 1..<8 {
                let x = size.width * CGFloat(i) / 8
                context.stroke(Path { $0.move(to: CGPoint(x: x, y: size.height / 2 - 4)); $0.addLine(to: CGPoint(x: x, y: size.height / 2 + 4)) },
                               with: .color(.white.opacity(0.22 * grid)), lineWidth: 1)
            }
            // The curve, drawn left to right.
            var curve = Path(); let steps = 160
            for i in 0...Int(Double(steps) * plot) {
                let x = range.0 + (range.1 - range.0) * Double(i) / Double(steps)
                if i == 0 { curve.move(to: point(x)) } else { curve.addLine(to: point(x)) }
            }
            context.stroke(curve, with: .color(.white.opacity(0.9)), style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
            // The tangent: its slope is the derivative at that point.
            guard ride > 0 else { return }
            let x = range.0 + 0.6 + (range.1 - range.0 - 1.2) * ride
            let p = point(x), m = slope(x) * sy / sx, half = 70.0, length = sqrt(1 + m * m)
            let dx = half / length, dy = half * m / length
            var tangent = Path()
            tangent.move(to: CGPoint(x: p.x - dx, y: p.y + dy)); tangent.addLine(to: CGPoint(x: p.x + dx, y: p.y - dy))
            context.stroke(tangent, with: .color(accent.opacity(0.95)), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            context.fill(Path(ellipseIn: CGRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12)), with: .color(.white))
            context.fill(Path(ellipseIn: CGRect(x: p.x - 11, y: p.y - 11, width: 22, height: 22)), with: .color(accent.opacity(0.3)))
            context.draw(Text("f′(x) = \(String(format: "%+.2f", slope(x)))").font(.system(size: 14, weight: .medium, design: .serif)).italic().foregroundStyle(.white.opacity(0.85)),
                         at: CGPoint(x: p.x + 16, y: p.y - 26), anchor: .leading)
        }
    }
}
