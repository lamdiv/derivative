import Foundation
import Combine

struct BrowserSpace: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var icon: String
    var color: String
}
struct BrowserFavorite: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var url: String
    var spaceId: String? = nil
}
struct BrowserFolder: Codable, Identifiable, Equatable {
    var id: String
    var spaceId: String
    var name: String
    var collapsed = false
}
struct BrowserTab: Codable, Identifiable, Equatable {
    var id: String
    var spaceId: String
    var url: String
    var title: String
    var pinned = false
    var favoriteId: String?
    var folderId: String?
    var lastActive: Double
    var loading = false
    var canBack = false
    var canForward = false
    var error: String?
    enum CodingKeys: String, CodingKey { case id, spaceId, url, title, pinned, favoriteId, folderId, lastActive }
}
/// A Today tab that went unused long enough to be archived. Searchable and
/// restorable from the Archive panel and ⌘T.
struct ArchivedTab: Codable, Identifiable, Equatable {
    var id: String
    var spaceId: String
    var url: String
    var title: String
    var archivedAt: Double
}
struct BrowserHistory: Codable, Equatable {
    var url: String
    var title: String
    var visitedAt: Double
}
struct BrowserPreferences: Codable, Equatable {
    var theme = "system"
    var sidebarMode = "fixed"
    var sidebarSize = "comfortable"
    var sidebarSide: String? = nil
    var sidebarOnRight: Bool { sidebarSide == "right" }
    var customSidebarWidth: Double? = nil
    var restoreSession = true
    var searchEngine = "google"
    var tabSleepMinutes: Int? = nil
    /// Hours a Today tab can go unused before it is archived; 0 turns archiving off.
    var archiveAfterHours: Int? = nil
    var colorIntensity: String? = nil
    var sidebarWidth: CGFloat { CGFloat(customSidebarWidth ?? (sidebarSize == "compact" ? 252 : sidebarSize == "wide" ? 320 : 288)) }
}
enum PageZoom {
    static let steps = [25, 50, 67, 75, 80, 90, 100, 110, 125, 150, 175, 200, 250, 300]
    static func next(_ current: Int, direction: Int) -> Int {
        direction > 0 ? (steps.first { $0 > current } ?? 300) : (steps.last { $0 < current } ?? 25)
    }
}
enum SidebarSizing {
    static let minimum: CGFloat = 220
    static let collapseThreshold: CGFloat = 132
    static func width(_ preferred: CGFloat, available: CGFloat) -> CGFloat {
        min(max(minimum, preferred), max(minimum, available * 2 / 3))
    }
}
struct SavedBrowserState: Codable, Equatable {
    var version = 2
    var spaces = [BrowserSpace(id: "personal", name: "Personal", icon: "camera.macro", color: "lavender"), BrowserSpace(id: "work", name: "Work", icon: "diamond", color: "mint"), BrowserSpace(id: "study", name: "Study", icon: "sun.max", color: "peach")]
    var tabs: [BrowserTab] = []
    var folders: [BrowserFolder] = []
    static let defaultFavorites = [
        BrowserFavorite(id: "github", name: "GitHub", url: "https://github.com/lamdiv/derivative"),
        BrowserFavorite(id: "derivative", name: "Derivative", url: "https://derivativebrowser.com/"),
        BrowserFavorite(id: "youtube", name: "YouTube", url: "https://www.youtube.com/")
    ]
    var favorites = Self.defaultFavorites
    var history: [BrowserHistory] = []
    var activeSpaceId = "personal"
    var activeTabId: String?
    var preferences = BrowserPreferences()
    // Restored only when "Pick up where you left off" is on.
    var closedTabs: [BrowserTab]? = nil
    var split: [String]? = nil
    var splitRatio: Double? = nil
    var archive: [ArchivedTab]? = nil
    /// "space|origin|kind" → "allow" or "block". Missing means ask.
    var sitePermissions: [String: String]? = nil
    /// Sites whose pages asked for protected (DRM) video: they open in WebKit.
    var webkitSites: [String]? = nil

