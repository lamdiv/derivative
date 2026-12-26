import AppKit
import SwiftUI
import Combine
import QuartzCore

@MainActor final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}
@MainActor final class SidebarGlassView: NSView {
    override var isFlipped: Bool { true }
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        // SwiftUI owns the native glass on newer systems. Avoid a second blur
        // behind it; the older fallback still needs an AppKit backdrop.
        if #unavailable(macOS 26) {
            let backdrop = NSVisualEffectView(frame: bounds)
            backdrop.material = .sidebar; backdrop.blendingMode = .withinWindow; backdrop.state = .followsWindowActiveState
            backdrop.autoresizingMask = [.width, .height]; addSubview(backdrop)
        }
        wantsLayer = true; layer?.cornerRadius = 14; layer?.masksToBounds = true
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
}
@MainActor final class BrowserWindow: NSWindow {
    override var canBecomeKey: Bool { ProcessInfo.processInfo.environment["DERIVATIVE_NATIVE_AUTOMATED"] != "1" }
    override var canBecomeMain: Bool { canBecomeKey }
}
@MainActor final class BrowserController: NSObject, NSWindowDelegate, NSApplicationDelegate {
    let store: BrowserStore
    let model: BrowserModel
    let window: NSWindow
    let root = FlippedView()
    let pageHost = FlippedView()
    let sidebar = SidebarGlassView(frame: .zero)
    let sidebarContent: NSHostingView<SidebarView>
    let scrim = FlippedView()
    var windowButtons: [NSButton] = []
    let homeSearch = SearchModel(query: "")
    var home: NSHostingView<HomeView>!
    var searchPanel: NSHostingView<SearchView>?
    var searchModel: SearchModel?
    var searchObservation: AnyCancellable?
    var homeObservation: AnyCancellable?
    var searchEditsCurrent = false
    var monitor: Any?
    var hideWork: DispatchWorkItem?
    private var extensionTimer: Timer?
    private var extensionStamp = ""
    private var extensionSpace: String?   // The Space whose extensions were last read.
    /// Chromium installs extensions from its own store window, so watch the
    /// Space profile (a cheap file-date check) and refresh when it changes.
    func startExtensionWatch() {
        refreshExtensions()
        extensionTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.refreshExtensions() } }
    }
    func refreshExtensions() {
        let space = store.space.id
        let stamp = space + "|" + (ExtensionCatalog.stamp(space).map { String($0.timeIntervalSince1970) } ?? "")
        guard stamp != extensionStamp else { return }
        extensionStamp = stamp
        let items = ExtensionCatalog.load(space)
        // A new Web Store extension in the same Space (not a Space switch or launch): show where it went.
        if extensionSpace == space, let added = items.first(where: { item in item.fromStore && item.enabled && !model.extensions.contains { $0.id == item.id } }) {
            model.addedExtension = added; model.siteControlsOpen = false
        }
        extensionSpace = space
        if let shown = model.addedExtension, !items.contains(where: { $0.id == shown.id }) { model.addedExtension = nil }
        if model.extensions != items { model.extensions = items }
        let pinned = ExtensionCatalog.pinned(space).filter { id in items.contains { $0.id == id } }
        if model.pinnedExtensions != pinned { model.pinnedExtensions = pinned }
        if let open = model.extensionPopupID, !items.contains(where: { $0.id == open }) { model.extensionPopupID = nil }
    }
    var sidebarHiding = false
    var sidebarTransitioning = false
    var sidebarAnimation = 0
    var revealed = false
    var normalPinned = true
    var ready = false
    var finishingQuit = false
    var testDriver: NativeTestDriver?
    var auxiliaryPanel: NSView?
    var errorPanels: [String: NSView] = [:]
    var overlayKind = ""
    /// The tab an open search will split beside (⌃⇧=), if any.
    var searchFillsSplit: String?
    var closedTabs: [BrowserTab] = []
    var peekTab: BrowserTab?
    var peekScrim: PeekScrim?
    var peekBar: NSHostingView<PeekBar>?
    var peekActions: NSHostingView<PeekActions>?
    var pendingPeekURLs: [String] = []
    var clearTabQueue: [String] = []
    var clearingTabID: String?
    var clearingSpaceID: String?
    var pendingMoves: [String: [String: String]] = [:]
    var swipe = SpaceSwipe()
    var swipeReset: DispatchWorkItem?
    var swipeCapture: (image: NSImage, origin: CGPoint)?
    var swipeTransition = 0
    var splitRatio = 0.5
    let splitDivider = SplitDivider()
    lazy var splitHeaders: [NSHostingView<SplitPaneHeader>] = (0..<2).map { index in
        let header = NSHostingView(rootView: SplitPaneHeader(model: model, index: index, close: { [weak self] in self?.closeSplitPane(index: index) }))
        header.safeAreaRegions = []; header.sizingOptions = []; header.isHidden = true; header.identifier = NSUserInterfaceItemIdentifier("derivative-overlay")
        return header
    }
    lazy var splitOutline: SplitOutline = {
        let outline = SplitOutline(); outline.wantsLayer = true; outline.identifier = NSUserInterfaceItemIdentifier("derivative-overlay")
        outline.layer?.borderWidth = 2; outline.layer?.cornerRadius = 10; outline.isHidden = true
        return outline
    }()
    let sidebarResizeHandle = SidebarResizeHandle()
    var zoomIndicator: ZoomIndicatorHost!
    var passwordPrompt: PasswordPromptHost!
    var linkStatus: LinkStatusHost!
    var linkStatusWork: DispatchWorkItem?
    var peekPrewarm: BrowserTab?
    var settingsWindow: NSWindow?
    var peekPrewarmWork: DispatchWorkItem?
    var linkStatusLastShown = Date.distantPast
    var zoomDismiss: DispatchWorkItem?
    var zoomIndicatorGeneration = 0
    var sidebarResizing = false
    var pageEnteredFullscreen = false
    var nativeFullscreen = false
    var fullscreenTransitioning = false
    var appearanceObservation: NSKeyValueObservation?
    let splitDrop = SplitDropOverlay(frame: .zero)
    let webkit = WebKitPages()
    var splitDropObservation: AnyCancellable?
    var findBar: FindBar?
    var findTabID: String?
    var sleepTimer: Timer?
    var audioTimer: Timer?


    override init() {
        let directory = URL(fileURLWithPath: ProcessInfo.processInfo.environment["DERIVATIVE_NATIVE_USER_DATA"] ?? NSHomeDirectory()+"/Library/Application Support/Derivative Native Prototype")
        store = BrowserStore(directory: directory)
        FaviconLoader.shared.directory = directory.appendingPathComponent("Favicons", isDirectory: true)
        PasswordNeverList.directory = directory
        model = BrowserModel(store: store)
        window = BrowserWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 840), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        sidebarContent = NSHostingView(rootView: SidebarView(model: model))
        // AppKit owns this frame, including the title-bar area. Letting the
        // hosting view apply its own safe area offsets clips the header.
        sidebarContent.safeAreaRegions = []
        sidebarContent.sizingOptions = []
        super.init()
        model.pinned = store.state.preferences.sidebarMode == "fixed"; normalPinned = model.pinned
        window.title = "Derivative"; window.appearance = NSAppearance(named: .darkAqua)
        window.titleVisibility = .hidden; window.titlebarAppearsTransparent = true
        window.minSize = NSSize(width: 700, height: 480)
        window.isReleasedWhenClosed = false; window.acceptsMouseMovedEvents = true; window.isRestorable = false
        window.ignoresMouseEvents = ProcessInfo.processInfo.environment["DERIVATIVE_NATIVE_AUTOMATED"] == "1"
        window.backgroundColor = NSColor(red: 0.13, green: 0.11, blue: 0.17, alpha: 1)
        window.contentView = root; window.delegate = self
        root.wantsLayer = true; pageHost.wantsLayer = true
        pageHost.layer?.masksToBounds = true
        sidebar.wantsLayer = true
        sidebar.addSubview(sidebarContent); sidebarContent.autoresizingMask = [.width, .height]
        root.addSubview(pageHost); root.addSubview(sidebar)
        zoomIndicator = ZoomIndicatorHost(rootView: ZoomIndicatorView(model: model))
        zoomIndicator.safeAreaRegions = []; zoomIndicator.sizingOptions = []
        root.addSubview(zoomIndicator)
        passwordPrompt = PasswordPromptHost(rootView: PasswordPromptView(model: model))
        passwordPrompt.safeAreaRegions = []; passwordPrompt.sizingOptions = []
        root.addSubview(passwordPrompt)
        linkStatus = LinkStatusHost(rootView: LinkStatusView(model: model))
        linkStatus.safeAreaRegions = []; linkStatus.sizingOptions = []; linkStatus.isHidden = true
        root.addSubview(linkStatus)
        sidebarResizeHandle.controller = self
        root.addSubview(sidebarResizeHandle)
        // Native AppKit controls in the content hierarchy avoid the title bar's
        // clipped hit area and automatic repositioning during sidebar reveals.
        let controlTypes: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        windowButtons = controlTypes.compactMap { NSWindow.standardWindowButton($0, for: window.styleMask) }
        for (index, button) in windowButtons.enumerated() {
            button.target = self
            button.action = [#selector(closeWindowControl), #selector(minimizeWindowControl), #selector(maximizeWindowControl)][index]
            button.translatesAutoresizingMaskIntoConstraints = true; button.autoresizingMask = []
            root.addSubview(button)
        }
        splitDivider.addGestureRecognizer(NSPanGestureRecognizer(target: self, action: #selector(resizeSplit(_:))))
        splitDivider.identifier = NSUserInterfaceItemIdentifier("derivative-overlay"); pageHost.addSubview(splitDivider)
        home = NSHostingView(rootView: HomeView(model: model, search: homeSearch, submit: { [weak self] in self?.navigate($0, newTab: true) }, choose: { [weak self] in self?.selectTab($0) }))
        pageHost.addSubview(home); home.autoresizingMask = [.width, .height]
        homeSearch.bind(to: store)
        homeObservation = homeSearch.queryChanges.sink { [weak self] query in
            guard !query.isEmpty else { return }
            DispatchQueue.main.async {
                guard let self, self.store.active == nil, self.searchPanel == nil, !self.home.isHidden else { return }
                self.showSearch(edit: false, initialQuery: self.homeSearch.query)
            }
        }
        scrim.wantsLayer = true; scrim.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.07).cgColor
        model.search = { [weak self] in self?.showSearch(edit: true) }
        model.newSearch = { [weak self] in self?.showSearch(edit: false) }
        model.toggle = { [weak self] in self?.toggleSidebar() }
        model.selectTab = { [weak self] in self?.selectTab($0) }
        model.closeTab = { [weak self] in self?.closeTab($0) }
        model.selectSpace = { [weak self] in self?.selectSpace($0) }
        model.openFavorite = { [weak self] in self?.openFavorite($0) }
        model.duplicate = { [weak self] id in
            guard let self, let tab = self.store.state.tabs.first(where: { $0.id == id }) else { return }
            _ = self.store.open(tab.url, spaceId: tab.spaceId); self.showActive()
        }
        model.action = { [weak self] name, values in self?.perform(name, values) }
        applyPreferences()
        appearanceObservation = NSApp.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in DispatchQueue.main.async { self?.applyPreferences() } }
        installMenu(); NSApp.delegate = self
        observeSplitDrops()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .leftMouseUp, .scrollWheel, .keyDown, .flagsChanged]) { [weak self] event in
            var consumed = false
            MainActor.assumeIsolated {
                guard let self, event.window === self.window else { return }
                if event.type == .keyDown, self.handleKey(event) { consumed = true; return }
                if event.type == .flagsChanged, !self.model.linkStatusText.isEmpty {
                    let flags = event.modifierFlags.intersection([.command, .shift])
                    if self.model.hoverModifiers != flags { self.model.hoverModifiers = flags; DispatchQueue.main.async { self.layoutLinkStatus() } }
                    if flags == .shift { self.prewarmPeek(self.model.hoverLink) }
                }
                if event.type == .flagsChanged, !event.modifierFlags.contains(.control), !self.model.recentIDs.isEmpty { self.commitRecent(); return }
                if event.type == .mouseMoved && NSEvent.pressedMouseButtons & 1 == 0 {
                    if self.model.dragging != nil { self.model.dragging = nil }
                    if self.model.dropTarget != nil { self.model.dropTarget = nil }
                }
                if event.type == .leftMouseUp {
                    DispatchQueue.main.async {
                        if self.model.dragging != nil { self.model.dragging = nil }
                        if self.model.dropTarget != nil { self.model.dropTarget = nil }
                    }
                }
                let point = self.root.convert(event.locationInWindow, from: nil)
                if event.type == .scrollWheel {
                    consumed = self.handleSidebarScroll(event, point: point); if consumed { return }
                }
                if event.type == .leftMouseDown, let panel = self.auxiliaryPanel, !panel.frame.contains(point) { self.closeOverlay(); consumed = true; return }
                if event.type == .leftMouseDown && self.searchPanel != nil && !self.searchPanel!.frame.contains(point) { self.closeSearch(); consumed = true; return }
                if event.type == .mouseMoved { self.updateSidebarHover(point) }
            }
            return consumed ? nil : event
        }
        window.center(); layout()
        if ProcessInfo.processInfo.environment["DERIVATIVE_NATIVE_AUTOMATED"] == "1" { window.orderBack(nil) }
        else { window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true) }
    }
    func bootstrap(_ startup: String) {
        ready = true
        BrowserUpdater.shared.start()
        startExtensionWatch()
        if store.state.preferences.restoreSession {
            closedTabs = store.state.closedTabs ?? []
            if let pair = store.state.split, pair.count == 2, pair.contains(store.state.activeTabId ?? "") {
                model.splitIDs = pair; splitRatio = store.state.splitRatio ?? 0.5
            }
        }
        startTabSleep()
        archiveIdleTabs()
        if let last = pendingPeekURLs.last {
            for url in pendingPeekURLs.dropLast() { store.open(url, select: false) }
            pendingPeekURLs = []
            DispatchQueue.main.async { [weak self] in self?.openPeek(last) }
        }
        if !startup.isEmpty { store.open(startup) }
        showActive()
        if let path = ProcessInfo.processInfo.environment["DERIVATIVE_NATIVE_TEST_DIRECTORY"] {
            testDriver = NativeTestDriver(directory: URL(fileURLWithPath: path), controller: self)
        }
        if shouldWelcome { DispatchQueue.main.async { [weak self] in self?.showWelcome() } }
    }
    func layout() {
        let bounds = root.bounds
        let inset: CGFloat = model.expanded && !model.pinned ? 0 : 8
        let width = SidebarSizing.width(store.state.preferences.sidebarWidth, available: bounds.width)
        let offset: CGFloat = model.pinned ? width+16 : inset
        let onRight = store.state.preferences.sidebarOnRight
        pageHost.frame = NSRect(x: onRight ? inset : offset, y: inset, width: max(1, bounds.width-offset-inset), height: max(1, bounds.height-inset*2))
        pageHost.layer?.cornerRadius = inset == 0 ? 0 : 14
        if home != nil { home.frame = pageHost.bounds }
        sidebar.frame = NSRect(x: onRight ? bounds.width-width-8 : 8, y: 8, width: width, height: bounds.height-16)
        sidebarContent.frame = sidebar.bounds
        sidebar.isHidden = !model.pinned && !revealed && !sidebarHiding
        if !sidebar.isHidden,
           let pageIndex = root.subviews.firstIndex(of: pageHost),
           let sidebarIndex = root.subviews.firstIndex(of: sidebar),
           sidebarIndex < pageIndex {
            root.addSubview(sidebar, positioned: .above, relativeTo: pageHost)
        }
        sidebarResizeHandle.frame = NSRect(x: onRight ? sidebar.frame.minX-6 : sidebar.frame.maxX-2, y: sidebar.frame.minY+14, width: 8, height: max(0, sidebar.frame.height-28))
        sidebarResizeHandle.isHidden = sidebar.isHidden || sidebarTransitioning || searchPanel != nil || auxiliaryPanel != nil
        if !sidebarResizeHandle.isHidden,
           let sidebarIndex = root.subviews.firstIndex(of: sidebar),
           let handleIndex = root.subviews.firstIndex(of: sidebarResizeHandle),
           handleIndex < sidebarIndex {
            root.addSubview(sidebarResizeHandle, positioned: .above, relativeTo: sidebar)
        }
        zoomIndicator.frame = NSRect(x: pageHost.frame.midX-64, y: pageHost.frame.minY+16, width: 128, height: 44)
        passwordPrompt.frame = NSRect(x: pageHost.frame.maxX-340, y: pageHost.frame.minY, width: 340, height: pageHost.frame.height)
        scrim.frame = bounds
        layoutSearchPanel()
        if let panel = auxiliaryPanel {
            scrim.frame = bounds
            if scrim.superview != root { root.addSubview(scrim, positioned: .above, relativeTo: sidebar) }
            if panel.superview != root { root.addSubview(panel, positioned: .above, relativeTo: scrim) }
            let width = min(overlayKind == "recent" ? 460.0 : 780.0, bounds.width-48)
            let height = min(overlayKind == "recent" ? Double(model.recentIDs.count)*54+60 : 620, bounds.height-80)
            panel.frame = overlayKind == "welcome" ? bounds : NSRect(x: (bounds.width-width)/2, y: max(40, (bounds.height-height)/2), width: width, height: height)
        }
        splitDivider.isHidden = model.paneIDs.count != 2
        if !splitDivider.isHidden {
            splitDivider.frame = NSRect(x: (pageHost.bounds.width-6)*splitRatio, y: 0, width: 6, height: pageHost.bounds.height)
            let topPage = pageHost.subviews.last { view in view !== splitOutline && !splitHeaders.contains { $0 === view } }
            if topPage !== splitDivider { pageHost.addSubview(splitDivider, positioned: .above, relativeTo: nil) }
        }
        layoutSplitHeaders()
        layoutPeek()
        layoutLinkStatus()
        if splitDrop.superview != nil { splitDrop.frame = pageHost.frame }
        layoutWebKit()
        if ready { DerivativeLayoutPages(); layoutSplitHeaders(); layoutErrors() }
        layoutFindBar()
        alignWindowButtons()
    }
    @objc func closeWindowControl() { window.performClose(nil) }
    @objc func restoreWindowControl() { window.deminiaturize(nil); window.makeKeyAndOrderFront(nil) }
    @objc func zoomWindowControl() { window.performZoom(nil) }
    @objc func minimizeWindowControl() { window.miniaturize(nil) }
    @objc func maximizeWindowControl() {
        if NSApp.currentEvent?.modifierFlags.contains(.option) == true { window.performZoom(nil) }
        else { window.toggleFullScreen(nil) }
    }
    func alignWindowButtons() {
        // AppKit's auto-hiding fullscreen title bar owns its traffic lights.
        // Normal windows use the separate controls aligned with the sidebar.
        for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            if let button = window.standardWindowButton(type), button.isHidden != !nativeFullscreen { button.isHidden = !nativeFullscreen }
        }
        for (index, button) in windowButtons.enumerated() {
            button.isHidden = nativeFullscreen || fullscreenTransitioning || model.expanded || sidebar.isHidden || sidebarTransitioning
            button.setFrameOrigin(NSPoint(x: sidebar.frame.minX+14+CGFloat(index)*20,
                                          y: sidebar.frame.minY+14+(28-button.frame.height)/2))
        }
        if Array(root.subviews.suffix(windowButtons.count)) != windowButtons {
            for button in windowButtons { root.addSubview(button, positioned: .above, relativeTo: nil) }
        }
    }
    func showActive(preserveSearch: Bool = false) {
        guard ready else { return }
        if !model.hoverLink.isEmpty || !model.linkStatusText.isEmpty { linkStatusWork?.cancel(); model.hoverLink = ""; model.linkStatusText = ""; layoutLinkStatus() }
        if peekTab != nil { closePeek(keep: false) }
        if model.blockedPopups != 0 { model.blockedPopups = 0 }
        dismissZoomIndicator()
        model.siteControlsOpen = false
        if !preserveSearch || store.active == nil { closeOverlay(focus: false) }
        if model.splitIDs.count == 2 && (model.splitIDs.contains(where: { id in !store.currentTabs.contains { $0.id == id } })) { model.splitIDs = [] }
        let savedSplit: [String]? = model.splitIDs.count == 2 ? model.splitIDs : nil
        if store.state.split != savedSplit { store.state.split = savedSplit }
        if savedSplit != nil, store.state.splitRatio != splitRatio { store.state.splitRatio = splitRatio }
        if findBar != nil, findTabID != store.state.activeTabId { hideFind(focusPage: false) }
        findTabID = store.state.activeTabId
        let pair = model.paneIDs.count == 2 ? model.paneIDs.map { $0.isEmpty ? "split-empty" : $0 } : []
        let first = pair.count == 2 ? pair[0] : ""
        let second = pair.count == 2 ? pair[1] : ""
        first.withCString { a in second.withCString { b in DerivativeSetSplit(a, b, splitRatio) } }
        for id in pair { if let tab = store.state.tabs.first(where: { $0.id == id }) { ensurePage(tab) } }
        if let tab = store.active {
            home.isHidden = true
            tab.id.withCString { DerivativeSelectPage($0) }
            ensurePage(tab)
            window.title = "\(tab.title) — Derivative"
            if let page = webkit.view(tab.id), window.firstResponder === window || window.firstResponder == nil { window.makeFirstResponder(page) }
        } else {
            "".withCString { DerivativeSelectPage($0) }
            home.isHidden = false
            if !preserveSearch { focusSearch(in: home, select: false) }
            window.title = "Derivative"
        }
        model.error = ""; layout()
    }
    func layoutWebKit() { webkit.layout(active: store.state.activeTabId, in: pageHost, below: splitDivider) }
    /// The page asked for DRM video: move the tab to WebKit and remember the site.
    func switchToWebKit(_ id: String) {
        guard !webkit.has(id), let tab = store.state.tabs.first(where: { $0.id == id }) else { return }
        if let site = WebKitPages.site(tab.url), !(store.state.webkitSites ?? []).contains(site), !WebKitPages.knownSites.contains(where: { site == $0 || site.hasSuffix("." + $0) }) {
            store.state.webkitSites = (store.state.webkitSites ?? []) + [site]
        }
        id.withCString { DerivativeDropPage($0) }
        webkit.open(tab); showActive()
    }
    func selectTab(_ id: String) { store.select(id); showActive() }
    func selectSpace(_ id: String, duringSwipe: Bool = false) {
        if !duringSwipe {
            swipeTransition += 1; swipeCapture = nil; swipe = SpaceSwipe(); swipeReset?.cancel()
            model.swipeOutgoing = nil; model.swipeOffset = 0; model.swipeEdge = nil
        }
        let leavingEmptyPrivate = id != privateSpaceID && store.isPrivate && !store.state.tabs.contains { $0.spaceId == privateSpaceID }
        store.selectSpace(id); applyPreferences(); homeSearch.query = ""; homeSearch.selected = 0; showActive()
        // An empty Private Space disappears when you leave it.
        if leavingEmptyPrivate { store.state.spaces.removeAll { $0.id == privateSpaceID }; DerivativeDiscardPrivateContext() }
    }
    func closeTab(_ id: String) {
        if webkit.has(id) { webkit.close(id); tabClosed(id); return }
        id.withCString { DerivativeClosePage($0) }
    }
    func tabClosed(_ id: String) {
        // A peek that was kept became a normal tab and keeps its "peek-" id.
        if id.hasPrefix("peek-"), !store.state.tabs.contains(where: { $0.id == id }) { if id == peekTab?.id { closePeek(keep: false) }; return }
        if let placement = pendingMoves.removeValue(forKey: id) { placeTab(id, values: placement, afterClose: true); finishClearingTab(id); return }
        if let tab = store.state.tabs.first(where: { $0.id == id }), tab.spaceId != privateSpaceID {
            closedTabs.insert(tab, at: 0); closedTabs = Array(closedTabs.prefix(30))
            if store.state.preferences.restoreSession { store.state.closedTabs = closedTabs }
        }
        store.remove(id); showActive(preserveSearch: searchPanel != nil)
        finishClearingTab(id)
    }
    func openFavorite(_ id: String) {
        guard let favorite = store.currentFavorites.first(where: { $0.id == id }) else { return }
        if let index = store.state.tabs.firstIndex(where: { $0.spaceId == store.state.activeSpaceId && $0.favoriteId == id }) {
            store.state.tabs[index].favoriteId = id; selectTab(store.state.tabs[index].id)
        } else { store.open(favorite.url, favoriteId: id); showActive() }
    }
    func favoriteToToday(_ id: String, pinned: Bool = false, folder: String? = nil, before: String? = nil) {
        guard let favorite = store.state.favorites.first(where: { $0.id == id }) else { return }
        if let folder, !store.state.folders.contains(where: { $0.id == folder && $0.spaceId == store.state.activeSpaceId }) { return }
        if let tab = store.currentTabs.first(where: { $0.favoriteId == id }) {
            store.placeTab(tab.id, space: tab.spaceId, pinned: pinned, folder: folder, before: before)
            store.select(tab.id)
        } else if let tabID = store.open(favorite.url) {
            store.placeTab(tabID, space: store.state.activeSpaceId, pinned: pinned, folder: folder, before: before)
        }
        showActive()
    }
    func updateSidebarHover(_ point: NSPoint) {
        guard !sidebarResizing, !swipe.tracking, !model.pinned, !model.siteControlsOpen, !model.downloadsExpanded, searchPanel == nil, auxiliaryPanel == nil, model.dragging == nil, window.attachedSheet == nil else { return }
        let onRight = store.state.preferences.sidebarOnRight
        let atEdge = onRight ? point.x >= root.bounds.maxX-8 : point.x <= 8
        let outside = onRight ? point.x < sidebar.frame.minX-16 : point.x > sidebar.frame.maxX+16
        if atEdge && model.effectiveSidebarMode != "hidden" { setRevealed(true) }
        else if outside { scheduleHide() }
        else { hideWork?.cancel(); hideWork = nil; if sidebarHiding { setRevealed(true) } }
    }
    func setRevealed(_ value: Bool) {
        hideWork?.cancel(); hideWork = nil
        guard model.dragging == nil || value else { return }
        guard revealed != value else { return }
        let visible = !sidebar.isHidden
        revealed = value
        transitionSidebar(visible: model.pinned || value, wasVisible: visible)
    }
    func transitionSidebar(visible: Bool, wasVisible: Bool) {
        sidebarAnimation += 1
        let generation = sidebarAnimation
        let currentX = sidebar.layer?.presentation()?.frame.origin.x
        sidebar.layer?.removeAllAnimations()
        let animated = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && (ProcessInfo.processInfo.environment["DERIVATIVE_NATIVE_AUTOMATED"] != "1" || ProcessInfo.processInfo.environment["DERIVATIVE_NATIVE_TEST_ANIMATIONS"] == "1")
        guard animated, visible != wasVisible || sidebarTransitioning else {
            sidebarHiding = false; sidebarTransitioning = false; sidebar.alphaValue = 1; layout(); return
        }
        sidebarHiding = !visible; sidebarTransitioning = true
        layout()
        let destination = sidebar.frame
        let offscreenX = store.state.preferences.sidebarOnRight ? root.bounds.maxX : -destination.width
        let sourceX = wasVisible ? (currentX ?? destination.minX) : offscreenX
        sidebar.frame = NSRect(x: visible ? destination.minX : offscreenX, y: destination.minY, width: destination.width, height: destination.height)
        sidebar.alphaValue = 1
        guard let layer = sidebar.layer else { sidebarHiding = false; sidebarTransitioning = false; layout(); return }
        let slide = CABasicAnimation(keyPath: "position.x")
        slide.fromValue = sourceX + layer.position.x - sidebar.frame.minX
        slide.toValue = layer.position.x
        slide.duration = 0.2
        slide.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1)
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            DispatchQueue.main.async {
                guard let self, self.sidebarAnimation == generation else { return }
                self.sidebarHiding = false; self.sidebarTransitioning = false; self.layout()
            }
        }
        layer.add(slide, forKey: "sidebar-slide")
        CATransaction.commit()
    }

    func scheduleHide() {
        guard revealed, hideWork == nil, !sidebarResizing else { return }
        let work = DispatchWorkItem { [weak self] in self?.setRevealed(false) }
        hideWork = work; DispatchQueue.main.asyncAfter(deadline: .now()+0.18, execute: work)
    }
    @objc func toggleSidebar() {
        model.siteControlsOpen = false
        let visible = !sidebar.isHidden
        model.pinned.toggle(); revealed = false
        if model.expanded { model.expandedSidebarMode = model.pinned ? "fixed" : "hover" }
        else {
            normalPinned = model.pinned; store.state.preferences.sidebarMode = model.pinned ? "fixed" : "hover"; store.persist()
        }
        transitionSidebar(visible: model.pinned, wasVisible: visible)
    }
    @objc func newSearch() { showSearch(edit: false) }
    @objc func editSearch() { showSearch(edit: true) }
    @objc func closeActiveTab() {
        if let settingsWindow, NSApp.keyWindow === settingsWindow { settingsWindow.close(); return }
        if let id = store.state.activeTabId { closeTab(id) }
    }
    @objc func pinActiveTab() { if let id = store.state.activeTabId { model.pin(id) } }
    @objc func reload() { if let page = webkit.view(store.state.activeTabId) { page.reload() } else { DerivativeReload() } }
    /// Paste without formatting: web pages take Chromium's pasteAndMatchStyle:, text fields AppKit's pasteAsPlainText:.
    @objc func pasteMatchingStyle() {
        if !NSApp.sendAction(Selector(("pasteAndMatchStyle:")), to: nil, from: self) { NSApp.sendAction(#selector(NSTextView.pasteAsPlainText(_:)), to: nil, from: self) }
    }
    @objc func back() { if let page = webkit.view(store.state.activeTabId) { page.goBack() } else { DerivativeBack() } }
    @objc func forward() { if let page = webkit.view(store.state.activeTabId) { page.goForward() } else { DerivativeForward() } }
    func showSearch(edit: Bool, initialQuery: String? = nil) {
        hideWork?.cancel(); hideWork = nil
        guard store.active != nil || initialQuery != nil else { focusSearch(in: home, select: true); return }
        closeOverlay(focus: false); searchEditsCurrent = edit
        let search = SearchModel(query: initialQuery ?? (edit ? model.address : "")); searchModel = search; searchFillsSplit = nil
        if store.active == nil { home.isHidden = true }
        search.bind(to: store)
        searchObservation = search.$presentation.dropFirst().sink { [weak self] _ in DispatchQueue.main.async { self?.layoutSearchPanel() } }
        let panel = NSHostingView(rootView: SearchView(model: search, browser: model, submit: { [weak self] text in
            guard let self else { return }
            // Filling an empty split pane: open the address as a tab there.
            if let base = self.searchFillsSplit { let before = Set(self.store.state.tabs.map(\.id)); self.searchFillsSplit = nil; self.navigate(text, newTab: true)
                if let opened = self.store.state.tabs.first(where: { !before.contains($0.id) }) { self.searchFillsSplit = base; self.fillSplit(with: opened.id) } else { self.cancelSplitFill() }
                return }
            self.navigate(text, newTab: !edit)
        }, dismiss: { [weak self] in self?.closeSearch() }, choose: { [weak self] id in self?.searchChose(id) }))
        panel.safeAreaRegions = []; panel.sizingOptions = []
        searchPanel = panel; root.addSubview(scrim); root.addSubview(panel); layout(); animateIn(panel); focusSearch(in: panel, select: edit)
    }
    func focusSearch(in view: NSView, select: Bool) {
        DispatchQueue.main.async { [weak self, weak view] in
            guard let self, let view, !view.isHidden else { return }
            view.layoutSubtreeIfNeeded()
            func editable(in view: NSView) -> NSTextField? {
                if let field = view as? NSTextField, field.isEditable { return field }
                return view.subviews.lazy.compactMap { editable(in: $0) }.first
            }
            if let field = editable(in: view) {
                self.window.makeFirstResponder(field)
                if select { field.selectText(nil) }
                else if let editor = field.currentEditor() { editor.selectedRange = NSRange(location: (field.stringValue as NSString).length, length: 0) }
            }
        }
    }
    func layoutSearchPanel() {
        guard let panel = searchPanel else { return }
        let bounds = root.bounds
        if scrim.superview != root { root.addSubview(scrim, positioned: .above, relativeTo: sidebar) }
        if panel.superview != root { root.addSubview(panel, positioned: .above, relativeTo: scrim) }
        let top = min(260, bounds.height*0.28)
        let count = min(5, searchModel?.presentation.results.count ?? 0)
        let height = min(bounds.height-top-24, CGFloat(count)*60+100)
        let searchArea = pageHost.frame
        let searchWidth = min(720, max(1, searchArea.width-48))
        let frame = NSRect(x: searchArea.midX-searchWidth/2, y: top, width: searchWidth, height: height)
        if !NSEqualRects(panel.frame, frame) { panel.frame = frame }
    }
    /// An open tab picked in the search: switch to it, or put it in the empty split pane.
    func searchChose(_ id: String) {
        if searchFillsSplit != nil { closeSearch(focus: false); fillSplit(with: id) } else { selectTab(id) }
    }
    func closeSearch(focus: Bool = true) {
        // Closing the search without picking anything leaves no empty pane behind.
        if searchFillsSplit != nil { searchFillsSplit = nil; if model.splitPendingBase != nil { DispatchQueue.main.async { [weak self] in if self?.searchFillsSplit == nil { self?.cancelSplitFill() } } } }
        searchObservation = nil; searchPanel?.removeFromSuperview(); searchPanel = nil; searchModel = nil; scrim.removeFromSuperview()
        if store.active == nil { homeSearch.query = ""; homeSearch.selected = 0; home.isHidden = false }
        if focus { if store.active != nil { DerivativeFocusPage() } else { focusSearch(in: home, select: false) } }
    }
    func navigate(_ text: String, newTab: Bool) {
        guard let url = SavedBrowserState.resolve(text, engine: store.state.preferences.searchEngine) else { NSSound.beep(); return }
        model.error = ""; closeSearch(focus: false)
        if url.scheme?.lowercased() == "derivative" {
            let host = url.host?.lowercased() ?? ""
            if host == "password-manager" || host == "passwords" {
                perform("passwords")
                return
            }
            var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
            parts?.scheme = "chrome"
            let chromeURL = parts?.url?.absoluteString ?? "chrome://\(host)"
            let space = store.space
            let opened = space.id.withCString { id in space.name.withCString { name in chromeURL.withCString { target in DerivativeOpenInternalPage(id, name, target) } } }
            if !opened { model.error = "Couldn't open \(url.absoluteString). Please try again." }
            return
        }
        if newTab || store.active == nil { store.open(url.absoluteString); showActive() }
        else if let page = webkit.view(store.state.activeTabId) { page.load(URLRequest(url: url)) }
        else if let id = store.state.activeTabId, webkit.wants(url.absoluteString, remembered: store.state.webkitSites ?? []) {
            // Going to a protected-video site from a Chromium tab: the tab moves to WebKit.
            if let index = store.state.tabs.firstIndex(where: { $0.id == id }) { store.state.tabs[index].url = url.absoluteString }
            switchToWebKit(id)
        }
        else { url.absoluteString.withCString { DerivativeNavigate($0) }; DerivativeFocusPage() }
    }
    func update(_ id: String, title: String, url: String, loading: Bool, back: Bool, forward: Bool) {
        if id == peekTab?.id { if model.peekTitle != title { model.peekTitle = title }; if model.peekURL != url { model.peekURL = url }; return }
        if id == peekPrewarm?.id { peekPrewarm?.title = title; return }
        store.update(id, title: title, url: url, loading: loading, back: back, forward: forward)
        // A Chromium tab that reached a protected-video site moves to WebKit.
        if !webkit.has(id), webkit.wants(url, remembered: store.state.webkitSites ?? []) { DispatchQueue.main.async { [weak self] in self?.switchToWebKit(id) } }
        if loading, let index = store.state.tabs.firstIndex(where: { $0.id == id }), store.state.tabs[index].error != nil { store.state.tabs[index].error = nil; layoutErrors() }
        if id == store.state.activeTabId {
            let nextTitle = "\(title) — Derivative"
            if window.title != nextTitle { window.title = nextTitle }
        }
    }
    func windowDidResize(_ notification: Notification) {
        if !fullscreenTransitioning && window.styleMask.contains(.fullScreen) == false && ProcessInfo.processInfo.environment["DERIVATIVE_NATIVE_AUTOMATED"] != "1" {
            let expanded = window.isZoomed
            if expanded != model.expanded { model.expanded = expanded; if expanded { model.expandedSidebarMode = "hover" }; model.pinned = expanded ? false : normalPinned; revealed = false }
        }
        layout()
    }
    func windowDidUpdate(_ notification: Notification) { alignWindowButtons() }
    func windowWillEnterFullScreen(_ notification: Notification) {
        fullscreenTransitioning = true; nativeFullscreen = true; alignWindowButtons()
    }
    func windowWillExitFullScreen(_ notification: Notification) {
        fullscreenTransitioning = true; alignWindowButtons()
    }
    func windowDidEnterFullScreen(_ notification: Notification) { fullscreenTransitioning = false; nativeFullscreen = true; model.expanded = true; model.expandedSidebarMode = "hover"; model.pinned = false; revealed = false; layout() }
    func windowDidExitFullScreen(_ notification: Notification) { fullscreenTransitioning = false; nativeFullscreen = false; model.expanded = false; model.pinned = normalPinned; revealed = false; layout() }
    func windowDidFailToEnterFullScreen(_ window: NSWindow) { recoverFullscreenTransition() }
    func windowDidFailToExitFullScreen(_ window: NSWindow) { recoverFullscreenTransition() }
    private func recoverFullscreenTransition() {
        fullscreenTransitioning = false; nativeFullscreen = window.styleMask.contains(.fullScreen); layout()
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if finishingQuit { return true }
        store.flush(); DerivativeRequestQuit(); return false
    }
    func finishQuit() { finishingQuit = true; store.flush(); window.close() }
    func windowWillClose(_ notification: Notification) {
        ready = false; sidebarAnimation += 1; sidebar.layer?.removeAllAnimations()
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        hideWork?.cancel()
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { restoreWindowControl(); return true }
    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }
    @objc func toggleDevTools() { perform("devtools.toggle") }
    @objc func setDevToolsDock(_ item: NSMenuItem) { perform("devtools.dock", ["side": String(item.tag)]) }
    @objc func separateSplit() { perform("split.close", [:]) }
    @objc func getExtensions() { perform("extensions.store") }
    @objc func openExtensionFromMenu(_ item: NSMenuItem) { if let id = item.representedObject as? String { perform("extension.open", ["id": id]) } }
    @objc func manageExtensions() { perform("extensions.manage") }
    @objc func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(setDevToolsDock(_:)) { item.state = Int(DerivativeDevToolsDock()) == item.tag ? .on : .off; return true }
        return item.action == #selector(separateSplit) ? model.splitIDs.count == 2 : true
    }
    private func installMenu() {
        let menu = NSMenu()
        func section(_ title: String, _ items: [(String, Selector, String)]) {
            let parent = NSMenuItem(); let sub = NSMenu(title: title)
            for (label, action, key) in items {
                let item = NSMenuItem(title: label, action: action, keyEquivalent: key)
                item.target = action == #selector(NSApplication.terminate(_:)) ? NSApp : self; sub.addItem(item)
            }
            parent.submenu = sub; menu.addItem(parent)
        }
        section("Derivative", [("About Derivative", #selector(about), ""), ("Settings…", #selector(settings), ","), ("Quit Derivative", #selector(NSApplication.terminate(_:)), "q")])
        let updates = NSMenuItem(title: "Check for Updates…", action: #selector(BrowserUpdater.checkForUpdates(_:)), keyEquivalent: "")
        updates.target = BrowserUpdater.shared
        menu.items.first?.submenu?.insertItem(updates, at: 1)
        section("File", [("New Tab", #selector(newSearch), "t"), ("Open Location", #selector(editSearch), "l"), ("Close Tab", #selector(closeActiveTab), "w")])
        let edit = NSMenuItem(); edit.submenu = NSMenu(title: "Edit")
        for (label, action, key) in [("Undo", "undo:", "z"), ("Cut", "cut:", "x"), ("Copy", "copy:", "c"), ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a")] { edit.submenu?.addItem(withTitle: label, action: Selector(action), keyEquivalent: key) }
        // ⇧⌘Z redo; ⇧⌘V pastes without formatting (Chrome's Paste and Match Style; ⌥⇧⌘V also works).
        let redo = NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "z"); redo.keyEquivalentModifierMask = [.command, .shift]
        edit.submenu?.insertItem(redo, at: 1)
        let plain = NSMenuItem(title: "Paste and Match Style", action: #selector(pasteMatchingStyle), keyEquivalent: "v"); plain.keyEquivalentModifierMask = [.command, .shift]; plain.target = self
        let plainAlternate = NSMenuItem(title: "Paste and Match Style", action: #selector(pasteMatchingStyle), keyEquivalent: "v"); plainAlternate.keyEquivalentModifierMask = [.command, .shift, .option]; plainAlternate.target = self
        plainAlternate.isAlternate = true; plainAlternate.isHidden = true; plainAlternate.allowsKeyEquivalentWhenHidden = true
        if let paste = edit.submenu?.items.firstIndex(where: { $0.title == "Paste" }) { edit.submenu?.insertItem(plain, at: paste + 1); edit.submenu?.insertItem(plainAlternate, at: paste + 2) }
        menu.addItem(edit)
        section("View", [("Toggle Sidebar", #selector(toggleSidebar), "s"), ("Pin Tab", #selector(pinActiveTab), "d"), ("Reload", #selector(reload), "r"), ("Zoom In", #selector(zoomInPage), "="), ("Zoom Out", #selector(zoomOutPage), "-"), ("Actual Size", #selector(resetPageZoom), "0"), ("Back", #selector(back), "["), ("Forward", #selector(forward), "]")])
        section("Extensions", [("Get Extensions…", #selector(getExtensions), ""), ("Manage Extensions…", #selector(manageExtensions), "")])
        section("Window", [("Minimize", #selector(minimizeWindowControl), "m"), ("Zoom", #selector(zoomWindowControl), ""), ("Bring to Front", #selector(restoreWindowControl), "")])
        let fullscreen = NSMenuItem(title: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
        fullscreen.target = window; fullscreen.keyEquivalentModifierMask = [.control, .command]
        menu.items.first(where: { $0.submenu?.title == "View" })?.submenu?.addItem(fullscreen)
        let unsplit = NSMenuItem(title: "Separate Split View", action: #selector(separateSplit), keyEquivalent: ""); unsplit.target = self
        menu.items.first(where: { $0.submenu?.title == "View" })?.submenu?.insertItem(unsplit, at: 2)
        // Arc's ⌃⇧=. Shift turns = into + on most keyboards, so ⌃+ is a hidden alternate.
        let split = NSMenuItem(title: "Split with Previous Tab", action: #selector(splitWithPrevious), keyEquivalent: "="); split.target = self; split.keyEquivalentModifierMask = [.control, .shift]
        let splitPlus = NSMenuItem(title: "Split with Previous Tab", action: #selector(splitWithPrevious), keyEquivalent: "+"); splitPlus.target = self; splitPlus.keyEquivalentModifierMask = [.control]
        splitPlus.isHidden = true; splitPlus.allowsKeyEquivalentWhenHidden = true
        menu.items.first(where: { $0.submenu?.title == "View" })?.submenu?.insertItem(split, at: 2)
        menu.items.first(where: { $0.submenu?.title == "View" })?.submenu?.insertItem(splitPlus, at: 3)
        let tools = NSMenuItem(title: "Developer Tools", action: #selector(toggleDevTools), keyEquivalent: "i"); tools.target = self; tools.keyEquivalentModifierMask = [.command, .option]
        menu.items.first(where: { $0.submenu?.title == "View" })?.submenu?.addItem(tools)
        // Where Developer Tools sit, like Chrome's "Dock side".
        let dock = NSMenuItem(title: "Developer Tools Position", action: nil, keyEquivalent: ""); let sides = NSMenu(title: "Developer Tools Position")
        for (index, name) in ["Dock to Right", "Dock to Left", "Dock to Bottom", "Separate Window"].enumerated() {
            let item = NSMenuItem(title: name, action: #selector(setDevToolsDock(_:)), keyEquivalent: ""); item.target = self; item.tag = index; sides.addItem(item)
        }
        dock.submenu = sides
        menu.items.first(where: { $0.submenu?.title == "View" })?.submenu?.addItem(dock)
        let privateItem = NSMenuItem(title: "New Private Tab", action: #selector(openPrivate), keyEquivalent: "n"); privateItem.target = self; privateItem.keyEquivalentModifierMask = [.command, .shift]; menu.items.first(where: { $0.submenu?.title == "File" })?.submenu?.insertItem(privateItem, at: 1)
        let reopen = NSMenuItem(title: "Reopen Closed Tab", action: #selector(reopenTab), keyEquivalent: "t"); reopen.target = self; reopen.keyEquivalentModifierMask = [.command, .shift]; menu.items.first(where: { $0.submenu?.title == "File" })?.submenu?.insertItem(reopen, at: 2)
        menu.items.first(where: { $0.submenu?.title == "File" })?.submenu?.insertItem(.separator(), at: 3)
        let extensionsMenu = menu.items.first(where: { $0.submenu?.title == "Extensions" })?.submenu
        extensionsMenu?.delegate = extensionsMenuDelegate
        extensionsMenuDelegate.controller = self
        NSApp.mainMenu = menu
    }
}

/// Rebuilds the installed-extension items each time the Extensions menu opens.
@MainActor final class ExtensionsMenuDelegate: NSObject, NSMenuDelegate {
    weak var controller: BrowserController?
    func menuNeedsUpdate(_ menu: NSMenu) {
        MainActor.assumeIsolated {
            while menu.items.count > 2 { menu.removeItem(at: 2) }
            guard let controller, !controller.model.extensions.isEmpty else { return }
            menu.addItem(.separator())
            for item in controller.model.extensions {
                let entry = NSMenuItem(title: item.name, action: #selector(BrowserController.openExtensionFromMenu(_:)), keyEquivalent: "")
                entry.target = controller; entry.representedObject = item.id
                if let icon = item.icon { icon.size = NSSize(width: 16, height: 16); entry.image = icon }
                entry.isEnabled = item.enabled
                menu.addItem(entry)
            }
        }
    }
}
@MainActor let extensionsMenuDelegate = ExtensionsMenuDelegate()

@MainActor var currentController: BrowserController?
@_cdecl("DerivativeCreateWindow") @MainActor func createWindow() -> UnsafeMutableRawPointer {
    let created = BrowserController(); created.webkit.controller = created; currentController = created; return Unmanaged.passUnretained(created.pageHost).toOpaque()
}
@_cdecl("DerivativeReady") @MainActor func ready(_ startup: UnsafePointer<CChar>) { currentController?.bootstrap(String(cString: startup)) }
@_cdecl("DerivativeUpdateTab") @MainActor func updateTab(_ id: UnsafePointer<CChar>, _ title: UnsafePointer<CChar>, _ url: UnsafePointer<CChar>, _ loading: Bool, _ back: Bool, _ forward: Bool) {
    currentController?.update(String(cString: id), title: String(cString: title), url: String(cString: url), loading: loading, back: back, forward: forward)
}
@_cdecl("DerivativeTabClosed") @MainActor func tabClosed(_ id: UnsafePointer<CChar>) { currentController?.tabClosed(String(cString: id)) }
@_cdecl("DerivativeNeedsDRM") @MainActor func needsDRM(_ id: UnsafePointer<CChar>) { currentController?.switchToWebKit(String(cString: id)) }
@_cdecl("DerivativeFinishQuit") @MainActor func finishQuit() { currentController?.finishQuit() }
@_cdecl("DerivativeCancelQuit") @MainActor func cancelQuit() { currentController?.showActive() }
@_cdecl("DerivativeOpenPopup") @MainActor func openPopup(_ opener: UnsafePointer<CChar>, _ url: UnsafePointer<CChar>, _ mode: Int32) {
    guard let controller = currentController else { return }
    let openerID = String(cString: opener)
    // A link opened from inside a peek replaces the peek's page with a new tab in the Space.
    if openerID == controller.peekTab?.id { controller.closePeek(keep: false); controller.store.open(String(cString: url)); controller.showActive(); return }
    guard let tab = controller.store.state.tabs.first(where: { $0.id == openerID }) else { return }
    if mode == 2 { controller.openPeek(String(cString: url)); return }
    if mode == 1 {
        // ⌘-click: keep the reader on the current page; the new tab loads when selected.
        controller.store.open(String(cString: url), spaceId: tab.spaceId, select: false)
    } else {
        controller.store.open(String(cString: url), spaceId: tab.spaceId); controller.showActive()
    }
}
/// A window the page opened for real (a call or sign-in window): Chromium already
/// created its page under `id`, so the tab only has to be added and shown.
@_cdecl("DerivativeAdoptPopup") @MainActor func adoptPopup(_ opener: UnsafePointer<CChar>, _ id: UnsafePointer<CChar>, _ url: UnsafePointer<CChar>) {
    guard let controller = currentController else { return }
    let space = controller.store.state.tabs.first(where: { $0.id == String(cString: opener) })?.spaceId
    controller.store.open(String(cString: url), spaceId: space, id: String(cString: id)); controller.showActive()
}
@_cdecl("DerivativeExtensionPopupClosed") @MainActor func extensionPopupClosed() {
    if let model = currentController?.model, model.extensionPopupAnchor == "window" { model.extensionPopupID = nil }
}
@_cdecl("DerivativeExtensionOpenLink") @MainActor func extensionOpenLink(_ url: UnsafePointer<CChar>) {
    guard let controller = currentController else { return }
    controller.model.extensionPopupID = nil
    controller.store.open(String(cString: url)); controller.showActive()
}
@_cdecl("DerivativePageFavicon") @MainActor func pageFavicon(_ url: UnsafePointer<CChar>, _ png: UnsafePointer<UInt8>, _ length: Int32, _ remember: Bool) {
    FaviconLoader.shared.store(page: String(cString: url), png: Data(bytes: png, count: Int(length)), remember: remember)
}
@_cdecl("DerivativeShowError") @MainActor func showError(_ message: UnsafePointer<CChar>) { currentController?.model.error = String(cString: message) }
@_cdecl("DerivativeShortcut") @MainActor func shortcut(_ key: Int32) {
    guard let controller = currentController else { return }
    switch key {
    case 1100: controller.recent(1)
    case 1101: controller.recent(-1)
    case 1102: controller.reopenTab()
    case 1108: controller.openPrivate()
    case 1103: controller.perform("copy")
    case 1104: DerivativeHardReload()
    case 1105: controller.stepTab(-1)
    case 1106: controller.stepTab(1)
    case 1110: controller.commitRecent()
    case 1111: controller.maximizeWindowControl()
    case 1112: controller.zoomInPage()
    case 1113: controller.zoomOutPage()
    case 1114: controller.resetPageZoom()
    case 1200: controller.stepSpace(-1)
    case 1201: controller.stepTab(-1)
    case 1202: controller.stepSpace(1)
    case 1203: controller.stepTab(1)
    case 188: controller.settings()
    case 219: controller.back()
    case 221: controller.forward()
    case 84: controller.newSearch()
    case 76: controller.editSearch()
    case 83: controller.toggleSidebar()
    case 82: controller.reload()
    case 81: controller.window.performClose(nil)
    case 87: controller.closeActiveTab()
    case 68: controller.pinActiveTab()
    case 70: controller.showFind()
    case 71: controller.findBar?.findNext()
    case 1107: controller.findBar?.findPrevious()
    case 1300: controller.closePeek(keep: false)
    case 1001...1009:
        let index = Int(key)-1001
        if controller.store.state.spaces.indices.contains(index) { controller.selectSpace(controller.store.state.spaces[index].id) }
    case 49...57:
        let tabs = controller.store.orderedTabs
        let index = key == 57 ? tabs.count-1 : Int(key)-49
        if tabs.indices.contains(index) { controller.selectTab(tabs[index].id) }
    default: break
    }
}

@_cdecl("DerivativeTabError") @MainActor func tabError(_ id: UnsafePointer<CChar>, _ message: UnsafePointer<CChar>) {
    guard let controller = currentController, let index = controller.store.state.tabs.firstIndex(where: { $0.id == String(cString: id) }) else { return }
    controller.store.state.tabs[index].error = String(cString: message); controller.store.state.tabs[index].loading = false; controller.layoutErrors()
}

@_cdecl("DerivativeWebsiteFullscreen") @MainActor func websiteFullscreen(_ fullscreen: Bool) {
    guard let controller = currentController else { return }
    if fullscreen, !controller.window.styleMask.contains(.fullScreen) { controller.pageEnteredFullscreen = true; controller.window.toggleFullScreen(nil) }
    else if !fullscreen, controller.pageEnteredFullscreen { controller.pageEnteredFullscreen = false; if controller.window.styleMask.contains(.fullScreen) { controller.window.toggleFullScreen(nil) } }
}
