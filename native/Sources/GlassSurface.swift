import SwiftUI

private typealias GlassEnvironment<Value> = SwiftUI.Environment<Value>

enum GlassSurfaceKind { case sidebar, panel, search, control }

private struct GlassSurface: ViewModifier {
    var dark: Bool
    var accent: Color
    var surface: Color
    var glow: Color
    var third: Color? = nil
    var radius: CGFloat
    var kind: GlassSurfaceKind
    var elevated: Bool
    @GlassEnvironment(\.accessibilityReduceTransparency) private var reduceTransparency
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: radius, style: .continuous) }

    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 26, *), !reduceTransparency, kind == .sidebar {
            content.background {
                shape.fill(LinearGradient(colors: [surface.opacity(0.96), glow.opacity(0.92)] + (third.map { [$0.opacity(0.92)] } ?? []), startPoint: .topLeading, endPoint: .bottomTrailing))
                    .allowsHitTesting(false)
            }.glassEffect(.regular.tint(accent.opacity(dark ? 0.03 : 0.06)), in: shape)
        } else {
            // Reading and editing surfaces stay stable while their contents
            // change. Glass belongs at the outer edge, not over live text.
            content.background {
                if kind == .control {
                    shape.fill(.white.opacity(dark ? 0.055 : 0.50))
                } else {
                    if !reduceTransparency && kind != .sidebar { shape.fill(.regularMaterial) }
                    if kind == .sidebar { shape.fill(LinearGradient(colors: [surface, glow] + (third.map { [$0] } ?? []), startPoint: .topLeading, endPoint: .bottomTrailing).opacity(reduceTransparency ? 1 : 0.95)) }
                    else { shape.fill(surface.opacity(reduceTransparency ? 1 : 0.985)) }
                }
            }.overlay {
                shape.strokeBorder(LinearGradient(colors: [.white.opacity(dark ? 0.12 : 0.60), .white.opacity(dark ? 0.035 : 0.22)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: kind == .control ? 0.5 : 0.75)
                    .allowsHitTesting(false)
            }.shadow(color: .black.opacity(elevated ? (dark ? 0.13 : 0.065) : 0), radius: 18, y: 6)
        }
    }
}
extension View {
    @MainActor func derivativeGlass(_ model: BrowserModel, radius: CGFloat, kind: GlassSurfaceKind, elevated: Bool = false) -> some View {
        modifier(GlassSurface(dark: model.dark, accent: model.accent, surface: kind == .sidebar ? model.sidebarSurface : model.surface, glow: kind == .sidebar ? model.sidebarGlow : model.surface, third: kind == .sidebar ? model.sidebarThird : nil, radius: radius, kind: kind, elevated: elevated))
    }
}