    /// Replace only the complete, unedited starter collection. Custom collections stay intact.
    @discardableResult mutating func updateLegacyDefaultFavorites() -> Bool {
        let legacy = ["GitHub": "https://github.com/", "Wikipedia": "https://wikipedia.org/", "Are.na": "https://www.are.na/", "YouTube": "https://www.youtube.com/", "Reddit": "https://www.reddit.com/", "Figma": "https://www.figma.com/", "Notion": "https://www.notion.so/", "Gmail": "https://mail.google.com/", "Calendar": "https://calendar.google.com/"]
        let collections = Dictionary(grouping: favorites, by: \.spaceId)
        var changed = false
        for (owner, collection) in collections {
            guard collection.count == legacy.count, Set(collection.map(\.name)).count == legacy.count,
                  collection.allSatisfy({ legacy[$0.name] == $0.url }) else { continue }
            let replacements = Self.defaultFavorites.map { template -> BrowserFavorite in
                var item = template; item.spaceId = owner
                item.id = collection.first(where: { $0.name == template.name })?.id ?? UUID().uuidString
                return item
            }
            let oldIDs = Set(collection.map(\.id))
            for index in tabs.indices where tabs[index].favoriteId.map(oldIDs.contains) == true {
                if !replacements.contains(where: { $0.id == tabs[index].favoriteId && $0.url == tabs[index].url }) {
                    tabs[index].favoriteId = nil
                }
            }
            favorites.removeAll { $0.spaceId == owner }; favorites.append(contentsOf: replacements); changed = true
        }
        return changed
    }

