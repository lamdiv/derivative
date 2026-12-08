import AppKit
import Combine
import Foundation

@main struct SearchTests {
    @MainActor static func main() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("derivative-search-test-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = BrowserStore(directory: directory)
        store.state.tabs = [BrowserTab(id: "one", spaceId: store.state.activeSpaceId, url: "https://example.com", title: "Example", pinned: false, lastActive: 1)]
        store.state.activeTabId = "one"
        store.state.history = (0..<2000).map { BrowserHistory(url: "https://example.com/\($0)", title: "History entry \($0)", visitedAt: Double($0)) }
        let search = SearchModel(query: "")
        search.bind(to: store)
        var publications = 0
        let observation = search.objectWillChange.sink { publications += 1 }
        let start = Date()
        for i in 0..<200 { search.query = "nothing matches \(i)" }
        assert(publications == 0, "Typing must not synchronously rebuild SwiftUI results")
        print("200 immediate query edits with 2,000 history entries: \(Date().timeIntervalSince(start) * 1000) ms")
        try await Task.sleep(nanoseconds: 300_000_000)
        assert(search.presentation.query == "nothing matches 199", "Discard older asynchronous results")
        assert(publications == 1, "Coalesce a rapid burst into one result publication")
        search.query = "example.com"
        assert(search.suggestions(for: store).contains { $0.id == "one" }, "Enter sees current text before the worker finishes")
        _ = search.refreshNow(in: store)
        store.state.tabs[0].title = "Renamed Example"
        try await Task.sleep(nanoseconds: 300_000_000)
        assert(search.presentation.results.first { $0.id == "one" }?.title == "Renamed Example", "Refresh renamed tabs without needing a count change")
        search.query = "unrelated new query"
        store.state.preferences.searchEngine = "duckduckgo"
        try await Task.sleep(nanoseconds: 300_000_000)
        assert(search.presentation.results.last?.detail == "DuckDuckGo", "Use the latest engine and query snapshot")
        let keyboardSelection = search.keyboardSelection
        search.selected = 1
        assert(search.keyboardSelection == keyboardSelection, "Pointer selection must not scroll the list under the pointer")
        assert(search.moveSelection(1, in: store))
        assert(search.keyboardSelection == keyboardSelection + 1, "Arrow navigation scrolls the selected result")
        let field = NSTextField()
        field.stringValue = "instant native text"
        let native = NativeSearchField(model: search, ink: .labelColor, submit: {}, dismiss: {})
        native.makeCoordinator().controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        assert(search.query == field.stringValue, "Native editing updates the query immediately")
        withExtendedLifetime(observation) {}
        print("PASS: immediate native editing, coalesced matching, stale-result rejection, current-text confirmation, and same-count tab updates.")
    }
}
