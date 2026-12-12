import Foundation

/// Per-site permission choices, kept separately for each Space (Spaces have
/// separate sign-ins, so a site allowed in Work isn't allowed in Personal).
/// Missing means "ask". Private browsing choices live only in memory.
enum SitePermission {
    static let kinds: [(key: String, title: String, icon: String)] = [
        ("camera", "Camera", "camera"), ("microphone", "Microphone", "mic"),
        ("location", "Location", "location"), ("notifications", "Notifications", "bell"),
        ("clipboard", "Clipboard", "doc.on.clipboard"), ("popups", "Pop-ups and redirects", "macwindow.on.rectangle")
    ]
    /// "https://www.example.com:443/path" → "https://www.example.com"
    static func origin(_ url: String) -> String? {
        guard let parts = URLComponents(string: url), let scheme = parts.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = parts.host?.lowercased(), !host.isEmpty else { return nil }
        let port = parts.port.map { ($0 == 443 && scheme == "https") || ($0 == 80 && scheme == "http") ? "" : ":\($0)" } ?? ""
        return "\(scheme)://\(host)\(port)"
    }
    static func key(space: String, origin: String, kind: String) -> String { "\(space)|\(origin)|\(kind)" }
}

extension BrowserController {
    func sitePermission(space: String, url: String, kind: String) -> String {
        guard let origin = SitePermission.origin(url) else { return "ask" }
        let key = SitePermission.key(space: space, origin: origin, kind: kind)
        return (space == privateSpaceID ? model.privatePermissions[key] : store.state.sitePermissions?[key]) ?? "ask"
    }
    func setSitePermission(space: String, url: String, kind: String, value: String) {
        guard let origin = SitePermission.origin(url) else { return }
        let key = SitePermission.key(space: space, origin: origin, kind: kind)
        let stored: String? = value == "ask" ? nil : value
        space.withCString { s in origin.withCString { o in kind.withCString { k in value.withCString { v in DerivativeApplySitePermission(s, o, k, v) } } } }
        if space == privateSpaceID { model.privatePermissions[key] = stored; model.permissionsRevision += 1; return }
        var all = store.state.sitePermissions ?? [:]
        all[key] = stored
        store.state.sitePermissions = all.isEmpty ? nil : all
        model.permissionsRevision += 1
    }
    func resetSitePermissions(space: String, url: String) {
        for kind in SitePermission.kinds { setSitePermission(space: space, url: url, kind: kind.key, value: "ask") }
    }
}

@MainActor private func tabSpace(_ controller: BrowserController, _ id: String) -> String {
    if id == controller.peekTab?.id { return controller.peekTab!.spaceId }
    return controller.store.state.tabs.first { $0.id == id }?.spaceId ?? controller.store.state.activeSpaceId
}

/// 0 = ask, 1 = allow, 2 = block.
@_cdecl("DerivativeSitePermission") @MainActor func sitePermissionQuery(_ id: UnsafePointer<CChar>, _ origin: UnsafePointer<CChar>, _ kind: UnsafePointer<CChar>) -> Int32 {
    guard let controller = currentController else { return 0 }
    switch controller.sitePermission(space: tabSpace(controller, String(cString: id)), url: String(cString: origin), kind: String(cString: kind)) {
    case "allow": return 1
    case "block": return 2
    default: return 0
    }
}
@_cdecl("DerivativeRememberSitePermission") @MainActor func rememberSitePermission(_ id: UnsafePointer<CChar>, _ origin: UnsafePointer<CChar>, _ kind: UnsafePointer<CChar>, _ allow: Bool) {
    guard let controller = currentController else { return }
    controller.setSitePermission(space: tabSpace(controller, String(cString: id)), url: String(cString: origin), kind: String(cString: kind), value: allow ? "allow" : "block")
}
@_cdecl("DerivativePopupBlocked") @MainActor func popupBlocked(_ id: UnsafePointer<CChar>) {
    guard let controller = currentController, String(cString: id) == controller.store.state.activeTabId else { return }
    controller.model.blockedPopups += 1
}

extension BrowserModel {
    /// The active tab's saved choice for `kind`: "ask", "allow" or "block".
    func sitePermission(_ kind: String) -> String {
        _ = permissionsRevision
        guard let tab = store.active, let origin = SitePermission.origin(address) else { return "ask" }
        let key = SitePermission.key(space: tab.spaceId, origin: origin, kind: kind)
        return (tab.spaceId == privateSpaceID ? privatePermissions[key] : store.state.sitePermissions?[key]) ?? "ask"
    }
}
