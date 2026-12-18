import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers

typealias SidebarRowState<Value> = SwiftUI.State<Value>

struct SidebarImmediateButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label.opacity(configuration.isPressed ? 0.72 : 1) }
}

let derivativeDragType = UTType(exportedAs: "app.derivative.browser.item", conformingTo: .data)

struct BrowserDownload: Identifiable {
    var id: String, name: String, path: String, status: String
    var received: Double, total: Double
}
@MainActor final class BrowserModel: ObservableObject {
    let store: BrowserStore
    let browserImport = BrowserImportModel()
    let passwordImport = PasswordImportModel()
    private var subscription: AnyCancellable?
    @Published var expanded = false
    @Published var pinned = true
    @Published var expandedSidebarMode = "hover"
    var effectiveSidebarMode: String { expanded ? expandedSidebarMode : store.state.preferences.sidebarMode }
    @Published var dark = true
    @Published var error = ""
    @Published var splitIDs: [String] = []
    /// The split stays as a group while you visit other tabs (like Arc); it's on
    /// screen only while one of its two tabs is the current tab.
    var splitShown: Bool { splitIDs.count == 2 && splitIDs.contains(store.state.activeTabId ?? "") }
    /// ⌃⇧= opens an empty pane beside this tab until you pick what goes in it.
    @Published var splitPendingBase: String?
    /// The two panes on screen: a split, or a tab plus the empty pane being filled.
    var paneIDs: [String] {
        if splitShown { return splitIDs }
        if let base = splitPendingBase, base == store.state.activeTabId { return [base, ""] }
        return []
    }
    @Published var swipeOffset: CGFloat = 0
    @Published var swipeOutgoing: NSImage?
    @Published var swipeOutgoingOffset: CGFloat = 0
    @Published var swipeOutgoingOrigin: CGPoint = .zero
    @Published var swipeEdge: String?
    @Published var dragging: String?
    @Published var dropTarget: String?
    @Published var downloads: [BrowserDownload] = []
    @Published var downloadsExpanded = false
    @Published var peekTitle = ""
    @Published var permissionsRevision = 0
    @Published var welcomeStep = 0
    @Published var blockedPopups = 0
    var privatePermissions: [String: String] = [:]
    var hoverLink = ""
    @Published var linkStatusText = ""
    @Published var hoverModifiers: NSEvent.ModifierFlags = []
    @Published var peekURL = ""
    /// The latest download, shown as a small card above the sidebar footer.
    @Published var downloadToast: BrowserDownload?
    var downloadToastWork: DispatchWorkItem?
    var downloadsHoverWork: DispatchWorkItem?
    var downloadsHovering = false
    /// Hover opens the downloads panel after a short pause; leaving both the
    /// button and the panel closes it. A click still toggles it.
    func hoverDownloads(_ inside: Bool) {
        downloadsHovering = inside
        downloadsHoverWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if self.downloadsHovering != self.downloadsExpanded { self.downloadsExpanded = self.downloadsHovering }
        }
        downloadsHoverWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (inside ? 0.25 : 0.4), execute: work)
    }
    func showDownloadToast(_ item: BrowserDownload) {
        downloadToastWork?.cancel()
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { downloadToast = item }
        guard item.status != "progressing" && item.status != "choosing" else { return }
        let work = DispatchWorkItem { [weak self] in withAnimation(.easeOut(duration: 0.2)) { self?.downloadToast = nil } }
        downloadToastWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: work)
    }
    @Published var siteControlsOpen = false
    @Published var extensions: [InstalledExtension] = []
    /// A Web Store extension just added in this Space: Site controls points it out once.
    @Published var addedExtension: InstalledExtension?
    @Published var pinnedExtensions: [String] = []
    @Published var extensionPopupID: String?
    /// "pinned" anchors the popup to its address-bar icon, "address" to the address bar.
    @Published var extensionPopupAnchor = "address"
    @Published var extensionPopupSize = CGSize(width: 320, height: 200)
    var pinnedExtensionItems: [InstalledExtension] { pinnedExtensions.compactMap { id in extensions.first { $0.id == id } } }
    @Published var pageZoom = 100
    @Published var zoomIndicatorVisible = false
    @Published var clearingTabs = false
    @Published var settingsSection = "Appearance"
    @Published var newSpaceName = ""
    @Published var newSpaceColor = "blush"
    /// The Space whose theme picker is open in the sidebar.
    @Published var themePickerSpace: String?
    @Published var passwordOffer: PasswordOffer?
    @Published var recentIDs: [String] = []
    @Published var recentIndex = 0
    @Published var sleepingIDs: Set<String> = []
    @Published var audibleIDs: Set<String> = []
    @Published var mutedIDs: Set<String> = []
    var action: (String, [String: String]) -> Void = { _, _ in }
    var search: () -> Void = {}
    var newSearch: () -> Void = {}
    var toggle: () -> Void = {}
    var selectTab: (String) -> Void = { _ in }
    var closeTab: (String) -> Void = { _ in }
    var selectSpace: (String) -> Void = { _ in }
    var openFavorite: (String) -> Void = { _ in }
    var duplicate: (String) -> Void = { _ in }
    var title: String { store.active?.title ?? "New tab" }
    var address: String { store.active?.url ?? "" }
    var displayAddress: String { SavedBrowserState.displayAddress(address) }
    var canBack: Bool { store.active?.canBack ?? false }
    var canForward: Bool { store.active?.canForward ?? false }
    var ink: Color { dark ? Color(red: 0.94, green: 0.94, blue: 0.96) : Color(red: 0.18, green: 0.19, blue: 0.22) }
    var palette: SpacePalette { .named(store.space.color) }
    var strength: CGFloat { SpacePalette.strength(store.state.preferences.colorIntensity) }
    var vivid: Bool { strength >= 0.5 }
    var surface: Color { palette.surface(dark: dark, strength: strength) }
    var sidebarSurface: Color { palette.sidebar(dark: dark, strength: strength) }
    var sidebarGlow: Color { palette.sidebarGlow(dark: dark, strength: strength) }
    var sidebarThird: Color? { palette.sidebarThird(dark: dark, strength: strength) }
    var wash: Color { dark ? .white.opacity(0.065) : .black.opacity(0.035) }
    var accent: Color { palette.accent }
    init(store: BrowserStore) {
        self.store = store
        subscription = store.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }
    func send(_ name: String, id: String = "", _ values: [String: String] = [:]) { var values = values; values["id"] = id; action(name, values) }
    func pin(_ id: String) {
        guard let index = store.state.tabs.firstIndex(where: { $0.id == id }) else { return }
        store.state.tabs[index].pinned.toggle(); store.state.tabs[index].favoriteId = nil; store.state.tabs[index].folderId = nil; store.persist()
    }
    func provider(_ token: String) -> NSItemProvider {
        dragging = token
        let provider = NSItemProvider()
        let data = Data(token.utf8)
        provider.registerDataRepresentation(forTypeIdentifier: derivativeDragType.identifier, visibility: .ownProcess) { complete in complete(data, nil); return nil }
        return provider
    }
}
struct SpaceGlyph: View {
    let icon: String
    var body: some View {
        if NSImage(systemSymbolName: icon, accessibilityDescription: nil) != nil { Image(systemName: icon) }
        else { Text(icon) }
    }
}
struct SiteIcon: View {
    let url: String
    let title: String
    var size: CGFloat = 16
    var allowsNetwork = true
    var networkDelay: UInt64 = 0
    @SidebarRowState<NSImage?> private var icon = nil
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Group {
            if let icon {
                if scheme == .dark && FaviconLoader.shared.isDarkMonochrome(icon) { Image(nsImage: icon).resizable().scaledToFit().colorInvert() }
                else { Image(nsImage: icon).resizable().scaledToFit() }
            }
            else { Text(String(title.prefix(1)).uppercased()).font(.system(size: size*0.7, weight: .semibold)).frame(maxWidth: .infinity, maxHeight: .infinity).background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 4)) }
        }.frame(width: size, height: size).accessibilityHidden(true)
            .task(id: "\(allowsNetwork):\(url)") {
                let cached = allowsNetwork ? FaviconLoader.shared.cachedImage(for: url) : nil
                if icon !== cached { icon = cached }
                guard allowsNetwork, cached == nil else { return }
                if networkDelay > 0 {
                    do { try await Task.sleep(nanoseconds: networkDelay) } catch { return }
                }
                guard !Task.isCancelled else { return }
                let loaded = await FaviconLoader.shared.image(for: url)
                if !Task.isCancelled, icon == nil || loaded != nil { icon = loaded }
            }
            .onReceive(NotificationCenter.default.publisher(for: FaviconLoader.updated)) { _ in
                if allowsNetwork, let fresh = FaviconLoader.shared.cachedImage(for: url), fresh !== icon { icon = fresh }
            }
    }
}