    mutating func sanitize() {
        let validID: (String) -> Bool = { !$0.isEmpty && $0.count <= 80 && $0.range(of: "^[A-Za-z0-9_-]+$", options: .regularExpression) != nil }
        func unique<T>(_ values: [T], id: (T) -> String) -> [T] {
            var seen = Set<String>(); return values.filter { seen.insert(id($0)).inserted }
        }
        spaces = unique(Array(spaces.filter { validID($0.id) && !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.prefix(30)), id: { $0.id })
        if spaces.isEmpty { spaces = SavedBrowserState().spaces }
        let spaceIDs = Set(spaces.map(\.id))
        if !spaceIDs.contains(activeSpaceId) { activeSpaceId = spaces[0].id }
        var scoped: [BrowserFavorite] = []
        var counts: [String: Int] = [:]
        var migrated: [String: [String: String]] = [:]
        for favorite in unique(favorites.filter { validID($0.id) && Self.webURL($0.url) != nil }, id: { $0.id }) {
            let owners = favorite.spaceId.map { [$0] } ?? spaces.map(\.id)
            for owner in owners where spaceIDs.contains(owner) && counts[owner, default: 0] < 12 {
                var copy = favorite; copy.spaceId = owner
                if favorite.spaceId == nil {
                    if owner != activeSpaceId { copy.id = UUID().uuidString }
                    migrated[favorite.id, default: [:]][owner] = copy.id
                }
                scoped.append(copy); counts[owner, default: 0] += 1
            }
        }
        favorites = scoped; version = 2
        folders = unique(folders.filter { validID($0.id) && spaceIDs.contains($0.spaceId) }, id: { $0.id })
        tabs = unique(tabs.filter { validID($0.id) && spaceIDs.contains($0.spaceId) && Self.webURL($0.url) != nil }, id: { $0.id })
        for index in tabs.indices {
            if let id = tabs[index].favoriteId {
                let mapped = migrated[id]?[tabs[index].spaceId] ?? id
                tabs[index].favoriteId = favorites.contains { $0.id == mapped && $0.spaceId == tabs[index].spaceId } ? mapped : nil
            }
            if let id = tabs[index].folderId, !folders.contains(where: { $0.id == id && $0.spaceId == tabs[index].spaceId }) { tabs[index].folderId = nil }
        }
        if !tabs.contains(where: { $0.id == activeTabId && $0.spaceId == activeSpaceId }) {
            activeTabId = tabs.filter { $0.spaceId == activeSpaceId }.max(by: { $0.lastActive < $1.lastActive })?.id
        }
        // One entry per visit key, newest first (also cleans up duplicates saved by older versions).
        var seenHistory = Set<String>()
        history = Array(history.filter { Self.webURL($0.url) != nil && seenHistory.insert(Self.historyKey($0.url)).inserted }.prefix(2000))
        closedTabs = closedTabs.map { Array($0.filter { validID($0.id) && spaceIDs.contains($0.spaceId) && Self.webURL($0.url) != nil }.prefix(30)) }
        if let pair = split, pair.count != 2 || !pair.allSatisfy({ id in tabs.contains { $0.id == id } }) { split = nil }
        if let ratio = splitRatio, !ratio.isFinite || ratio < 0.2 || ratio > 0.8 { splitRatio = nil }
        archive = archive.map { Array(unique($0.filter { validID($0.id) && spaceIDs.contains($0.spaceId) && Self.webURL($0.url) != nil }, id: { $0.id }).prefix(500)) }
        if let hours = preferences.archiveAfterHours, ![0, 12, 24, 168].contains(hours) { preferences.archiveAfterHours = nil }
        if !["system", "light", "dark"].contains(preferences.theme) { preferences.theme = "system" }
        if !["fixed", "hover", "hidden"].contains(preferences.sidebarMode) { preferences.sidebarMode = "fixed" }
        if !["compact", "comfortable", "wide"].contains(preferences.sidebarSize) { preferences.sidebarSize = "comfortable" }
        if let side = preferences.sidebarSide, !["left", "right"].contains(side) { preferences.sidebarSide = nil }
        if let width = preferences.customSidebarWidth, !width.isFinite || width < Double(SidebarSizing.minimum) { preferences.customSidebarWidth = nil }
        if !["google", "duckduckgo"].contains(preferences.searchEngine) { preferences.searchEngine = "google" }
    }
    /// Sign-in, two-step and password-reset steps, and addresses carrying one-time
    /// codes or tokens: useless to revisit and private, so they stay out of history.
    /// One visit, however the address was dressed up: no #fragment, no tracking
    /// parameters, and for search pages only the query itself. Google rewrites
    /// a search's address as the page (and its AI Overview) loads, which used
    /// to leave several history entries for one search.
    static func historyKey(_ text: String) -> String {
        guard var parts = URLComponents(string: text), let rawHost = parts.host?.lowercased() else { return text }
        let host = rawHost.hasPrefix("www.") ? String(rawHost.dropFirst(4)) : rawHost
        parts.host = host; parts.fragment = nil; parts.scheme = parts.scheme?.lowercased()
        if parts.scheme == "http" { parts.scheme = "https" }
        if parts.path.hasSuffix("/") && parts.path.count > 1 { parts.path.removeLast() }
        let searchHost = host.hasPrefix("google.") || host == "bing.com" || host == "duckduckgo.com" || host.hasSuffix("search.yahoo.com") || host == "search.brave.com" || host == "ecosia.org" || host == "kagi.com"
        let isSearch = searchHost && (parts.path == "/search" || parts.path == "" || parts.path == "/")
        let keep: Set<String> = ["q", "p", "query", "tbm", "udm", "start", "first", "ia"]
        let tracking: Set<String> = ["fbclid", "gclid", "dclid", "msclkid", "mc_cid", "mc_eid", "igshid", "si", "ref_src", "_ga", "yclid"]
        var items = (parts.queryItems ?? []).filter { item in
            let name = item.name.lowercased()
            if isSearch { return keep.contains(name) }
            return !name.hasPrefix("utm_") && !tracking.contains(name)
        }
        items.sort { $0.name == $1.name ? ($0.value ?? "") < ($1.value ?? "") : $0.name < $1.name }
        parts.queryItems = items.isEmpty ? nil : items
        return parts.string ?? text
    }
    static func isSignInStep(_ text: String) -> Bool {
        guard let parts = URLComponents(string: text), let host = parts.host?.lowercased() else { return false }
        let hosts = ["accounts.google.com", "login.microsoftonline.com", "login.live.com", "appleid.apple.com", "account.apple.com", "idmsa.apple.com"]
        if hosts.contains(host) || host.hasPrefix("login.") || host.hasPrefix("auth.") || host.hasPrefix("sso.") || host.hasPrefix("signin.") { return true }
        let steps: Set<String> = ["login", "log-in", "log_in", "signin", "sign-in", "sign_in", "logout", "signout", "sign-out",
                                  "two_step_verification", "two-step-verification", "two_factor", "two-factor", "2fa", "mfa", "otp",
                                  "checkpoint", "oauth", "oauth2", "authorize", "sso", "saml", "challenge", "reauth",
                                  "password_reset", "reset_password", "password-reset", "reset-password", "forgot-password", "forgot_password"]
        let path = parts.path.lowercased().split(separator: "/").map(String.init)
        if path.contains(where: { steps.contains($0) || $0.hasSuffix(".login") || $0 == "login.php" }) { return true }
        let secrets: Set<String> = ["code", "token", "access_token", "id_token", "otp", "nonce", "encrypted_context", "samlresponse", "oauth_token", "ticket"]
        return parts.queryItems?.contains { secrets.contains($0.name.lowercased()) } ?? false
    }
    static func displayAddress(_ text: String) -> String {
        guard let parts = URLComponents(string: text), var host = parts.host, !host.isEmpty else { return text }
        if parts.scheme?.lowercased() == "derivative" { return text }
        if host.lowercased().hasPrefix("www.") { host = String(host.dropFirst(4)) }
        return host + (parts.port.map { ":\($0)" } ?? "")
    }
    static func internalURL(_ text: String) -> URL? {
        guard let url = URL(string: text),
              let scheme = url.scheme?.lowercased(), ["derivative", "chrome"].contains(scheme),
              let host = url.host?.lowercased(), !host.isEmpty,
              host.range(of: "^[a-z0-9-]+$", options: .regularExpression) != nil else { return nil }
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        parts?.scheme = "derivative"
        parts?.host = host
        return parts?.url
    }
    static func webURL(_ text: String) -> URL? {
        guard let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased() ?? ""), let host = url.host, !host.isEmpty else { return nil }
        return url
    }
    static func resolve(_ input: String, engine: String) -> URL? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        if let internalTarget = internalURL(value) { return internalTarget }
        if value.range(of: "^[A-Za-z][A-Za-z0-9+.-]*:", options: .regularExpression) != nil && !value.hasPrefix("localhost:") && value.range(of: "^[^/:]+\\.[^/:]+:[0-9]+", options: .regularExpression) == nil {
            return webURL(value)
        }
        if !value.contains(where: \.isWhitespace) && (value.contains(".") || value.hasPrefix("localhost")) {
            return webURL((value.hasPrefix("localhost") || value.hasPrefix("127.0.0.1") ? "http://" : "https://") + value)
        }
        var url = URLComponents(string: engine == "duckduckgo" ? "https://duckduckgo.com/" : "https://www.google.com/search")!
        url.queryItems = [URLQueryItem(name: "q", value: value)]
        return url.url
    }
}

