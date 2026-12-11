import SwiftUI

struct FavoriteTile: View {
    @ObservedObject var model: BrowserModel
    let favorite: BrowserFavorite
    @SidebarRowState<Bool> private var hovered = false
    private var active: Bool { model.store.active?.favoriteId == favorite.id }
    private var opened: Bool { model.store.currentTabs.contains { $0.favoriteId == favorite.id } }
    var body: some View {
        Button { model.openFavorite(favorite.id) } label: {
            SiteIcon(url: favorite.url, title: favorite.name, size: 23)
                .frame(maxWidth: .infinity).frame(height: 43)
                .background { tile }
                .contentShape(RoundedRectangle(cornerRadius: 12))
        }.buttonStyle(SidebarImmediateButtonStyle()).help(favorite.name).accessibilityLabel("Open favorite "+favorite.name)
            .accessibilityValue(active ? "Active tab" : opened ? "Tab open" : "Not open")
            .onDrag { hovered = false; return model.provider("favorite:"+favorite.id) }
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(active ? Color.white.opacity(model.dark ? 0.55 : 0.95) : opened ? model.accent.opacity(0.45) : Color.white.opacity(model.dark ? 0.06 : 0.6), lineWidth: active ? 2 : opened ? 1 : 0.5)
                    .allowsHitTesting(false)
            }
            .scaleEffect(model.dragging == "favorite:"+favorite.id ? 0.96 : hovered ? 1.01 : 1)
            .onHover { hovered = $0 }.animation(.easeOut(duration: 0.12), value: hovered)
            .animation(.easeOut(duration: 0.12), value: active)
            .animation(.easeOut(duration: 0.12), value: opened)
            .onDrop(of: [derivativeDragType], delegate: SidebarDrop(model: model, kind: "favorite", id: favorite.id))
            .contextMenu { actions }
    }
    // Solid tiles, Arc-style: the sidebar glass doesn't show through, and the
    // open favorite lifts into a lighter, clearly selected card.
    private var tile: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        // A solid base in the sidebar's own tint, lifted with white, so tiles
        // match the Space color instead of reading as neutral grey.
        let lift = model.dark ? (active ? 0.26 : hovered ? 0.10 : 0.06) : (active ? 0.92 : hovered ? 0.72 : 0.50)
        return ZStack { shape.fill(model.sidebarSurface); shape.fill(Color.white.opacity(lift)) }
            .shadow(color: .black.opacity(active ? (model.dark ? 0.35 : 0.10) : 0), radius: active ? 4 : 0, y: active ? 1 : 0)
            .allowsHitTesting(false)
    }
    @ViewBuilder private var actions: some View {
        Button("Open") { model.openFavorite(favorite.id) }
        if opened {
            Button("Close Tab") { model.send("favorite.close", id: favorite.id) }
        }
        Button("Edit favorite") { model.send("favorite.edit", id: favorite.id) }
        Button("Copy address") { model.send("copy", id: favorite.url) }
        Menu("Move to Space") {
            ForEach(model.store.state.spaces.filter { $0.id != favorite.spaceId }) { space in
                Button(space.name) { model.send("favorite.move", id: favorite.id, ["spaceId": space.id]) }
                    .disabled(model.store.favorites(in: space.id).count >= 12)
            }
        }.disabled(model.store.state.spaces.count < 2)
        Divider()
        Button("Remove favorite") { model.store.deleteFavorite(favorite.id) }
    }
}