struct SidebarView: View {
    @ObservedObject var model: BrowserModel
    @SidebarRowState<Bool> private var newTabHovered = false
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            header
            if model.store.active != nil { SidebarAddressBar(model: model) }
            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    HStack { Text("Favorites").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary); Spacer()
                        if model.store.currentFavorites.count < 12 { Button { model.send("favorite.edit") } label: { Image(systemName: "plus").font(.system(size: 11)) }.accessibilityLabel("Add favorite") }
                    }
                    favorites
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 8) {
                            SpaceGlyph(icon: model.store.space.icon).foregroundStyle(model.accent)
                            Text(model.store.space.name).font(.system(size: 13, weight: .semibold))
                            Spacer()
                            if model.store.isPrivate {
                                Button("End") { model.send("private.close") }.buttonStyle(.plain).font(.system(size: 10, weight: .semibold))
                                    .padding(.horizontal, 9).padding(.vertical, 4).background(model.wash, in: Capsule())
                                    .help("End private browsing").accessibilityLabel("End private browsing")
                            }
                            Menu { if model.store.isPrivate { Button("End private browsing") { model.send("private.close") } }; Button("New folder") { model.send("folder.create") }; Button("Archived tabs…") { model.send("command.archive") }; Button("Edit theme…") { model.themePickerSpace = model.store.space.id }; Button("Rename Space") { model.send("space.rename", id: model.store.space.id) }; Button("Space settings") { model.settingsSection = "Spaces"; model.send("settings") } } label: { Image(systemName: "ellipsis") }.menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 22)
                        }.padding(.vertical, 6)
                        .popover(isPresented: Binding(get: { model.themePickerSpace != nil }, set: { if !$0 { model.themePickerSpace = nil } }), arrowEdge: model.store.state.preferences.sidebarSide == "right" ? .leading : .trailing) {
                            ThemePicker(model: model, spaceID: model.themePickerSpace ?? model.store.space.id)
                        }
                        if model.store.isPrivate {
                            // The header already says "Private"; one quiet line says what that means.
                            Text("No history, cookies, or logins are kept.").font(.system(size: 10)).foregroundStyle(.secondary).padding(.top, -6)
                        }
                        if !pinnedEmpty {
                            VStack(alignment: .leading, spacing: 5) {
                                groupLabel("Pinned", pinned: true)
                                ForEach(sidebarRows(model, { $0.pinned && $0.folderId == nil })) { row in
                                    if let tab = row.tab { NativeTabRow(model: model, tab: tab) } else { NativeSplitGroup(model: model).background { splitProbe() } }
                                }
                                ForEach(model.store.state.folders.filter { $0.spaceId == model.store.state.activeSpaceId }) { folder in FolderRow(model: model, folder: folder) }
                            }.frame(maxWidth: .infinity, alignment: .topLeading).padding(.bottom, 4).contentShape(Rectangle())
                                .onDrop(of: [derivativeDragType], delegate: SidebarDrop(model: model, kind: "pinned", id: model.store.state.activeSpaceId))
                            Divider().opacity(0.25).padding(.vertical, 4)
                        }
                        VStack(alignment: .leading, spacing: 5) {
                            groupLabel("Today", pinned: false)
                            ForEach(sidebarRows(model, { !$0.pinned })) { row in
                                if let tab = row.tab { NativeTabRow(model: model, tab: tab) } else { NativeSplitGroup(model: model).background { splitProbe() } }
                            }
                            if model.store.active != nil {
                                Button(action: model.newSearch) {
                                    Label("New tab", systemImage: "plus").font(.system(size: 12))
                                        .foregroundStyle(newTabHovered ? model.ink : model.ink.opacity(0.5))
                                        .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                                        .contentShape(Rectangle())
                                }.buttonStyle(SidebarImmediateButtonStyle()).accessibilityLabel("New tab")
                                    .background {
                                        RoundedRectangle(cornerRadius: 10).fill(model.wash.opacity(newTabHovered ? 0.65 : 0))
                                            .animation(.easeOut(duration: 0.09), value: newTabHovered).allowsHitTesting(false)
                                    }.onHover { newTabHovered = $0 }
                            }
                            if visibleTabs.isEmpty && model.store.active == nil { Text("A little room for something new.").font(.system(size: 11)).foregroundStyle(.secondary).padding(.vertical, 14) }
                        }.frame(maxWidth: .infinity, minHeight: 55, alignment: .topLeading).contentShape(Rectangle())
                            .onDrop(of: [derivativeDragType], delegate: SidebarDrop(model: model, kind: "today", id: model.store.state.activeSpaceId))
                        if pinnedEmpty && draggingTab {
                            // Nothing pinned: a slim target appears only while dragging a tab. It sits below
                            // the tabs so nothing above shifts under the pointer as a drag starts.
                            HStack(spacing: 6) { Image(systemName: "pin"); Text("Drop here to pin") }
                                .font(.system(size: 11, weight: .medium)).foregroundStyle(model.dropTarget == "pinned:"+model.store.state.activeSpaceId ? model.ink : model.ink.opacity(0.55))
                                .frame(maxWidth: .infinity, minHeight: 34)
                                .background(RoundedRectangle(cornerRadius: 10).fill(model.accent.opacity(model.dropTarget == "pinned:"+model.store.state.activeSpaceId ? 0.22 : 0.08)))
                                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(model.accent.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                                .contentShape(Rectangle())
                                .onDrop(of: [derivativeDragType], delegate: SidebarDrop(model: model, kind: "pinned", id: model.store.state.activeSpaceId))
                                .transition(.opacity).padding(.top, 6)
                        }
                    }
                }.padding(.bottom, 4)
                    .background(SidebarSpaceCaptureAnchor().allowsHitTesting(false))
                    .offset(x: model.swipeOffset)
                    .overlay(alignment: .topLeading) {
                        if let image = model.swipeOutgoing {
                            Image(nsImage: image).resizable().frame(width: image.size.width, height: image.size.height)
                                .offset(x: model.swipeOutgoingOffset + model.swipeOutgoingOrigin.x, y: model.swipeOutgoingOrigin.y)
                                .allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
            }.scrollIndicators(.hidden)
                .contentShape(Rectangle())
                .onDrop(of: [derivativeDragType], delegate: SidebarDrop(model: model, kind: "today", id: model.store.state.activeSpaceId))
                .background(SidebarSpaceCaptureAnchor(identifier: "sidebar-space-viewport").allowsHitTesting(false))
                .overlay(alignment: .bottom) {
                    if let edge = model.swipeEdge {
                        Text(edge).font(.system(size: 10, weight: .medium)).padding(.horizontal, 12).padding(.vertical, 7)
                            .derivativeGlass(model, radius: 12, kind: .control).padding(.bottom, 6)
                            .allowsHitTesting(false).transition(.opacity)
                    }
                }
            if !model.error.isEmpty { Text(model.error).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(3) }
            SidebarUpdateButton(model: model)
            if let toast = model.downloadToast, !model.downloadsExpanded {
                DownloadToast(model: model, item: toast)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            footer
        }
        .buttonStyle(.plain).padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(model.ink)
        .derivativeGlass(model, radius: 14, kind: .sidebar)
        .preferredColorScheme(model.dark ? .dark : .light)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .animation(.easeOut(duration: 0.16), value: model.store.currentFavorites.map(\.id))
        .animation(.spring(response: 0.26, dampingFraction: 0.9), value: draggingTab)
        .onDrop(of: [derivativeDragType], delegate: SidebarDrop(model: model, kind: "sidebar", id: ""))
    }
    private var draggingTab: Bool { model.dragging.map { $0.hasPrefix("tab:") || $0.hasPrefix("favorite:") } ?? false }
    private var pinnedEmpty: Bool {
        !visibleTabs.contains { $0.pinned && $0.folderId == nil } && !model.store.state.folders.contains { $0.spaceId == model.store.state.activeSpaceId } && splitAnchor?.pinned != true
    }
    private var splitAnchor: BrowserTab? { model.store.state.tabs.first { $0.id == model.splitIDs.first } }
    private var visibleTabs: [BrowserTab] { model.store.currentTabs.filter { $0.favoriteId == nil && !model.splitIDs.contains($0.id) } }
    private var header: some View {
        HStack(spacing: 8) {
            if !model.expanded { Spacer().frame(width: 64) }
            Button(action: model.toggle) { Image(systemName: model.store.state.preferences.sidebarOnRight ? "sidebar.right" : "sidebar.left") }.help("Show or hide sidebar · ⌘S").accessibilityLabel("Toggle sidebar")
            Spacer(minLength: 8)
            Button { DerivativeBack() } label: { Image(systemName: "arrow.left") }.disabled(!model.canBack).accessibilityLabel("Go back")
            Button { DerivativeForward() } label: { Image(systemName: "arrow.right") }.disabled(!model.canForward).accessibilityLabel("Go forward")
            Button { model.store.active?.loading == true ? DerivativeStop() : DerivativeReload() } label: { Image(systemName: model.store.active?.loading == true ? "xmark" : "arrow.clockwise") }.accessibilityLabel(model.store.active?.loading == true ? "Stop loading" : "Reload page")
        }.font(.system(size: 15, weight: .medium)).frame(height: 28)
            .background { if ProcessInfo.processInfo.environment["DERIVATIVE_NATIVE_TEST_DIRECTORY"] != nil { SidebarLayoutProbe() } }
    }
    private var favorites: some View {
        VStack(spacing: 7) {
            let rows = favoriteRowSizes(model.store.currentFavorites.count, perRow: favoritesPerRow(sidebarWidth: model.store.state.preferences.sidebarWidth))
            ForEach(Array(rows.enumerated()), id: \.offset) { row, count in
                let start = rows.prefix(row).reduce(0, +)
                HStack(spacing: 7) {
                    ForEach(Array(model.store.currentFavorites.dropFirst(start).prefix(count))) { favorite in
                        FavoriteTile(model: model, favorite: favorite)
                    }
                }
            }
        }.frame(maxWidth: .infinity, minHeight: model.store.currentFavorites.isEmpty ? 43 : 0)
            .overlay { if model.store.currentFavorites.isEmpty { Text("Your favorite places go here").font(.system(size: 11)).foregroundStyle(.secondary).allowsHitTesting(false) } }
            .contentShape(Rectangle()).onDrop(of: [derivativeDragType], delegate: SidebarDrop(model: model, kind: "favoriteGrid", id: ""))
    }
    private func groupLabel(_ title: String, pinned: Bool) -> some View {
        HStack {
            Text(title).font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
            Spacer()
            if !pinned && model.store.currentTabs.contains(where: { !$0.pinned && $0.favoriteId == nil }) {
                Button { model.send("tabs.clear") } label: {
                    Text(model.clearingTabs ? "Clearing…" : "Clear").font(.system(size: 10, weight: .medium)).padding(.horizontal, 5).padding(.vertical, 4).contentShape(Rectangle())
                }.buttonStyle(SidebarImmediateButtonStyle()).foregroundStyle(.secondary)
                    .disabled(model.clearingTabs).accessibilityLabel("Clear tabs in this Space, except the current one")
                    .help("Close regular tabs in this Space. Keep favorites and pinned tabs. Reopen with ⇧⌘T.")
            }
        }.padding(.vertical, 2).frame(maxWidth: .infinity, alignment: .leading)
            .onDrop(of: [derivativeDragType], delegate: SidebarDrop(model: model, kind: pinned ? "pinned" : "today", id: model.store.state.activeSpaceId))
    }
    private var footer: some View {
        HStack(spacing: 4) {
            SidebarDownloads(model: model)
            GeometryReader { geometry in
                ScrollView(.horizontal) { HStack(spacing: 4) {
            ForEach(model.store.state.spaces) { space in
                Button { model.selectSpace(space.id) } label: { SpaceGlyph(icon: space.icon).font(.system(size: 12)).frame(width: 25, height: 25).background(model.wash.opacity(model.store.state.activeSpaceId == space.id ? 1 : 0), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(model.dropTarget == "space:"+space.id ? model.accent : .clear, lineWidth: 1).allowsHitTesting(false)) }
                    .help(space.name).accessibilityLabel("Switch to \(space.name) Space")
                    .onDrag { model.provider("space:"+space.id) }
                    .onDrop(of: [derivativeDragType], delegate: SidebarDrop(model: model, kind: "space", id: space.id))
                    .contextMenu { Button("Edit theme…") { model.selectSpace(space.id); model.themePickerSpace = space.id }; Button("Rename Space") { model.send("space.rename", id: space.id) }; Button("Delete empty Space") { model.send("space.delete", id: space.id) }.disabled(model.store.state.spaces.count == 1 || model.store.state.tabs.contains { $0.spaceId == space.id }) }
            }
                }.frame(minWidth: geometry.size.width) }.scrollIndicators(.hidden)
            }.frame(height: 27)
            Button { model.send("settings") } label: { Image(systemName: "slider.horizontal.3").font(.system(size: 13)).frame(width: 22) }.accessibilityLabel("Settings")
        }.frame(height: 28)
    }
}
private struct SidebarSpaceCaptureAnchor: NSViewRepresentable {
    var identifier = "sidebar-space-content"
    func makeNSView(context: Context) -> NSView {
        let view = NSView(); view.identifier = NSUserInterfaceItemIdentifier(identifier); return view
    }
    func updateNSView(_ view: NSView, context: Context) {}
}
struct NativeTabRow: View {
    @ObservedObject var model: BrowserModel
    let tab: BrowserTab
    @SidebarRowState<Bool> private var hovered = false
    @SidebarRowState<Bool> private var closeHovered = false
    var body: some View {
        HStack(spacing: 0) {
            Button { model.selectTab(tab.id) } label: {
                HStack(spacing: 9) {
                    if tab.loading { ProgressView().controlSize(.mini).frame(width: 16) }
                    else { SiteIcon(url: tab.url, title: tab.title).opacity(model.sleepingIDs.contains(tab.id) ? 0.5 : 1) }
                    Text(tab.title).lineLimit(1).opacity(model.sleepingIDs.contains(tab.id) ? 0.6 : 1); Spacer(minLength: 0)
                }.padding(.leading, 10).frame(maxWidth: .infinity).frame(height: 34).contentShape(Rectangle())
                    .background { if ProcessInfo.processInfo.environment["DERIVATIVE_NATIVE_TEST_DIRECTORY"] != nil { SidebarLayoutProbe(id: "sidebar-tab-select:"+tab.id).allowsHitTesting(false) } }
            }.accessibilityLabel("Select tab \(tab.title)")
                .overlay { TabDragSurface(model: model, tabID: tab.id).accessibilityHidden(true) }
            if model.audibleIDs.contains(tab.id) || model.mutedIDs.contains(tab.id) {
                let muted = model.mutedIDs.contains(tab.id)
                Button { model.send("tab.mute", id: tab.id, ["muted": String(!muted)]) } label: {
                    Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill").font(.system(size: 10, weight: .medium))
                        .foregroundStyle(muted ? model.ink.opacity(0.45) : model.accent)
                        .frame(width: 22, height: 34).contentShape(Rectangle())
                }.accessibilityLabel(muted ? "Unmute tab \(tab.title)" : "Mute tab \(tab.title)").help(muted ? "Unmute tab" : "Mute tab")
            }
            Button { model.closeTab(tab.id) } label: {
                Image(systemName: "xmark").font(.system(size: 9, weight: .medium))
                    .foregroundStyle(closeHovered ? model.ink : model.ink.opacity(0.5))
                    .frame(width: 30, height: 34).contentShape(Rectangle())
                    .background { if closeHovered { RoundedRectangle(cornerRadius: 7).fill(model.wash).padding(4).allowsHitTesting(false) } }
                    .background { if ProcessInfo.processInfo.environment["DERIVATIVE_NATIVE_TEST_DIRECTORY"] != nil { SidebarLayoutProbe(id: "sidebar-tab-close:"+tab.id).allowsHitTesting(false) } }
            }.accessibilityLabel("Close tab \(tab.title)").onHover { closeHovered = $0 }
        }.frame(maxWidth: .infinity).contentShape(Rectangle()).buttonStyle(SidebarImmediateButtonStyle())
        .font(.system(size: 12))
        .sidebarItemGlass(model, radius: 10, selected: tab.id == model.store.state.activeTabId, hovered: hovered)
        .onHover { hovered = $0 }
        .overlay {
            if model.dropTarget == "split:"+tab.id { HStack { Image(systemName: "rectangle.split.2x1"); Text("Drop to split").font(.system(size: 11)) }.frame(maxWidth: .infinity, maxHeight: .infinity).background(model.accent.opacity(0.75), in: RoundedRectangle(cornerRadius: 10)).allowsHitTesting(false) }
            if model.dropTarget == "before:"+tab.id { VStack { Capsule().fill(model.accent).frame(height: 2); Spacer() }.allowsHitTesting(false) }
            if model.dropTarget == "after:"+tab.id { VStack { Spacer(); Capsule().fill(model.accent).frame(height: 2) }.allowsHitTesting(false) }
        }
        .onDrop(of: [derivativeDragType], delegate: SidebarDrop(model: model, kind: "tab", id: tab.id))
        .contextMenu {
            Button("Open in Split View") { model.send("split.empty", id: tab.id) }
            if let active = model.store.active, active.id != tab.id { Button("Split with Current Tab") { model.send("split.open", id: tab.id) } }
            Divider()
            Button("Copy Address") { model.send("copy", id: tab.url) }
            Button("Duplicate Tab") { model.duplicate(tab.id) }
            Button("Reload") { model.send("tab.reload", id: tab.id) }
            if model.audibleIDs.contains(tab.id) || model.mutedIDs.contains(tab.id) {
                Button(model.mutedIDs.contains(tab.id) ? "Unmute Tab" : "Mute Tab") { model.send("tab.mute", id: tab.id, ["muted": model.mutedIDs.contains(tab.id) ? "false" : "true"]) }
            }
            Divider()
            Button(tab.pinned ? "Unpin Tab" : "Pin Tab") { model.pin(tab.id) }
            Button("Add to Favorites") { model.send("tab.favorite", id: tab.id) }.disabled(model.store.currentFavorites.count >= 12)
            if model.store.state.spaces.count > 1 {
                Menu("Move to Space") { ForEach(model.store.state.spaces.filter { $0.id != tab.spaceId }) { space in Button(space.name) { model.send("tab.place", id: tab.id, ["spaceId": space.id, "pinned": tab.pinned ? "true" : "false"]) } } }
            }
            let folders = model.store.state.folders.filter { $0.spaceId == tab.spaceId }
            if !folders.isEmpty {
                Menu("Move to Folder") { ForEach(folders) { folder in Button(folder.name) { model.send("tab.place", id: tab.id, ["folderId": folder.id, "pinned": "true"]) } } }
            }
            Divider()
            Button("Close Tab") { model.closeTab(tab.id) }
            Button("Close Other Tabs") { model.send("tab.closeOthers", id: tab.id) }
            Button("Close Tabs Below") { model.send("tab.closeBelow", id: tab.id) }
        }
    }
}
struct FolderRow: View {
    @ObservedObject var model: BrowserModel
    let folder: BrowserFolder
    @SidebarRowState<Bool> private var hovered = false
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Button { model.store.toggleFolder(folder.id) } label: { HStack(spacing: 8) { Image(systemName: folder.collapsed ? "chevron.right" : "chevron.down").font(.system(size: 9)); Image(systemName: folder.collapsed ? "folder" : "folder.fill"); Text(folder.name).lineLimit(1).help(folder.name); Spacer() }.font(.system(size: 12)).padding(9).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }
                .buttonStyle(SidebarImmediateButtonStyle())
                .sidebarItemGlass(model, radius: 9, hovered: hovered).onHover { hovered = $0 }
                .onDrag { model.provider("folder:"+folder.id) }
                .onDrop(of: [derivativeDragType], delegate: SidebarDrop(model: model, kind: "folder", id: folder.id))
                .contextMenu { Button("Rename folder") { model.send("folder.rename", id: folder.id) }; Button("Remove folder · keep tabs") { model.store.deleteFolder(folder.id) } }
            if !folder.collapsed {
                ForEach(sidebarRows(model, { $0.folderId == folder.id })) { row in
                    if let tab = row.tab { NativeTabRow(model: model, tab: tab).padding(.leading, 10) } else { NativeSplitGroup(model: model).background { splitProbe() }.padding(.leading, 10) }
                }
                if !model.store.currentTabs.contains(where: { $0.folderId == folder.id }) { Text("Drag tabs here").font(.system(size: 10)).foregroundStyle(.secondary).padding(10).frame(maxWidth: .infinity).onDrop(of: [derivativeDragType], delegate: SidebarDrop(model: model, kind: "folder", id: folder.id)) }
            }
        }
    }
}
struct SidebarDrop: DropDelegate {
    let model: BrowserModel
    let kind: String, id: String
    func validateDrop(info: DropInfo) -> Bool {
        canDrop || (model.dragging == nil && info.hasItemsConforming(to: [derivativeDragType]))
    }
    var canDrop: Bool { accepts(model.dragging) }
    private func accepts(_ token: String?) -> Bool {
        guard let token else { return false }
        let parts = token.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return false }
        let source = parts[1]
        switch parts[0] {
        case "favorite":
            guard let favorite = model.store.state.favorites.first(where: { $0.id == source }) else { return false }
            if kind == "space" { return favorite.spaceId != id && model.store.state.spaces.contains { $0.id == id } && model.store.favorites(in: id).count < 12 }
            if ["favorite", "favoriteGrid"].contains(kind) { return favorite.spaceId == model.store.state.activeSpaceId || model.store.currentFavorites.count < 12 }
            if kind == "tab" { return model.store.currentTabs.contains { $0.id == id } }
            if kind == "folder" { return model.store.state.folders.contains { $0.id == id && $0.spaceId == model.store.state.activeSpaceId } }
            return ["today", "pinned"].contains(kind)
        case "tab":
            guard let tab = model.store.state.tabs.first(where: { $0.id == source }) else { return false }
            if ["favorite", "favoriteGrid"].contains(kind) { return model.store.currentFavorites.count < 12 }
            if kind == "tab" { return source != id && model.store.state.tabs.contains { $0.id == id } }
            if kind == "folder" { return model.store.state.folders.contains { $0.id == id && $0.spaceId == tab.spaceId } }
            if kind == "space" { return model.store.state.spaces.contains { $0.id == id } }
            return ["today", "pinned"].contains(kind)
        case "folder": return kind == "folder" && source != id && model.store.state.folders.contains { $0.id == source } && model.store.state.folders.contains { $0.id == id }
        case "space": return kind == "space" && source != id && model.store.state.spaces.contains { $0.id == source } && model.store.state.spaces.contains { $0.id == id }
        default: return false
        }
    }
    var operation: DropOperation {
        if let token = model.dragging, token.hasPrefix("favorite:"), ["today", "pinned", "folder", "tab"].contains(kind) {
            let favorite = String(token.dropFirst(9))
            return model.store.currentTabs.contains(where: { $0.favoriteId == favorite }) ? .move : .copy
        }
        return model.dragging?.hasPrefix("tab:") == true && ["favorite", "favoriteGrid"].contains(kind) ? .copy : .move
    }
    func dropEntered(info: DropInfo) {
        if kind == "favorite", let token = model.dragging, token.hasPrefix("favorite:") {
            let source = String(token.dropFirst(9))
            let favorites = model.store.currentFavorites
            if let from = favorites.firstIndex(where: { $0.id == source }), let to = favorites.firstIndex(where: { $0.id == id }), from != to {
                let before = from < to ? (favorites.indices.contains(to+1) ? favorites[to+1].id : nil) : id
                withAnimation(.easeOut(duration: 0.16)) { model.store.reorderFavorite(source, before: before) }
            }
        }
        update(info)
    }
    func dropUpdated(info: DropInfo) -> DropProposal? { update(info); return DropProposal(operation: operation) }
    func dropExited(info: DropInfo) { if model.dropTarget != nil { model.dropTarget = nil } }
    private func update(_ info: DropInfo) {
        updateTarget(y: info.location.y)
    }
    func updateTarget(y: CGFloat) {
        if kind == "space", model.dragging?.hasPrefix("favorite:") == true, model.dropTarget != "space:"+id { model.dropTarget = "space:"+id }
        if kind == "pinned", model.dragging != nil, model.dropTarget != "pinned:"+id { model.dropTarget = "pinned:"+id }
        if kind == "tab", canDrop, let token = model.dragging, token.hasPrefix("tab:"), token != "tab:"+id {
            let source = String(token.dropFirst(4))
            let sameSpace = model.store.state.tabs.first { $0.id == source }?.spaceId == model.store.state.tabs.first { $0.id == id }?.spaceId
            let target = (y >= 6 && y <= 28 ? (sameSpace ? "split:" : "before:") : y > 28 ? "after:" : "before:")+id
            if model.dropTarget != target { model.dropTarget = target }
        }
    }
    func performDrop(info: DropInfo) -> Bool {
        guard let provider = info.itemProviders(for: [derivativeDragType]).first else { return false }
        if let token = model.dragging, accepts(token) { return performTokenDrop(y: info.location.y, token: token) }
        return performProviderDrop(provider, y: info.location.y)
    }
    @discardableResult func performProviderDrop(_ provider: NSItemProvider, y: CGFloat) -> Bool {
        guard provider.hasItemConformingToTypeIdentifier(derivativeDragType.identifier) else { return false }
        provider.loadDataRepresentation(forTypeIdentifier: derivativeDragType.identifier) { data, _ in
            guard let data, data.count <= 256, let token = String(data: data, encoding: .utf8) else { return }
            Task { @MainActor in _ = performTokenDrop(y: y, token: token) }
        }
        return true
    }
    func performTokenDrop(y: CGFloat, token suppliedToken: String? = nil) -> Bool {
        guard let token = suppliedToken ?? model.dragging, accepts(token) else { return false }
        defer {
            if model.dragging == nil || model.dragging == token {
                if model.dragging != nil { model.dragging = nil }
                if model.dropTarget != nil { model.dropTarget = nil }
            }
        }
        let parts = token.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return false }
        let source = parts[1]
        if parts[0] == "favorite" {
            if kind == "space" { return model.store.moveFavorite(source, to: id) }
            if ["favorite", "favoriteGrid"].contains(kind) {
                if model.store.currentFavorites.contains(where: { $0.id == source }) { return true }
                return model.store.moveFavorite(source, to: model.store.state.activeSpaceId)
            }
            if kind == "tab", let target = model.store.currentTabs.first(where: { $0.id == id }) {
                model.send("favorite.toToday", id: source, ["pinned": String(target.pinned), "folderId": target.folderId ?? "", "beforeId": target.id]); return true
            }
            if ["today", "pinned", "folder"].contains(kind) {
                model.send("favorite.toToday", id: source, ["pinned": String(kind != "today"), "folderId": kind == "folder" ? id : ""]); return true
            }
            return false
        }
        if parts[0] == "tab", ["favorite", "favoriteGrid"].contains(kind), let tab = model.store.state.tabs.first(where: { $0.id == source }) {
            model.store.saveFavorite(name: tab.title, input: tab.url); return true
        }
        if parts[0] == "space" && kind == "space" { model.store.reorderSpace(source, before: id); return true }
        if parts[0] == "folder" && kind == "folder" { model.store.reorderFolder(source, before: id); return true }
        guard parts[0] == "tab", source != id else { return false }
        if kind == "tab", let target = model.store.state.tabs.first(where: { $0.id == id }) {
            let sameSpace = model.store.state.tabs.first(where: { $0.id == source })?.spaceId == target.spaceId
            if y >= 6 && y <= 28 && sameSpace {
                model.send("split.open", id: source, ["withId": id])
            }
            else {
                let siblings = model.store.state.tabs.filter { $0.id != source && $0.spaceId == target.spaceId && $0.pinned == target.pinned && $0.folderId == target.folderId }
                let next = siblings.firstIndex { $0.id == id }.flatMap { index in siblings.indices.contains(index+1) ? siblings[index+1].id : nil }
                var values = ["spaceId": target.spaceId, "pinned": String(target.pinned), "folderId": target.folderId ?? ""]
                if y <= 8 || (y <= 28 && !sameSpace) { values["beforeId"] = id } else if let next { values["beforeId"] = next }
                model.send("tab.place", id: source, values)
            }
        } else if kind == "folder" { model.send("tab.place", id: source, ["folderId": id, "pinned": "true"]) }
        else { model.send("tab.place", id: source, ["spaceId": kind == "space" ? id : model.store.state.activeSpaceId, "pinned": String(kind != "today")]) }
        return true
    }
}
@ViewBuilder private func splitProbe() -> some View {
    if ProcessInfo.processInfo.environment["DERIVATIVE_NATIVE_TEST_DIRECTORY"] != nil { SidebarLayoutProbe(id: "sidebar-tab-split").allowsHitTesting(false) }
}
private struct SidebarLayoutProbe: NSViewRepresentable {
    var id = "sidebar-header-layout"
    func makeNSView(context: Context) -> NSView { let view = NSView(); view.identifier = NSUserInterfaceItemIdentifier(id); return view }
    func updateNSView(_ view: NSView, context: Context) {}
}

