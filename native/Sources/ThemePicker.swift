import AppKit
import SwiftUI

/// Arc-style Space theme picker: drag a dot across a color field (add a second
/// dot for a two-color gradient), pick light / auto / dark and the intensity.
/// The window recolors live while dragging.
struct ThemePicker: View {
    @ObservedObject var model: BrowserModel
    let spaceID: String
    /// Dot positions in the field, 0…1 on both axes: x is hue, y runs from
    /// a soft pastel at the top to strong color at the bottom.
    @State private var dots: [CGPoint] = []
    @State private var dragging: Int?
    private let fieldHeight: CGFloat = 176

    private var space: BrowserSpace? { model.store.state.spaces.first { $0.id == spaceID } }
    private var color: String { space?.color ?? "lavender" }

    static func color(at point: CGPoint) -> NSColor {
        let y = min(1, max(0, point.y))
        return NSColor(hue: min(0.999, max(0, point.x)), saturation: 0.18 + 0.74 * y, brightness: 0.98 - 0.12 * y, alpha: 1).usingColorSpace(.sRGB)!
    }
    static func point(for color: NSColor) -> CGPoint {
        let c = color.usingColorSpace(.sRGB) ?? color
        return CGPoint(x: c.hueComponent, y: min(1, max(0, (c.saturationComponent - 0.18) / 0.74)))
    }

    var body: some View {
        VStack(spacing: 12) {
            field
            HStack(spacing: 6) {
                ForEach(SpacePalette.all) { palette in
                    Button { choose(palette.id) } label: {
                        Circle().fill(LinearGradient(colors: [palette.accent, palette.glow], startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: 19, height: 19)
                            .overlay(Circle().strokeBorder(.white.opacity(color == palette.id ? 0.95 : 0.35), lineWidth: color == palette.id ? 2 : 0.5))
                            .contentShape(Circle())
                    }.buttonStyle(.plain).help(palette.name).accessibilityLabel(palette.name+" theme").accessibilityValue(color == palette.id ? "Selected" : "")
                }
            }.frame(maxWidth: .infinity)
            IntensityWave(value: SpacePalette.strength(model.store.state.preferences.colorIntensity), ink: model.ink) {
                model.send("preferences", ["colorIntensity": String(format: "%.2f", $0)])
            }
        }
        .padding(14).frame(width: 290)
        .onAppear(perform: load)
        .onChange(of: color) { _, _ in if dragging == nil { load() } }
    }

    private var field: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack(alignment: .topLeading) {
                // The color map itself (soft, so the dots stand out), under a dotted grid:
                // hues left to right, pastel at the top fading into stronger color below.
                RoundedRectangle(cornerRadius: 14)
                    .fill(LinearGradient(colors: stride(from: 0.0, through: 1.0, by: 1.0/24).map { Color(nsColor: Self.color(at: CGPoint(x: $0, y: 1))) }, startPoint: .leading, endPoint: .trailing))
                    .overlay(RoundedRectangle(cornerRadius: 14).fill(LinearGradient(stops: [.init(color: .white.opacity(0.92), location: 0), .init(color: .white.opacity(0.75), location: 0.15), .init(color: .white.opacity(0), location: 0.92)], startPoint: .top, endPoint: .bottom)))
                    .opacity(model.dark ? 0.42 : 0.6).allowsHitTesting(false)
                Canvas { context, size in
                    let step: CGFloat = 6
                    var y = step / 2
                    while y < size.height { var x = step / 2; while x < size.width { context.fill(Path(ellipseIn: CGRect(x: x - 0.6, y: y - 0.6, width: 1.2, height: 1.2)), with: .color(model.ink.opacity(0.13))); x += step }; y += step }
                }.clipShape(RoundedRectangle(cornerRadius: 14)).allowsHitTesting(false)
                if dots.count > 1 {
                    Path { path in path.addLines(dots.map { position($0, size) }) }
                        .stroke(model.ink.opacity(0.25), style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                }
                ForEach(Array(dots.enumerated()).reversed(), id: \.offset) { index, dot in
                    Circle().fill(Color(nsColor: Self.color(at: dot)))
                        .frame(width: index == 0 ? 32 : 20, height: index == 0 ? 32 : 20)
                        .overlay(Circle().strokeBorder(.white, lineWidth: 3))
                        .shadow(color: .black.opacity(0.25), radius: 4, y: 1)
                        .scaleEffect(dragging == index ? 1.12 : 1)
                        .position(position(dot, size))
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                let point = CGPoint(x: min(1, max(0, (value.location.x - 18) / (size.width - 36))), y: min(1, max(0, (value.location.y - 50) / (size.height - 90))))
                if dragging == nil {
                    // Grab the nearest dot, as Arc does.
                    dragging = dots.indices.min { distance(dots[$0], value.startLocation, size) < distance(dots[$1], value.startLocation, size) } ?? 0
                    if dots.isEmpty { dots = [point] }
                }
                withAnimation(.interactiveSpring(response: 0.18)) { dots[dragging ?? 0] = point }
                apply()
            }.onEnded { _ in withAnimation(.spring(response: 0.25)) { dragging = nil } })
            .overlay(alignment: .top) {
                segmented([("system", "sparkles", "Auto"), ("light", "sun.max.fill", "Light"), ("dark", "moon.fill", "Dark")],
                          value: model.store.state.preferences.theme) { model.send("preferences", ["theme": $0]) }.padding(.top, 8)
            }
            .overlay(alignment: .bottom) {
                HStack(spacing: 14) {
                    Button { removeDot() } label: { Image(systemName: "minus").frame(width: 22, height: 22).contentShape(Rectangle()) }
                        .disabled(dots.count < 2).help("Remove a color").accessibilityLabel("Remove a color")
                    Button { addDot() } label: { Image(systemName: "plus").frame(width: 22, height: 22).contentShape(Rectangle()) }
                        .disabled(dots.count > 2).help("Add a color to the gradient").accessibilityLabel("Add a color")
                }.buttonStyle(.plain).font(.system(size: 13, weight: .medium)).foregroundStyle(model.ink.opacity(0.7)).padding(.bottom, 6)
            }
        }
        .frame(height: 262)
        .background(model.ink.opacity(0.04), in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .contain).accessibilityLabel("Theme color").accessibilityValue(SpacePalette.named(color).name)
        .accessibilityAdjustableAction { direction in
            guard !dots.isEmpty else { return }
            dots[0].x = (dots[0].x + (direction == .increment ? 1.0/24 : -1.0/24) + 1).truncatingRemainder(dividingBy: 1); apply()
        }
    }

