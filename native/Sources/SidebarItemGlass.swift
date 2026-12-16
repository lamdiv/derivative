import SwiftUI

/// Quiet surfaces inside the sidebar. A single outer glass layer provides the
/// translucency; individual rows don't each need their own animated backdrop.
private struct SidebarItemGlass: ViewModifier {
    @ObservedObject var model: BrowserModel
    var radius: CGFloat
    var selected: Bool
    var hovered: Bool
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: radius, style: .continuous) }
    private var opacity: Double {
        model.dark ? (selected ? 0.14 : hovered ? 0.07 : 0.035) : (selected ? 0.92 : hovered ? 0.68 : 0.43)
    }
    func body(content: Content) -> some View {
        content.background {
            shape.fill(.white.opacity(opacity))
            if selected { shape.fill(model.accent.opacity(model.dark ? 0.09 : 0.10)) }
        }
        // Like Arc: no outline. The current tab reads as a brighter, slightly raised surface.
        .shadow(color: .black.opacity(selected ? (model.dark ? 0.22 : 0.08) : 0), radius: selected ? 4 : 0, y: 1)
        .animation(.easeOut(duration: 0.10), value: hovered)
    }
}

extension View {
    @MainActor func sidebarItemGlass(_ model: BrowserModel, radius: CGFloat, selected: Bool = false, hovered: Bool = false) -> some View {
        modifier(SidebarItemGlass(model: model, radius: radius, selected: selected, hovered: hovered))
    }
}