@MainActor func nativeSuggestions(_ query: String, store: BrowserStore) -> [SearchSuggestion] {
    nativeSuggestions(query, state: store.state)
}
struct SearchView: View {
    @ObservedObject var model: SearchModel
    @ObservedObject var browser: BrowserModel
    let submit: (String) -> Void
    let dismiss: () -> Void
    let choose: (String) -> Void
    var loadIcons = true
    private var results: [SearchSuggestion] { model.presentation.results }
    private func execute(_ result: SearchSuggestion) {
        if result.kind == "tab" { choose(result.id) }
        else if result.kind == "command" { if result.id != "command.archive" { dismiss() }; browser.send(result.id) }
        else if result.kind == "archive" { browser.send("archive.restore", id: result.id) }
        else { submit(result.url) }
    }
    private func remove(_ result: SearchSuggestion) {
        browser.store.removeHistory(url: result.url)
        let count = model.refreshNow(in: browser.store).count
        if model.selected >= count { model.selected = max(0, count - 1) }
    }
    private func removeSelected() -> Bool {
        let current = model.suggestions(for: browser.store)
        guard model.arrowChosen, current.indices.contains(model.selected), current[model.selected].kind == "history" else { return false }
        remove(current[model.selected]); return true
    }
    private func confirm() {
        // Enter must use the current text even if a background match is pending.
        let current = model.suggestions(for: browser.store)
        if !current.isEmpty { execute(current[max(0, min(model.selected, current.count-1))]) }
        else { submit(model.query) }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass").font(.system(size: 18, weight: .regular)).foregroundStyle(browser.ink.opacity(0.45))
                    .frame(width: 28, height: 28)
                NativeSearchField(model: model, ink: NSColor(browser.ink), submit: confirm, dismiss: dismiss, removeSelected: removeSelected).frame(maxWidth: .infinity).frame(height: 28)
                Button("esc", action: dismiss).buttonStyle(.plain).font(.system(size: 9, weight: .medium, design: .monospaced)).padding(.horizontal, 6).padding(.vertical, 4).background(browser.wash, in: RoundedRectangle(cornerRadius: 5)).accessibilityLabel("Dismiss search")
            }.padding(.horizontal, 20).padding(.vertical, 18)
            if !results.isEmpty { ScrollViewReader { proxy in ScrollView { VStack(spacing: 0) { ForEach(Array(results.enumerated()), id: \.element.id) { index, result in
                HStack(spacing: 8) {
                    Button { execute(result) } label: {
                        HStack(spacing: 12) {
                            if result.kind == "search" || result.kind == "command" { Image(systemName: result.kind == "search" ? "magnifyingglass" : "command").frame(width: 20) }
                            else if result.kind == "archive" { SiteIcon(url: result.url, title: result.title, size: 20, allowsNetwork: false).padding(4).opacity(0.7) }
                            else { SiteIcon(url: result.url, title: result.title, size: 20, allowsNetwork: loadIcons && result.loadsIcon, networkDelay: 150_000_000).padding(4) }
                            VStack(alignment: .leading, spacing: 3) { Text(result.title).font(.system(size: 13, weight: .medium)); Text(result.detail).font(.system(size: 11)).foregroundStyle(.secondary) }.lineLimit(1)
                            Spacer()
                            // Open tabs say so, like Arc: picking one switches to it instead of opening another.
                            if result.kind == "tab" && result.id != browser.store.state.activeTabId {
                                HStack(spacing: 4) { Text("Switch to Tab"); Image(systemName: "arrow.right") }
                                    .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).fixedSize()
                                    .opacity(index == min(max(0, model.selected), results.count-1) ? 1 : 0.55)
                            }
                        }.padding(12).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }
                    if result.kind == "tab" { Button { browser.closeTab(result.id) } label: { Image(systemName: "xmark").font(.system(size: 11)).padding(10) }.accessibilityLabel("Close result \(result.title)") }
                    if result.kind == "history" {
                        Button { remove(result) } label: { Image(systemName: "xmark").font(.system(size: 11)).padding(10) }
                            .opacity(index == min(max(0, model.selected), results.count-1) ? 1 : 0)
                            .help("Remove from history (⇧⌫)").accessibilityLabel("Remove \(result.title) from history")
                    }
                }.buttonStyle(SidebarImmediateButtonStyle()).background(browser.accent.opacity(index == min(max(0, model.selected), results.count-1) ? (browser.dark ? 0.13 : 0.10) : 0), in: RoundedRectangle(cornerRadius: 11)).padding(.horizontal, 8).id(index).onHover { if $0, model.selected != index { model.selected = index } }
            } } }.frame(maxHeight: CGFloat(min(5, results.count))*60).scrollIndicators(.hidden).onChange(of: model.keyboardSelection) { _, _ in proxy.scrollTo(model.selected, anchor: .center) } } }
            HStack(spacing: 5) {
                if model.presentation.query.isEmpty { SpaceGlyph(icon: browser.store.space.icon); Text("Search in "+browser.store.space.name) }
                else { keycap("↑"); keycap("↓"); Text("Select") }
                Spacer(); keycap("↵"); Text("Open")
            }.font(.system(size: 10)).foregroundStyle(.secondary).padding(.horizontal, 20).padding(.vertical, 11)
        }
        .foregroundStyle(browser.ink).derivativeGlass(browser, radius: 20, kind: .search, elevated: true)
        .padding(1).preferredColorScheme(browser.dark ? .dark : .light).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).ignoresSafeArea()
        .onExitCommand(perform: dismiss).onMoveCommand { direction in if direction == .down { model.moveSelection(1, in: browser.store) }; if direction == .up { model.moveSelection(-1, in: browser.store) } }
    }
    private func keycap(_ value: String) -> some View {
        Text(value).font(.system(size: 8, weight: .medium, design: .monospaced)).padding(.horizontal, 4).padding(.vertical, 2).background(browser.wash, in: RoundedRectangle(cornerRadius: 4))
    }
}
/// The Dusk app icon, wherever the app shows its own mark.
struct NativeBrand: View {
    static let image = Bundle.main.image(forResource: "Derivative") ?? NSApp.applicationIconImage ?? NSImage()
    var body: some View {
        Image(nsImage: Self.image).resizable().interpolation(.high).frame(width: 52, height: 52).accessibilityLabel("Derivative")
    }
}
struct HomeView: View {
    @ObservedObject var model: BrowserModel
    @ObservedObject var search: SearchModel
    let submit: (String) -> Void
    let choose: (String) -> Void
    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 20) {
                NativeBrand().foregroundStyle(model.accent)
                Text("New tab").font(.system(size: 12, weight: .regular)).foregroundStyle(.secondary)
                SearchView(model: search, browser: model, submit: submit, dismiss: { search.query = "" }, choose: choose, loadIcons: model.store.active == nil).frame(width: min(720, max(200, geometry.size.width-48)))
            }.frame(maxWidth: .infinity).padding(.top, max(24, geometry.size.height*0.38-110))
        }.background(model.surface).foregroundStyle(model.ink).preferredColorScheme(model.dark ? .dark : .light).ignoresSafeArea()
    }
}

