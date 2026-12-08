import Foundation

struct SearchSuggestion: Identifiable {
    var id: String, title: String, detail: String, url: String, kind: String
    var loadsIcon = true
}
func nativeSuggestions(_ query: String, state: SavedBrowserState) -> [SearchSuggestion] {
    let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
    func matches(_ title: String, _ url: String) -> Bool {
        q.isEmpty || title.localizedCaseInsensitiveContains(q) || url.localizedCaseInsensitiveContains(q)
    }
    var results = state.tabs.filter { $0.spaceId == state.activeSpaceId }.filter { matches($0.title, $0.url) }.sorted { $0.lastActive > $1.lastActive }.prefix(5).map { SearchSuggestion(id: $0.id, title: $0.title, detail: ($0.id == state.activeTabId ? "Current tab" : "Switch to tab")+" · "+$0.url, url: $0.url, kind: "tab", loadsIcon: $0.lastActive > 0) }
    let urls = Set(results.map(\.url))
    if state.tabs.contains(where: { $0.id == state.activeTabId }) || !q.isEmpty {
        var historyCount = 0
        for item in state.history {
            guard !urls.contains(item.url), matches(item.title, item.url) else { continue }
            results.append(SearchSuggestion(id: "history:"+item.url, title: item.title, detail: "History · "+item.url, url: item.url, kind: "history"))
            historyCount += 1
            if historyCount == 4 { break }
        }
    }
    if !q.isEmpty, let url = SavedBrowserState.resolve(q, engine: state.preferences.searchEngine) {
        let isInternal = url.scheme?.lowercased() == "derivative"
        let web = isInternal || (!q.contains(where: \.isWhitespace) && (q.contains(".") || q.hasPrefix("http") || q.hasPrefix("localhost")))
        if web && !results.contains(where: { $0.url == url.absoluteString }) {
            let title = isInternal ? url.absoluteString : (url.host ?? q)
            let detail = (isInternal ? "Open browser page · " : "Open website · ") + url.absoluteString
            results.insert(SearchSuggestion(id: "url", title: title, detail: detail, url: url.absoluteString, kind: "url", loadsIcon: !isInternal), at: 0)
        }
        for (id, title) in [("sidebar.toggle", "Toggle sidebar"), ("settings", "Open settings")] where title.localizedCaseInsensitiveContains(q) { results.append(SearchSuggestion(id: id, title: title, detail: "Command", url: "", kind: "command")) }
        var search = URLComponents(string: state.preferences.searchEngine == "duckduckgo" ? "https://duckduckgo.com/" : "https://www.google.com/search")!
        search.queryItems = [URLQueryItem(name: "q", value: q)]
        results.append(SearchSuggestion(id: "search", title: "Search for “\(q)”", detail: state.preferences.searchEngine == "google" ? "Google Search" : "DuckDuckGo", url: search.url!.absoluteString, kind: "search"))
    }
    return Array(results.prefix(8))
}
