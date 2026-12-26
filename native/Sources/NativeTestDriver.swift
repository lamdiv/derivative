import AppKit
import Foundation

/// Local integration driver, enabled only by an explicit test-launch environment.
/// Watches a disposable directory; websites receive no access to this interface.
@MainActor final class NativeTestDriver {
    private weak var controller: BrowserController?
    private let directory: URL
    private var source: DispatchSourceFileSystemObject?
    init(directory: URL, controller: BrowserController) {
        self.directory = directory; self.controller = controller
        do { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) }
        catch { return }
        let descriptor = open(directory.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let watcher = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: .write, queue: .main)
        watcher.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.drain() } }
        watcher.setCancelHandler { close(descriptor) }; source = watcher; watcher.resume(); drain()
    }
    private func drain() {
        guard let controller, let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        for file in files.filter({ $0.lastPathComponent.hasSuffix(".command.json") }).sorted(by: { $0.path < $1.path }) {
            guard let data = try? Data(contentsOf: file), let command = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            try? FileManager.default.removeItem(at: file)
            let id = command["id"] as? String ?? ""
            var dropOperation = ""
            var keyHandled = false
            switch command["action"] as? String {
            case "password.import":
                if let space = controller.store.state.spaces.first(where: { $0.id == id }) {
                    controller.model.passwordImport.begin(file: URL(fileURLWithPath: command["path"] as? String ?? ""), space: space)
                }
            case "password.resolve": controller.model.passwordImport.resolve(replacing: Set(command["replace"] as? [Int] ?? []))
            case "import.source":
                let location = URL(fileURLWithPath: command["path"] as? String ?? "")
                if command["html"] as? Bool == true {
                    controller.model.browserImport.select(BrowserImportSource(name: "Test bookmarks", location: location, kind: .html))
                } else if let source = try? BrowserImporter.profile(at: location) { controller.model.browserImport.select(source) }
                controller.model.browserImport.spaceID = id.isEmpty ? controller.store.state.activeSpaceId : id
                controller.model.settingsSection = "Import"; controller.settings()
            case "import.preview": controller.model.browserImport.load()
            case "import.confirm": controller.model.browserImport.commit(to: controller.store)
            case "selectSpace": controller.selectSpace(id)
            case "selectTab": controller.selectTab(id)
            case "closeTab": controller.closeTab(id)
            case "openFavorite": controller.openFavorite(id)
            case "providerDrop":
                let provider = controller.model.provider(command["token"] as? String ?? "")
                // Reproduce mouse-up clearing presentation state before SwiftUI receives the drop.
                controller.model.dragging = nil; controller.model.dropTarget = nil
                let drop = SidebarDrop(model: controller.model, kind: command["kind"] as? String ?? "", id: id)
                _ = drop.performProviderDrop(provider, y: command["y"] as? Double ?? 17)
            case "drop":
                controller.model.dragging = command["token"] as? String
                let drop = SidebarDrop(model: controller.model, kind: command["kind"] as? String ?? "", id: id)
                dropOperation = drop.canDrop ? (drop.operation == .copy ? "copy" : "move") : "none"
                _ = drop.performTokenDrop(y: command["y"] as? Double ?? 0)
                controller.model.dragging = nil
            case "context.closeTools": DerivativeCloseDevTools()
            case "context.command": _ = DerivativeTestContextCommand(Int32(command["command"] as? Int ?? 0))
            case "window.fullscreen": controller.maximizeWindowControl()
            case "window.minimize": controller.windowButtons[1].performClick(nil)
            case "window.restore": controller.window.deminiaturize(nil)
            case "downloads.toggle": controller.model.downloadsExpanded.toggle()
            case "homeQuery": controller.homeSearch.query = command["query"] as? String ?? ""
            case "searchQuery": controller.searchModel?.query = command["query"] as? String ?? ""
            case "searchMove": controller.searchModel?.moveSelection(command["step"] as? Int ?? 1, in: controller.store)
            case "searchKey":
                // A real key event through the app, so the field editor and modifier checks run as for a person.
                let shift = command["shift"] as? Bool ?? false, forward = command["forward"] as? Bool ?? false
                if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: shift ? .shift : [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                windowNumber: controller.window.windowNumber, context: nil, characters: forward ? "\u{F728}" : "\u{7F}",
                                                charactersIgnoringModifiers: forward ? "\u{F728}" : "\u{7F}", isARepeat: false, keyCode: forward ? 117 : 51),
                   let editor = controller.window.firstResponder as? NSTextView {
                    NativeSearchField.replayedEvent = event; editor.keyDown(with: event); NativeSearchField.replayedEvent = nil
                }
            case "search": controller.showSearch(edit: command["edit"] as? Bool ?? false)
            case "dismissSearch": controller.closeSearch()
            case "searchChoose": controller.searchChose(id)
            case "submit": controller.navigate(command["input"] as? String ?? "", newTab: command["newTab"] as? Bool ?? true)
            case "toggleSidebar": controller.toggleSidebar()
            case "systemControlsReveal":
                for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { controller.window.standardWindowButton(type)?.isHidden = false }
                NSApp.updateWindows()
            case "relayoutTitlebar":
                let titlebar = controller.window.standardWindowButton(.closeButton)?.superview
                titlebar?.needsLayout = true
                titlebar?.layoutSubtreeIfNeeded()
                NSApp.updateWindows()
            case "revealSidebar": controller.setRevealed(command["visible"] as? Bool ?? true)
            case "sidebarHover": controller.updateSidebarHover(NSPoint(x: command["x"] as? Double ?? 0, y: command["y"] as? Double ?? 100))
            case "sidebarSize":
                controller.store.state.preferences.sidebarSize = id
                controller.store.state.preferences.customSidebarWidth = nil
                controller.layout()
            case "fullscreenPhase":
                let notice = Notification(name: NSWindow.didResizeNotification, object: controller.window)
                switch command["phase"] as? String {
                case "entering": controller.windowWillEnterFullScreen(notice)
                case "entered": controller.windowDidEnterFullScreen(notice)
                case "exiting": controller.windowWillExitFullScreen(notice)
                case "exited": controller.windowDidExitFullScreen(notice)
                case "failedEntering": controller.windowDidFailToEnterFullScreen(controller.window)
                default: break
                }
            case "expandedLayout":
                // Exercise fullscreen composition without moving the user's desktop into a Space.
                controller.model.expanded = command["expanded"] as? Bool ?? true
                controller.nativeFullscreen = controller.model.expanded
                controller.model.pinned = !controller.model.expanded
                controller.revealed = false
                controller.layout()
            case "sidebarDrag":
                let handle = controller.sidebarResizeHandle
                guard !handle.isHidden else { break }
                let start = handle.convert(NSPoint(x: handle.bounds.midX, y: handle.bounds.midY), to: nil)
                let end = NSPoint(x: start.x+(command["dx"] as? Double ?? 0), y: start.y)
                for (type, point) in [(NSEvent.EventType.leftMouseDown, start), (.leftMouseDragged, end), (.leftMouseUp, end)] {
                    if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: controller.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                        switch type {
                        case .leftMouseDown: handle.mouseDown(with: event)
                        case .leftMouseDragged: handle.mouseDragged(with: event)
                        default: handle.mouseUp(with: event)
                        }
                    }
                }
            case "sidebarResize":
                if !controller.sidebarResizing { controller.beginSidebarResize() }
                controller.resizeSidebar(rawWidth: CGFloat(command["width"] as? Double ?? 288), finished: command["finished"] as? Bool ?? true)
            case "resize":
                controller.window.setContentSize(NSSize(width: command["width"] as? Double ?? 1280, height: command["height"] as? Double ?? 840))
                controller.layout()
            case "swipe": _ = controller.handleSwipe(dx: command["dx"] as? Double ?? 0, dy: command["dy"] as? Double ?? 0, time: command["time"] as? Double ?? 0, phase: SpaceSwipePhase(rawValue: command["phase"] as? String ?? "") ?? (command["began"] as? Bool == true ? .began : .unphased))
            case "chromiumKey":
                keyHandled = DerivativeTestZoomKey(Int32(command["code"] as? Int ?? 187), command["shift"] as? Bool ?? false, command["command"] as? Bool ?? true, command["option"] as? Bool ?? false)
            case "keyEvent":
                var flags: NSEvent.ModifierFlags = []
                if command["command"] as? Bool ?? true { flags.insert(.command) }
                if command["shift"] as? Bool ?? false { flags.insert(.shift) }
                if command["option"] as? Bool ?? false { flags.insert(.option) }
                let text = command["characters"] as? String ?? "="
                if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: controller.window.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: UInt16(command["code"] as? Int ?? 24)) { keyHandled = controller.handleKey(event) }
            case "shortcut": shortcut(Int32(command["key"] as? Int ?? 0))
            case "recent": controller.recent(command["step"] as? Int ?? 1)
            case "commitRecent": controller.commitRecent()
            case "find":
                controller.showFind()
                controller.findBar?.field.stringValue = command["text"] as? String ?? ""
                (command["text"] as? String ?? "").withCString { DerivativeFind($0, true, false) }
            case "findNext": controller.findBar?.findNext()
            case "closeFind": controller.hideFind()
            case "capture":
                // Render the native chrome (not webpage pixels) to a PNG for visual review.
                let target = command["target"] as? String
                let popover = NSApp.windows.first { $0.isVisible && String(describing: type(of: $0)).contains("Popover") }?.contentView
                let view: NSView = target == "sidebar" ? controller.sidebarContent : target == "settings" ? (controller.settingsWindow?.contentView ?? controller.root) : target == "popover" ? (popover ?? controller.root) : controller.root
                if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: command["path"] as? String ?? "/dev/null"))
                }
            case "extensionPopupURL": _ = controller.store.state.activeSpaceId.withCString { space in (command["url"] as? String ?? "").withCString { DerivativeShowExtensionPopup(space, $0, 200, 700) } }
            case "extensionPopupEval": _ = (command["script"] as? String ?? "").withCString { DerivativeTestExtensionPopupEval($0) }
            case "passwordAnswer": if let offer = controller.model.passwordOffer { offer.token.withCString { DerivativePasswordAnswer($0, Int32(command["choice"] as? Int ?? 0)) }; if (command["choice"] as? Int ?? 0) != 1 { controller.model.passwordOffer = nil } }
            case "passwordNever": if let offer = controller.model.passwordOffer { PasswordNeverList.add(space: offer.space, origin: offer.origin); offer.token.withCString { DerivativePasswordAnswer($0, 2) }; controller.model.passwordOffer = nil }
            case "themePicker": controller.model.themePickerSpace = id.isEmpty ? nil : id
            case "updateAvailable": BrowserUpdater.shared.availableVersion = (command["version"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            case "welcomeStep": controller.model.welcomeStep = Int(command["step"] as? String ?? "0") ?? 0
            case "settingsSection": controller.model.settingsSection = command["section"] as? String ?? "General"
            case "dragTab": controller.model.dragging = id.isEmpty ? nil : "tab:"+id
            case "splitCloseButton": if let index = command["index"] as? Int, controller.splitHeaders.indices.contains(index), !controller.splitHeaders[index].isHidden { controller.closeSplitPane(index: index) }
            case "splitWithPrevious": controller.splitWithPrevious()
            case "menuKey":
                // Finds the menu item a shortcut would trigger, the way AppKit matches it.
                let key = command["key"] as? String ?? "", mods = NSEvent.ModifierFlags(rawValue: UInt(command["modifiers"] as? Int ?? 0))
                func find(_ menu: NSMenu) -> NSMenuItem? { for item in menu.items { if let sub = item.submenu, let hit = find(sub) { return hit }; if item.keyEquivalent == key && item.keyEquivalentModifierMask == mods { return item } }; return nil }
                if let item = NSApp.mainMenu.flatMap(find), let action = item.action { NSApp.sendAction(action, to: item.target, from: item) }
            case "splitDrop": controller.splitWithDropped(id, onLeft: command["left"] as? Bool ?? false)
            case "tabMute": controller.perform("tab.mute", ["id": id, "muted": String(command["muted"] as? Bool ?? true)])
            default:
                var values: [String: String] = [:]
                for (key, value) in command { if let string = value as? String { values[key] = string } }
                controller.perform(command["action"] as? String ?? "", values)
            }
            controller.root.layoutSubtreeIfNeeded()
            let state = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(controller.store.state))) ?? [:]
            let bounds = controller.pageHost.frame
            let buttons = controller.windowButtons.map { button -> [String: Any] in
                let center = controller.root.convert(NSPoint(x: button.bounds.midX, y: button.bounds.midY), from: button)
                let hit = controller.root.hitTest(controller.root.convert(center, to: controller.root.superview))
                return ["bounds": rect(controller.root.convert(button.bounds, from: button)), "hidden": button.isHidden, "hitTarget": hit === button]
            }
            let importer = controller.model.browserImport
            let importState: [String: Any] = ["busy": importer.busy, "ready": importer.preview != nil, "bookmarks": importer.preview?.bookmarks.count ?? 0, "history": importer.preview?.history.count ?? 0, "message": importer.message, "failure": importer.failure]
            let passwords = controller.model.passwordImport
            let passwordImportState: [String: Any] = ["busy": passwords.busy, "status": passwords.result?.status ?? "", "imported": passwords.result?.numberImported ?? 0, "conflicts": passwords.conflicts.map { ["id": $0.id, "site": SavedBrowserState.displayAddress($0.url)] as [String: Any] }, "failure": passwords.failure]
            let reply: [String: Any] = [
                "passwordImport": passwordImportState,
                "import": importState, "passwordWindowCount": DerivativePasswordWindowCount(),
                "displayAddress": controller.model.displayAddress, "keyHandled": keyHandled, "pageZoom": DerivativePageZoom(), "pageMuted": DerivativePageMuted(), "siteControlsOpen": controller.model.siteControlsOpen,
                "zoomIndicatorVisible": controller.model.zoomIndicatorVisible,
                "zoomIndicatorBounds": rect(controller.zoomIndicator.frame),
                "zoomIndicatorInterceptsClicks": controller.zoomIndicator.hitTest(.zero) != nil,
                "devToolsOpen": DerivativeHasDevTools(), "devToolsDocked": DerivativeDevToolsDocked(),
                "contextMenu": (try? JSONSerialization.jsonObject(with: Data(String(cString: DerivativeContextMenuSnapshot()).utf8))) ?? [:],
                "visibleFavoriteIDs": controller.store.currentFavorites.map(\.id), "dropOperation": dropOperation, "favoriteRows": favoriteRowSizes(controller.store.currentFavorites.count, perRow: favoritesPerRow(sidebarWidth: controller.store.state.preferences.sidebarWidth)),
                "systemControlsHidden": [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { controller.window.standardWindowButton($0)?.isHidden },
                "fullscreenTransitioning": controller.fullscreenTransitioning,
                "windowFullscreen": controller.window.styleMask.contains(.fullScreen), "rootHidden": controller.root.isHidden, "rootAttached": controller.root.window === controller.window,
                "windowMiniaturized": controller.window.isMiniaturized,
                "downloadsExpanded": controller.model.downloadsExpanded, "sidebarTransitioning": controller.sidebarTransitioning,
                "sidebarPresentationX": controller.sidebar.layer?.presentation()?.frame.minX ?? controller.sidebar.frame.minX,
                "splitIDs": controller.model.splitIDs, "paneIDs": controller.model.paneIDs, "splitCloseButtons": controller.splitHeaders.filter { !$0.isHidden && $0.superview != nil }.count, "overlay": controller.overlayKind,
                "sidebarMode": controller.model.effectiveSidebarMode, "dark": controller.model.dark, "swipeEdge": controller.model.swipeEdge ?? "", "swipeOffset": controller.model.swipeOffset,
                "swipeAnimating": controller.model.swipeOutgoing != nil, "swipePreviewCaptured": controller.swipeCapture != nil,
                "reduceMotion": NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                "searchText": controller.searchModel?.query ?? "", "searchFocused": controller.window.firstResponder is NSTextView, "extensionPopupTitle": String(cString: DerivativeTestExtensionPopupTitle()), "extensionPopupOpen": DerivativeTestExtensionPopupEval(""), "passwordOffer": controller.model.passwordOffer.map { ["origin": $0.origin, "username": $0.username, "update": $0.update, "saved": $0.saved] as [String: Any] } ?? NSNull(), "pasteMatchStyleTarget": controller.window.firstResponder.map { responder in sequence(first: responder, next: { $0.nextResponder }).first { $0.responds(to: Selector(("pasteAndMatchStyle:"))) }.map { String(describing: type(of: $0)) } ?? "none:" + String(describing: type(of: responder)) } ?? "", "pasteMatchStyleMenu": NSApp.mainMenu?.items.first { $0.submenu?.title == "Edit" }?.submenu?.items.contains { $0.title == "Paste and Match Style" && $0.keyEquivalent == "v" && $0.keyEquivalentModifierMask == [.command, .shift] } ?? false, "extensions": controller.model.extensions.map(\.id), "searchSelected": controller.searchModel?.selected ?? -1,
                "searchResults": controller.searchModel?.presentation.results.map { ["id": $0.id, "kind": $0.kind, "url": $0.url] } ?? [],
                "suggestions": nativeSuggestions(command["query"] as? String ?? "", store: controller.store).map { ["id": $0.id, "kind": $0.kind, "url": $0.url] },
                "downloads": controller.model.downloads.map { ["id": $0.id, "path": $0.path, "name": $0.name, "status": $0.status] },
                "pageFrames": controller.pageHost.subviews.filter { view in view !== controller.home && view !== controller.splitDivider && !controller.splitHeaders.contains { $0 === view } && view !== controller.splitOutline && !view.isHidden }.map { rect($0.frame) },
                "state": state, "loadedPages": DerivativePageCount(), "sleepingIDs": Array(controller.model.sleepingIDs), "audibleIDs": Array(controller.model.audibleIDs), "mutedIDs": Array(controller.model.mutedIDs),
                "peekOpen": controller.peekTab != nil, "blockedPopups": controller.model.blockedPopups, "peekCardAlpha": DerivativePeekView().map { Double(Unmanaged<NSView>.fromOpaque($0).takeUnretainedValue().alphaValue) } ?? -1, "peekPrewarmID": controller.peekPrewarm?.id ?? "", "peekPrewarmTitle": controller.peekPrewarm?.title ?? "", "peekID": controller.peekTab?.id ?? "", "peekURL": controller.model.peekURL, "peekTitle": controller.model.peekTitle,
                "closedTabCount": controller.closedTabs.count, "webkitTabs": Array(controller.webkit.views.keys), "splitDropAttached": controller.splitDrop.superview != nil, "hoverLink": controller.model.linkStatusText, "linkStatusVisible": !controller.linkStatus.isHidden, "sidebarPinned": controller.model.pinned, "linkStatusBounds": rect(controller.linkStatus.frame),
                "findOpen": controller.findBar != nil, "findStatus": controller.findBar?.statusText ?? "",
                "searchSelectionLength": (controller.window.firstResponder as? NSTextView)?.selectedRange.length ?? -1,
                "searchBounds": rect(controller.searchPanel?.frame ?? .zero), "searchOpen": controller.searchPanel != nil, "homeVisible": !controller.home.isHidden, "clearingTabs": controller.model.clearingTabs,
                "sidebarVisible": !controller.sidebar.isHidden, "pageBounds": rect(bounds),
                "rootBounds": rect(controller.root.bounds), "sidebarBounds": rect(controller.sidebar.frame),
                "sidebarResizeBounds": rect(controller.sidebarResizeHandle.frame), "sidebarResizeHidden": controller.sidebarResizeHandle.isHidden,
                "sidebarResizeHitTarget": controller.root.hitTest(NSPoint(x: controller.sidebarResizeHandle.frame.midX, y: controller.sidebarResizeHandle.frame.midY)) === controller.sidebarResizeHandle,
                "sidebarResizing": controller.sidebarResizing, "pageCornerRadius": controller.pageHost.layer?.cornerRadius ?? 0,
                "sidebarControls": controls(in: controller.sidebar, controller: controller),
                "tabDragSurfaces": tabDragSurfaces(in: controller.sidebar, controller: controller), "windowButtons": buttons
            ]
            let result = directory.appendingPathComponent(file.lastPathComponent.replacingOccurrences(of: ".command.json", with: ".result.json"))
            if let data = try? JSONSerialization.data(withJSONObject: reply) { try? data.write(to: result, options: .atomic) }
            if command["action"] as? String == "quit" { controller.window.performClose(nil) }
        }
    }
    private func rect(_ value: NSRect) -> [String: CGFloat] {
        ["x": value.minX, "y": value.minY, "width": value.width, "height": value.height]
    }
    private func tabDragSurfaces(in view: NSView, controller: BrowserController) -> [[String: Any]] {
        guard !view.isHidden else { return [] }
        var result: [[String: Any]] = []
        if let surface = view as? TabDragView {
            let points = [NSPoint(x: 2, y: surface.bounds.midY),
                          NSPoint(x: surface.bounds.midX, y: surface.bounds.midY),
                          NSPoint(x: surface.bounds.maxX-2, y: surface.bounds.midY)]
            result.append(["id": surface.tabID, "width": surface.bounds.width, "height": surface.bounds.height,
                           "hitClasses": points.map { point in
                let local = controller.root.convert(point, from: surface)
                return controller.root.hitTest(controller.root.convert(local, to: controller.root.superview)).map { String(describing: type(of: $0)) } ?? "none"
            }, "hitRegions": points.map { point in
                let local = controller.root.convert(point, from: surface)
                return controller.root.hitTest(controller.root.convert(local, to: controller.root.superview)) === surface
            }])
        }
        for child in view.subviews { result += tabDragSurfaces(in: child, controller: controller) }
        return result
    }
    private func controls(in view: NSView, controller: BrowserController) -> [[String: Any]] {
        var result: [[String: Any]] = []
        if let id = view.identifier?.rawValue, id == "sidebar-header-layout" || id.hasPrefix("sidebar-tab-") {
            result.append(["label": id == "sidebar-header-layout" ? "header" : id, "bounds": rect(controller.root.convert(view.bounds, from: view))])
        }
        for child in view.subviews {
            result += controls(in: child, controller: controller)
        }
        return result
    }
    deinit { source?.cancel() }
}
