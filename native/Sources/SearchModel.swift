import Foundation
import Combine

struct SearchPresentation {
    var query: String
    var results: [SearchSuggestion]
}

/// Text editing is immediate. Only the suggestion list is coalesced; matching
/// runs on a serial worker against an immutable snapshot of local browser data.
@MainActor final class SearchModel: ObservableObject {
    var query: String {
        didSet {
            guard query != oldValue else { return }
            if selected != 0 { selected = 0 }
            arrowChosen = false
            queryChanges.send(query)
            if let store { schedule(state: store.state) }
        }
    }
    let queryChanges = PassthroughSubject<String, Never>()
    @Published var selected = 0
    @Published private(set) var keyboardSelection = 0
    /// True once ↑/↓ picked a row since the last edit: only then does ⇧⌫ remove it.
    private(set) var arrowChosen = false
    @Published private(set) var presentation: SearchPresentation
    private weak var store: BrowserStore?
    private var observation: AnyCancellable?
    private var pending: DispatchWorkItem?
    private var generation = 0
    private static let matching = DispatchQueue(label: "app.derivative.search", qos: .userInteractive)

    init(query: String) {
        self.query = query
        presentation = SearchPresentation(query: query, results: [])
    }
    func bind(to store: BrowserStore) {
        guard self.store !== store else { return }
        self.store = store
        presentation = SearchPresentation(query: query, results: nativeSuggestions(query, state: store.state))
        observation = store.$state.dropFirst().sink { [weak self] state in self?.schedule(state: state) }
    }
    private func schedule(state: SavedBrowserState) {
        pending?.cancel()
        generation += 1
        let generation = generation, text = query
        let work = DispatchWorkItem { [weak self] in
            let results = nativeSuggestions(text, state: state)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == generation else { return }
                self.presentation = SearchPresentation(query: text, results: results)
            }
        }
        pending = work
        Self.matching.asyncAfter(deadline: .now() + .milliseconds(35), execute: work)
    }
    func suggestions(for store: BrowserStore) -> [SearchSuggestion] {
        nativeSuggestions(query, state: store.state)
    }
    @discardableResult func refreshNow(in store: BrowserStore) -> [SearchSuggestion] {
        pending?.cancel(); generation += 1
        let results = suggestions(for: store)
        presentation = SearchPresentation(query: query, results: results)
        return results
    }
    @discardableResult func moveSelection(_ step: Int, in store: BrowserStore) -> Bool {
        let count = refreshNow(in: store).count
        guard count > 0 else { return false }
        selected = (selected + step + count) % count
        keyboardSelection += 1; arrowChosen = true
        return true
    }
    deinit { pending?.cancel() }
}
