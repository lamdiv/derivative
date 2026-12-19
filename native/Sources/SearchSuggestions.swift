import Foundation

struct SearchSuggestion: Identifiable {
    var id: String, title: String, detail: String, url: String, kind: String
    var loadsIcon = true
}
/// Actions ⌘T can run. Matched by title or by any alias.
let browserCommands: [(id: String, title: String, aliases: [String])] = [
    ("command.newSpace", "New Space", ["create space", "add space"]),
    ("private.open", "New private tab", ["private", "incognito"]),
    ("command.darkMode", "Toggle dark mode", ["dark", "light", "theme", "appearance"]),
    ("copy", "Copy URL", ["copy link", "share"]),
    ("reopen", "Reopen closed tab", ["undo close", "restore tab"]),
    ("command.pin", "Pin or unpin tab", ["pin"]),
    ("command.find", "Find in page", ["search page"]),
    ("command.reload", "Reload page", ["refresh"]),
    ("command.downloads", "Show downloads", ["downloads"]),
    ("command.archive", "Show archived tabs", ["archive", "archived"]),
    ("tabs.clear", "Clear Today tabs", ["close tabs", "clean up"]),
    ("split.close", "Separate split view", ["unsplit", "close split"]),
    ("welcome", "Show welcome tour", ["welcome", "tour", "onboarding", "getting started"]),
    ("sidebar.toggle", "Toggle sidebar", ["hide sidebar", "show sidebar"]),
    ("passwords", "Open passwords", ["password", "keychain"]),
    ("settings", "Open settings", ["preferences", "settings"]),
]
/// True when the page's site (without "www.") starts with the typed text.
private func siteStarts(_ url: String, _ needle: String) -> Bool {
    guard !needle.isEmpty, var host = URL(string: url)?.host?.lowercased() else { return false }
    if host.hasPrefix("www.") { host.removeFirst(4) }
    return host.hasPrefix(needle)
}
func nativeSuggestions(_ query: String, state: SavedBrowserState) -> [SearchSuggestion] {
    var q = query.trimmingCharacters(in: .whitespacesAndNewlines)
    // "archive …" lists archived tabs, newest first, filtered by the rest.
    if q.lowercased() == "archive" || q.lowercased().hasPrefix("archive ") {
        let rest = q.dropFirst(7).trimmingCharacters(in: .whitespaces)
        let items = (state.archive ?? []).filter { rest.isEmpty || $0.title.localizedCaseInsensitiveContains(rest) || $0.url.localizedCaseInsensitiveContains(rest) }
        if !items.isEmpty || !rest.isEmpty {
            let names = Dictionary(uniqueKeysWithValues: state.spaces.map { ($0.id, $0.name) })
            return items.prefix(30).map { SearchSuggestion(id: $0.id, title: $0.title, detail: "Archived · \(names[$0.spaceId] ?? "") · \($0.url)", url: $0.url, kind: "archive") }
        }
        q = String(q)
    }
    func matches(_ title: String, _ url: String) -> Bool {
        q.isEmpty || title.localizedCaseInsensitiveContains(q) || url.localizedCaseInsensitiveContains(q)
    }
    var results = state.tabs.filter { $0.spaceId == state.activeSpaceId }.filter { matches($0.title, $0.url) }.sorted { $0.lastActive > $1.lastActive }.prefix(5).map { SearchSuggestion(id: $0.id, title: $0.title, detail: ($0.id == state.activeTabId ? "Current tab" : "Switch to tab")+" · "+$0.url, url: $0.url, kind: "tab", loadsIcon: $0.lastActive > 0) }
    var urls = Set(results.map { SavedBrowserState.historyKey($0.url) })
    if state.tabs.contains(where: { $0.id == state.activeTabId }) || !q.isEmpty {
        var historyCount = 0
        for item in state.history {
            // A page visited several times is one suggestion.
            let key = SavedBrowserState.historyKey(item.url)
            guard !urls.contains(key), matches(item.title, item.url), !SavedBrowserState.isSignInStep(item.url) else { continue }
            urls.insert(key)
            results.append(SearchSuggestion(id: "history:"+item.url, title: item.title, detail: "History · "+item.url, url: item.url, kind: "history"))
            historyCount += 1
            if historyCount == 4 { break }
        }
    }
    if !q.isEmpty, let url = SavedBrowserState.resolve(q, engine: state.preferences.searchEngine) {
        let isInternal = url.scheme?.lowercased() == "derivative"
        let web = isInternal || (!q.contains(where: \.isWhitespace) && (q.contains(".") || q.hasPrefix("http") || q.hasPrefix("localhost")))
        var typedAddress = false
        if web, let known = results.firstIndex(where: { $0.url == url.absoluteString }) {
            // The typed address is already an open tab or a past page: that row goes first,
            // so Enter opens it instead of searching for the address.
            results.insert(results.remove(at: known), at: 0); typedAddress = true
        } else if web {
            let title = isInternal ? url.absoluteString : (url.host ?? q)
            let detail = (isInternal ? "Open browser page · " : "Open website · ") + url.absoluteString
            results.insert(SearchSuggestion(id: "url", title: title, detail: detail, url: url.absoluteString, kind: "url", loadsIcon: !isInternal), at: 0)
        }
        var commands: [SearchSuggestion] = []
        for command in browserCommands where command.title.localizedCaseInsensitiveContains(q) || command.aliases.contains(where: { $0.localizedCaseInsensitiveContains(q) || (q.count >= 4 && q.localizedCaseInsensitiveContains($0)) }) {
            commands.append(SearchSuggestion(id: command.id, title: command.title, detail: "Command", url: "", kind: "command"))
        }
        // A command whose title or an alias starts with the query wins the top spot ("dark" → Toggle dark mode).
        let commandFirst = q.count >= 2 && commands.first.map { first in
            first.title.lowercased().hasPrefix(q.lowercased()) ||
            browserCommands.first(where: { $0.id == first.id })?.aliases.contains(where: { $0.hasPrefix(q.lowercased()) }) == true
        } ?? false
        if commandFirst { results.insert(contentsOf: commands.prefix(3), at: 0) }
        else { results.append(contentsOf: commands.prefix(2)) }
        var archived = 0
        for item in state.archive ?? [] where !results.contains(where: { $0.url == item.url }) && (item.title.localizedCaseInsensitiveContains(q) || item.url.localizedCaseInsensitiveContains(q)) {
            results.append(SearchSuggestion(id: item.id, title: item.title, detail: "Archived · " + item.url, url: item.url, kind: "archive"))
            archived += 1; if archived == 2 { break }
        }
        var search = URLComponents(string: state.preferences.searchEngine == "duckduckgo" ? "https://duckduckgo.com/" : "https://www.google.com/search")!
        search.queryItems = [URLQueryItem(name: "q", value: q)]
        let searchRow = SearchSuggestion(id: "search", title: "Search for “\(q)”", detail: state.preferences.searchEngine == "google" ? "Google Search" : "DuckDuckGo", url: search.url!.absoluteString, kind: "search")
        // Enter should search for what was typed, as in Arc and Chrome: the search
        // row comes right after a typed address or a matching command. A tab or
        // page whose site starts with the text ("yout" → youtube.com) goes first.
        var lead = typedAddress ? 1 : results.prefix(while: { $0.kind == "url" || ($0.kind == "command" && commandFirst) }).count
        let needle = q.lowercased()
        if lead == 0, !needle.contains(where: \.isWhitespace),
           let site = results.firstIndex(where: { ["tab", "history"].contains($0.kind) && siteStarts($0.url, needle) }) {
            results.insert(results.remove(at: site), at: 0); lead = 1
        }
        results.insert(searchRow, at: lead)
    }
    return Array(results.prefix(8))
}
