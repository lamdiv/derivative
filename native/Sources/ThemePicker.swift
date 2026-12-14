import AppKit
import SwiftUI

/// Arc-style Space theme picker: drag a dot across a color field (add a second
/// dot for a two-color gradient), pick light / auto / dark and the intensity.
/// The window recolors live while dragging.
struct ThemePicker: View {
    @ObservedObject var model: BrowserModel
    let spaceID: String
    /// Dot positions in the field, 0…1 on both axes: x is hue, y runs from
    /// strong color at the top to a soft pastel at the bottom.
    @State private var dots: [CGPoint] = []
    @State private var dragging: Int?
    private let fieldHeight: CGFloat = 176

    private var space: BrowserSpace? { model.store.state.spaces.first { $0.id == spaceID } }
    private var color: String { space?.color ?? "lavender" }

    static func color(at point: CGPoint) -> NSColor {
        let y = min(1, max(0, point.y))
        return NSColor(hue: min(0.999, max(0, point.x)), saturation: 0.92 - 0.74 * y, brightness: 0.86 + 0.12 * y, alpha: 1).usingColorSpace(.sRGB)!
    }
    static func point(for color: NSColor) -> CGPoint {
        let c = color.usingColorSpace(.sRGB) ?? color
        return CGPoint(x: c.hueComponent, y: min(1, max(0, (0.92 - c.saturationComponent) / 0.74)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Theme").font(.system(size: 13, weight: .semibold))
                Text(space?.name ?? "").font(.system(size: 12)).foregroundStyle(.secondary)
                Spacer()
                Button { addOrRemoveDot() } label: {
                    Image(systemName: dots.count > 1 ? "minus" : "plus").font(.system(size: 11, weight: .semibold)).frame(width: 24, height: 24)
                        .background(model.ink.opacity(0.08), in: Circle())
                }.buttonStyle(.plain).help(dots.count > 1 ? "Use one color" : "Add a second color for a gradient")
                    .accessibilityLabel(dots.count > 1 ? "Remove second color" : "Add second color")
            }
            field
            HStack(spacing: 7) {
                ForEach(SpacePalette.all) { palette in
                    Button { choose(palette.id) } label: {
                        Circle().fill(LinearGradient(colors: [palette.accent, palette.glow], startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: 20, height: 20)
                            .overlay(Circle().strokeBorder(.white.opacity(color == palette.id ? 0.95 : 0), lineWidth: 2))
                            .shadow(color: .black.opacity(0.15), radius: 1, y: 0.5)
                            .contentShape(Circle())
                    }.buttonStyle(.plain).help(palette.name).accessibilityLabel(palette.name+" theme").accessibilityValue(color == palette.id ? "Selected" : "")
                }
            }.frame(maxWidth: .infinity)
            HStack(spacing: 8) {
                segmented([("system", "circle.lefthalf.filled", "Auto"), ("light", "sun.max", "Light"), ("dark", "moon", "Dark")],
                          value: model.store.state.preferences.theme) { model.send("preferences", ["theme": $0]) }
                segmented([("soft", "drop", "Soft"), ("vivid", "sparkles", "Vivid")],
                          value: model.store.state.preferences.colorIntensity ?? "soft") { model.send("preferences", ["colorIntensity": $0]) }
            }
        }
        .padding(16).frame(width: 300)
        .onAppear(perform: load)
        .onChange(of: color) { _, _ in if dragging == nil { load() } }
    }

    private var field: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 14)
                    .fill(LinearGradient(colors: stride(from: 0.0, through: 1.0, by: 1.0/12).map { Color(nsColor: Self.color(at: CGPoint(x: $0, y: 0))) }, startPoint: .leading, endPoint: .trailing))
                    .overlay(RoundedRectangle(cornerRadius: 14).fill(LinearGradient(colors: [.white.opacity(0), .white.opacity(0.78)], startPoint: .top, endPoint: .bottom)))
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
                if dots.count > 1 {
                    Path { path in path.move(to: position(dots[0], size)); path.addLine(to: position(dots[1], size)) }
                        .stroke(.white.opacity(0.8), style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                }
                ForEach(Array(dots.enumerated()), id: \.offset) { index, dot in
                    Circle().fill(Color(nsColor: Self.color(at: dot)))
                        .frame(width: index == 0 ? 24 : 18, height: index == 0 ? 24 : 18)
                        .overlay(Circle().strokeBorder(.white, lineWidth: 3))
                        .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
                        .scaleEffect(dragging == index ? 1.15 : 1)
                        .position(position(dot, size))
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                let point = CGPoint(x: min(1, max(0, value.location.x / size.width)), y: min(1, max(0, value.location.y / size.height)))
                if dragging == nil {
                    // Grab the nearest dot, as Arc does.
                    dragging = dots.indices.min { distance(dots[$0], value.startLocation, size) < distance(dots[$1], value.startLocation, size) } ?? 0
                    if dots.isEmpty { dots = [point] }
                }
                withAnimation(.interactiveSpring(response: 0.18)) { dots[dragging ?? 0] = point }
                apply()
            }.onEnded { _ in withAnimation(.spring(response: 0.25)) { dragging = nil } })
        }
        .frame(height: fieldHeight)
        .accessibilityElement().accessibilityLabel("Theme color").accessibilityValue(SpacePalette.named(color).name)
        .accessibilityAdjustableAction { direction in
            guard !dots.isEmpty else { return }
            dots[0].x = (dots[0].x + (direction == .increment ? 1.0/24 : -1.0/24) + 1).truncatingRemainder(dividingBy: 1); apply()
        }
    }

    private func segmented(_ options: [(String, String, String)], value: String, select: @escaping (String) -> Void) -> some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.0) { id, icon, title in
                Button { select(id) } label: {
                    Image(systemName: icon).font(.system(size: 12, weight: .medium)).frame(maxWidth: .infinity).frame(height: 26)
                        .background(value == id ? model.ink.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 7))
                        .contentShape(RoundedRectangle(cornerRadius: 7))
                }.buttonStyle(.plain).help(title).accessibilityLabel(title).accessibilityValue(value == id ? "Selected" : "")
            }
        }.padding(2).background(model.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: 9))
    }

    private func position(_ dot: CGPoint, _ size: CGSize) -> CGPoint {
        CGPoint(x: 10 + dot.x * (size.width - 20), y: 10 + dot.y * (size.height - 20))
    }
    private func distance(_ dot: CGPoint, _ location: CGPoint, _ size: CGSize) -> CGFloat {
        let p = position(dot, size); return hypot(p.x - location.x, p.y - location.y)
    }
    private func load() {
        let palette = SpacePalette.named(color)
        if let colors = SpacePalette.customColors(color) { dots = colors.map(Self.point) }
        else { dots = [Self.point(for: NSColor(palette.accent))] }
    }
    private func addOrRemoveDot() {
        withAnimation(.spring(response: 0.3)) {
            if dots.count > 1 { dots = [dots[0]] }
            else if let first = dots.first { dots.append(CGPoint(x: (first.x + 0.12).truncatingRemainder(dividingBy: 1), y: first.y)) }
        }
        apply()
    }
    private func apply() { model.send("space.color", id: spaceID, ["color": SpacePalette.customID(dots.map(Self.color))]) }
    private func choose(_ id: String) {
        model.send("space.color", id: spaceID, ["color": id])
        withAnimation(.spring(response: 0.3)) { load() }
    }
}