/// Arc-style: when a new version is out, a small pill sits above the sidebar
/// footer. One click restarts into it (or opens the update window).
struct SidebarUpdateButton: View {
    @ObservedObject var model: BrowserModel
    @ObservedObject private var updater = BrowserUpdater.shared
    @State private var hovering = false
    var body: some View {
        if let version = updater.availableVersion {
            Button { updater.update() } label: {
                HStack(spacing: 9) {
                    Image(systemName: updater.readyToInstall ? "arrow.clockwise.circle.fill" : "arrow.down.circle.fill")
                        .font(.system(size: 16)).foregroundStyle(model.accent)
                        .symbolEffect(.pulse, options: .repeating, isActive: !hovering)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(updater.readyToInstall ? "Restart to update" : "Update available").font(.system(size: 12, weight: .semibold))
                        Text("Derivative \(BrowserUpdater.publicVersion(version))").font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10).padding(.vertical, 8)
                .background(model.wash.opacity(hovering ? 1.4 : 1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(model.accent.opacity(0.35), lineWidth: 1))
                .contentShape(RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain).onHover { hovering = $0 }
            .help(updater.readyToInstall ? "Restart Derivative to finish updating. Your tabs come back." : "A new version of Derivative is ready to install.")
            .accessibilityIdentifier("sidebar-update")
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}