    private func segmented(_ options: [(String, String, String)], value: String, select: @escaping (String) -> Void) -> some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.0) { id, icon, title in
                Button { select(id) } label: {
                    Image(systemName: icon).font(.system(size: 11, weight: .medium)).frame(width: 26, height: 22)
                        .background(value == id ? model.ink.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(RoundedRectangle(cornerRadius: 6))
                }.buttonStyle(.plain).foregroundStyle(model.ink.opacity(value == id ? 0.9 : 0.55)).help(title).accessibilityLabel(title).accessibilityValue(value == id ? "Selected" : "")
            }
        }
    }

    private func position(_ dot: CGPoint, _ size: CGSize) -> CGPoint {
        CGPoint(x: 18 + dot.x * (size.width - 36), y: 50 + dot.y * (size.height - 90))
    }
    private func distance(_ dot: CGPoint, _ location: CGPoint, _ size: CGSize) -> CGFloat {
        let p = position(dot, size); return hypot(p.x - location.x, p.y - location.y)
    }
    private func load() {
        let palette = SpacePalette.named(color)
        if let colors = SpacePalette.customColors(color) { dots = colors.map(Self.point) }
        else {
            // Presets open with three dots, like Arc: the color, its glow, and a soft companion between them.
            let accent = Self.point(for: NSColor(palette.accent)), glow = Self.point(for: NSColor(palette.glow))
            dots = [accent, glow, CGPoint(x: (accent.x + glow.x) / 2, y: max(0, min(accent.y, glow.y) - 0.35))]
        }
    }
    private func addDot() {
        guard let last = dots.last, dots.count < 3 else { return }
        withAnimation(.spring(response: 0.3)) { dots.append(CGPoint(x: (last.x + 0.12).truncatingRemainder(dividingBy: 1), y: last.y < 0.7 ? last.y + 0.18 : last.y - 0.3)) }
        apply()
    }
    private func removeDot() {
        guard dots.count > 1 else { return }
        withAnimation(.spring(response: 0.3)) { _ = dots.popLast() }
        apply()
    }
    private func apply() { model.send("space.color", id: spaceID, ["color": SpacePalette.customID(dots.map(Self.color))]) }
    private func choose(_ id: String) {
        model.send("space.color", id: spaceID, ["color": id])
        withAnimation(.spring(response: 0.3)) { load() }
    }
}

/// Arc-style wavy slider: the wave grows taller and stronger toward Vivid.
private struct IntensityWave: View {
    let value: CGFloat
    let ink: Color
    let change: (CGFloat) -> Void
    @State private var live: CGFloat?
    var body: some View {
        let current = live ?? value
        GeometryReader { geometry in
            let width = geometry.size.width - 14
            ZStack(alignment: .leading) {
                wave(width: geometry.size.width, height: geometry.size.height).stroke(ink.opacity(0.18), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                if current > 0.02 {
                    wave(width: geometry.size.width, height: geometry.size.height).trim(from: 0, to: 7/geometry.size.width + current * width / geometry.size.width)
                        .stroke(ink.opacity(0.55), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                }
                Capsule().fill(.white).frame(width: 12, height: 30).shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                    .offset(x: current * width + 1)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                let next = min(1, max(0, (drag.location.x - 7) / width)); live = next; change(next)
            }.onEnded { _ in live = nil })
        }
        .frame(height: 34)
        .accessibilityElement().accessibilityLabel("Color intensity").accessibilityValue("\(Int(current * 100)) percent")
        .accessibilityAdjustableAction { change(min(1, max(0, current + ($0 == .increment ? 0.1 : -0.1)))) }
    }
    private func wave(width: CGFloat, height: CGFloat) -> Path {
        Path { path in
            let mid = height / 2
            path.move(to: CGPoint(x: 0, y: mid))
            for x in stride(from: CGFloat(0), through: width, by: 1) {
                let amplitude = 3 + 7 * (x / width)
                path.addLine(to: CGPoint(x: x, y: mid + sin(x / width * .pi * 14) * amplitude))
            }
        }
    }
}