/// The Private Space exists only while the app runs. Its tabs use an
/// in-memory browser profile and never reach history, archive, or disk.
let privateSpaceID = "private"
extension SavedBrowserState {
    /// What gets written to disk: everything except private browsing.
    var savable: SavedBrowserState {
        guard spaces.contains(where: { $0.id == privateSpaceID }) || tabs.contains(where: { $0.spaceId == privateSpaceID }) else { return self }
        var copy = self
        copy.spaces.removeAll { $0.id == privateSpaceID }
        copy.tabs.removeAll { $0.spaceId == privateSpaceID }
        copy.folders.removeAll { $0.spaceId == privateSpaceID }
        copy.favorites.removeAll { $0.spaceId == privateSpaceID }
        copy.closedTabs = closedTabs?.filter { $0.spaceId != privateSpaceID }
        copy.archive = archive?.filter { $0.spaceId != privateSpaceID }
        if let pair = split, pair.contains(where: { id in !copy.tabs.contains { $0.id == id } }) { copy.split = nil }
        if activeSpaceId == privateSpaceID {
            copy.activeSpaceId = copy.spaces.first?.id ?? "personal"
            copy.activeTabId = copy.tabs.filter { $0.spaceId == copy.activeSpaceId }.max(by: { $0.lastActive < $1.lastActive })?.id
        }
        return copy
    }
}
@MainActor final class BrowserStore: ObservableObject {
    @Published var state: SavedBrowserState
    var isPrivate: Bool { state.activeSpaceId == privateSpaceID }
    /// No saved state was found: a brand-new install (shows the welcome).
    private(set) var isFirstLaunch = false
    let file: URL
    private let writes = DispatchQueue(label: "app.derivative.native.metadata")
    private var pending: DispatchWorkItem?
    var active: BrowserTab? { state.tabs.first { $0.id == state.activeTabId } }
    var space: BrowserSpace { state.spaces.first { $0.id == state.activeSpaceId } ?? state.spaces[0] }
    var currentTabs: [BrowserTab] { state.tabs.filter { $0.spaceId == state.activeSpaceId } }
    var currentFavorites: [BrowserFavorite] { favorites(in: state.activeSpaceId) }
    func favorites(in space: String) -> [BrowserFavorite] { state.favorites.filter { $0.spaceId == space } }
    init(directory: URL) {
        file = directory.appendingPathComponent("native-state.json")
        if let data = try? Data(contentsOf: file), var saved = try? JSONDecoder().decode(SavedBrowserState.self, from: data), [1, 2].contains(saved.version) {
            if saved.favorites.contains(where: { $0.spaceId == nil }) {
                let backup = directory.appendingPathComponent("native-state-before-space-favorites.json")
                if !FileManager.default.fileExists(atPath: backup.path) { try? FileManager.default.copyItem(at: file, to: backup) }
            }
            if saved.updateLegacyDefaultFavorites() {
                let backup = directory.appendingPathComponent("native-state-before-default-favorites.json")
                if !FileManager.default.fileExists(atPath: backup.path) { try? FileManager.default.copyItem(at: file, to: backup) }
            }
            saved.sanitize()
            if !saved.preferences.restoreSession { saved.tabs = []; saved.activeTabId = nil; saved.closedTabs = nil; saved.split = nil }
            state = saved
        } else { state = SavedBrowserState(); state.sanitize(); isFirstLaunch = !FileManager.default.fileExists(atPath: file.path) }
    }
    func persist() {
        pending?.cancel()
        let snapshot = state.savable
        let file = file
        let work = DispatchWorkItem {
            do {
                let data = try JSONEncoder().encode(snapshot)
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: file, options: .atomic)
            }
            catch { NSLog("Derivative metadata: %@", error.localizedDescription) }
        }
        pending = work; writes.asyncAfter(deadline: .now()+0.2, execute: work)
    }
    func flush() {
        pending?.cancel()
        let snapshot = state.savable; let file = file
        writes.sync {
            do { try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true); try JSONEncoder().encode(snapshot).write(to: file, options: .atomic) }
            catch { NSLog("Derivative metadata: %@", error.localizedDescription) }
        }
    }
    func clearHistory() throws {
        pending?.cancel()
        state.history = []
        let snapshot = state.savable; let file = file
        // Serialize behind any in-flight write so an older snapshot cannot
        // restore history after this operation has completed.
        try writes.sync {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(snapshot).write(to: file, options: .atomic)
            for name in ["native-state-before-space-favorites.json", "native-state-before-default-favorites.json"] {
                let backup = file.deletingLastPathComponent().appendingPathComponent(name)
                guard FileManager.default.fileExists(atPath: backup.path) else { continue }
                guard var metadata = try JSONSerialization.jsonObject(with: Data(contentsOf: backup)) as? [String: Any] else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                metadata["history"] = []
                metadata["tabs"] = []
                metadata["activeTabId"] = NSNull()
                try JSONSerialization.data(withJSONObject: metadata).write(to: backup, options: .atomic)
            }
        }
    }
    /// Commit the complete import once. A failed write leaves both the published
    /// state and the existing on-disk state intact; source browsers are untouched.
    func importData(_ data: BrowserImportData, sourceName: String, spaceID: String) throws -> BrowserImportSummary {
        var next = state
        let summary = try next.addImportedData(data, sourceName: sourceName, spaceID: spaceID)
        let bytes = try JSONEncoder().encode(next)
        pending?.cancel()
        let destination = file
        try writes.sync {
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try bytes.write(to: destination, options: .atomic)
        }
        state = next
        return summary
    }
    @discardableResult func open(_ url: String, spaceId: String? = nil, favoriteId: String? = nil, select shouldSelect: Bool = true, id: String? = nil) -> String? {
        let space = spaceId ?? state.activeSpaceId
        // A blank page is allowed only for a window a site opened (it fills it in itself).
        guard SavedBrowserState.webURL(url) != nil || (id != nil && url == "about:blank"), state.spaces.contains(where: { $0.id == space }) else { return nil }
        let ownedFavorite = favoriteId.flatMap { id in state.favorites.contains { $0.id == id && $0.spaceId == space } ? id : nil }
        let tab = BrowserTab(id: id ?? UUID().uuidString, spaceId: space, url: url, title: URL(string: url)?.host ?? url, favoriteId: ownedFavorite, lastActive: Date().timeIntervalSince1970)
        state.tabs.append(tab)
        if shouldSelect { select(tab.id) } else { persist() }
        return tab.id
    }
    func select(_ id: String) {
        guard let index = state.tabs.firstIndex(where: { $0.id == id }) else { return }
        state.activeTabId = id; state.activeSpaceId = state.tabs[index].spaceId
        state.tabs[index].lastActive = Date().timeIntervalSince1970; persist()
    }
    func selectSpace(_ id: String) {
        guard state.spaces.contains(where: { $0.id == id }) else { return }
        state.activeSpaceId = id
        state.activeTabId = state.tabs.filter { $0.spaceId == id }.max(by: { $0.lastActive < $1.lastActive })?.id
        persist()
    }
    /// Forget one page from Derivative's history, so it stops showing up as a suggestion.
    func removeHistory(url: String) {
        let count = state.history.count
        let key = SavedBrowserState.historyKey(url)
        state.history.removeAll { SavedBrowserState.historyKey($0.url) == key }
        if state.history.count != count { persist() }
    }
    func remove(_ id: String) {
        guard let index = state.tabs.firstIndex(where: { $0.id == id }) else { return }
        state.tabs.remove(at: index)
        if state.activeTabId == id {
            let nearby = currentTabs
            state.activeTabId = nearby.max(by: { $0.lastActive < $1.lastActive })?.id
        }
        persist()
    }
    /// Move Today tabs unused for `hours` into the archive. Pinned tabs, folder
    /// tabs, favorites, the active tab, and the given live tabs stay.
    func archiveIdleTabs(olderThan hours: Int, now: Double = Date().timeIntervalSince1970, keep: Set<String> = []) -> [String] {
        guard hours > 0 else { return [] }
        let cutoff = now - Double(hours) * 3600
        // Timestamps before 2017 are placeholders from old saves or fixtures, not real use.
    let idle = state.tabs.filter { $0.spaceId != privateSpaceID && !$0.pinned && $0.folderId == nil && $0.favoriteId == nil && $0.id != state.activeTabId && !keep.contains($0.id) && $0.lastActive > 1_500_000_000 && $0.lastActive < cutoff }
        guard !idle.isEmpty else { return [] }
        var archive = state.archive ?? []
        for tab in idle {
            archive.removeAll { $0.url == tab.url && $0.spaceId == tab.spaceId }
            archive.insert(ArchivedTab(id: UUID().uuidString, spaceId: tab.spaceId, url: tab.url, title: tab.title, archivedAt: now), at: 0)
        }
        state.archive = Array(archive.prefix(500))
        let ids = Set(idle.map(\.id))
        state.tabs.removeAll { ids.contains($0.id) }
        persist()
        return Array(ids)
    }
    /// Reopen an archived tab in its Space and drop it from the archive.
    @discardableResult func restoreArchived(_ id: String) -> String? {
        guard let item = state.archive?.first(where: { $0.id == id }) else { return nil }
        state.archive?.removeAll { $0.id == id }
        let tab = open(item.url, spaceId: item.spaceId)
        if let tab, let index = state.tabs.firstIndex(where: { $0.id == tab }) { state.tabs[index].title = item.title }
        return tab
    }
    func update(_ id: String, title: String, url: String, loading: Bool, back: Bool, forward: Bool) {
        guard let index = state.tabs.firstIndex(where: { $0.id == id }) else { return }
        let validURL = SavedBrowserState.webURL(url) != nil
        let nextURL = validURL ? url : state.tabs[index].url
        let unchanged = state.tabs[index].title == title && state.tabs[index].loading == loading &&
            state.tabs[index].canBack == back && state.tabs[index].canForward == forward && state.tabs[index].url == nextURL
        if !unchanged {
            state.tabs[index].title = title; state.tabs[index].loading = loading
            state.tabs[index].canBack = back; state.tabs[index].canForward = forward
            state.tabs[index].url = nextURL
        }
        if !loading && validURL && state.tabs[index].spaceId != privateSpaceID && !SavedBrowserState.isSignInStep(url) {
            let key = SavedBrowserState.historyKey(url)
            let alreadyLatest = state.history.first?.url == url && state.history.first?.title == title
            if !alreadyLatest {
                state.history.removeAll { SavedBrowserState.historyKey($0.url) == key }
                state.history.insert(BrowserHistory(url: url, title: title, visitedAt: Date().timeIntervalSince1970), at: 0)
                if state.history.count > 2000 { state.history = Array(state.history.prefix(2000)) }
                persist()
            }
        }
    }
}
