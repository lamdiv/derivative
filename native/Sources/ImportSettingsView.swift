import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor final class BrowserImportModel: ObservableObject {
    @Published var sources: [BrowserImportSource] = []
    @Published var selectedID = ""
    @Published var bookmarks = true
    @Published var history = true
    @Published var spaceID = ""
    @Published var busy = false
    @Published var preview: BrowserImportData?
    @Published var message = ""
    @Published var failure = ""
    private var task: Task<Void, Never>?
    private var worker: Task<BrowserImportData, Error>?
    var source: BrowserImportSource? { sources.first { $0.id == selectedID } }
    func reset() { preview = nil; message = ""; failure = "" }
    func discover() async {
        guard sources.isEmpty else { return }
        let found = await Task.detached(priority: .userInitiated) { BrowserImporter.discover() }.value
        sources = found
        if selectedID.isEmpty { selectedID = found.first?.id ?? "" }
    }
    func chooseFile() {
        let panel = NSOpenPanel()
        panel.title = "Import bookmarks"; panel.message = "Choose a bookmarks HTML file exported from Safari, Arc, Chrome, Firefox, or another browser."
        panel.allowedContentTypes = [.html]; panel.allowsMultipleSelection = false; panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        select(BrowserImportSource(name: url.lastPathComponent, location: url, kind: .html))
    }
    /// macOS asks the person to open a protected browser folder once before an app may read it.
    func allowAccess(_ locked: BrowserImportSource) {
        let browser = locked.name.components(separatedBy: " · ").first ?? "Browser"
        let panel = NSOpenPanel()
        panel.title = "Allow access to \(browser)"
        panel.message = "macOS protects \(browser)'s data. Click Allow to let Derivative read its bookmarks and history. Passwords and cookies are never read."
        panel.prompt = "Allow"; panel.directoryURL = locked.location
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = false; panel.showsHiddenFiles = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let root = url.lastPathComponent == "Default" || url.lastPathComponent.hasPrefix("Profile ") ? url.deletingLastPathComponent() : url
        let found = BrowserImporter.profiles(in: root, browser: browser)
        guard !found.isEmpty else {
            if let single = try? BrowserImporter.profile(at: url) { sources.removeAll { $0.id == locked.id }; select(single) }
            else { failure = "No \(browser) profile was found there. Choose the folder macOS shows first." }
            return
        }
        reset()
        let index = sources.firstIndex { $0.id == locked.id } ?? sources.endIndex
        sources.removeAll { $0.id == locked.id }
        sources.insert(contentsOf: found, at: min(index, sources.count))
        selectedID = found[0].id
    }
    func chooseProfile() {
        let panel = NSOpenPanel()
        panel.title = "Choose a browser profile"; panel.message = "Choose the Default or Profile folder for a Chromium browser, or a Firefox profile containing places.sqlite."
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { select(try BrowserImporter.profile(at: url)) } catch { failure = error.localizedDescription }
    }
    func select(_ source: BrowserImportSource) {
        reset()
        sources.removeAll { $0.id == source.id }; sources.append(source); selectedID = source.id
    }
    func load() {
        guard !busy, let source else { return }
        if source.locked { allowAccess(source); return }
        reset(); busy = true
        let options = BrowserImportOptions(bookmarks: bookmarks, history: source.supportsHistory && history)
        let work = Task.detached(priority: .userInitiated) {
            let scoped = source.location.startAccessingSecurityScopedResource()
            defer { if scoped { source.location.stopAccessingSecurityScopedResource() } }
            return try BrowserImporter.load(source, options: options)
        }
        worker = work
        task = Task {
            defer { busy = false; worker = nil }
            do {
                let data = try await work.value
                guard !Task.isCancelled else { return }
                preview = data
                if data.bookmarks.isEmpty && data.history.isEmpty { message = "No supported bookmarks or history were found. Try a different profile or a bookmarks HTML export." }
            } catch is CancellationError { }
            catch { if !Task.isCancelled { failure = error.localizedDescription } }
        }
    }
    func cancel() { worker?.cancel(); task?.cancel() }
    func commit(to store: BrowserStore) {
        guard let preview, let source, !busy else { return }
        do {
            let summary = try store.importData(preview, sourceName: source.name, spaceID: spaceID)
            self.preview = nil; failure = ""
            message = "Imported \(summary.bookmarks) bookmarks and \(summary.history) history entries. \(summary.duplicates) existing bookmarks skipped."
        } catch { failure = error.localizedDescription }
    }
}

struct ImportSettingsView: View {
    @ObservedObject var model: BrowserModel
    @ObservedObject private var importer: BrowserImportModel
    init(model: BrowserModel) { self.model = model; self.importer = model.browserImport }
    private var canRead: Bool { importer.source != nil && (importer.bookmarks || (importer.source?.supportsHistory == true && importer.history)) }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Bring your internet with you").font(.system(size: 16, weight: .semibold))
                Text("Import bookmarks and browsing history from another browser on this Mac.").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 13) {
                Text("Import from").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                if !importer.sources.isEmpty {
                    Picker("Browser profile", selection: $importer.selectedID) {
                        ForEach(importer.sources) { source in Text(source.name).tag(source.id) }
                    }.controlSize(.small).accessibilityIdentifier("import-source")
                } else {
                    Text("Choose a bookmarks export or locate a browser profile.").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                if let locked = importer.source, locked.locked {
                    HStack(spacing: 10) {
                        Image(systemName: "lock.shield").foregroundStyle(model.accent)
                        Text("macOS keeps \(locked.name.components(separatedBy: " · ").first ?? "this browser")'s data private until you allow access once.")
                            .font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 6)
                        Button("Allow access…") { importer.allowAccess(locked) }.buttonStyle(.borderedProminent).controlSize(.small)
                            .accessibilityIdentifier("import-allow-access")
                    }
                }
                HStack(spacing: 10) {
                    Button("Choose bookmarks HTML…") { importer.chooseFile() }
                    Button("Choose profile folder…") { importer.chooseProfile() }
                }.buttonStyle(.bordered).controlSize(.small)
                Text("Chrome, Brave, Edge, Chromium, Arc, and Firefox profiles are found automatically; macOS may ask you to allow access once. For Safari, export bookmarks as HTML first (File → Export → Bookmarks).")
                    .font(.system(size: 10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.importCard(model)
            VStack(alignment: .leading, spacing: 13) {
                Toggle("Bookmarks", isOn: $importer.bookmarks).font(.system(size: 12))
                Text("Added as pinned tabs in folders. Nested folders keep their path in the folder name. Your Favorites grid stays as it is.")
                    .font(.system(size: 10)).foregroundStyle(.secondary)
                Toggle("Browsing history", isOn: $importer.history).font(.system(size: 12)).disabled(importer.source?.supportsHistory != true)
                Text("Keeps the 2,000 most recent pages across your existing and imported history. History appears in search across Spaces.")
                    .font(.system(size: 10)).foregroundStyle(.secondary)
                Divider().opacity(0.2)
                Picker("Destination Space", selection: $importer.spaceID) {
                    ForEach(model.store.state.spaces) { space in Text(space.name).tag(space.id) }
                }.controlSize(.small).disabled(model.passwordImport.busy || !model.passwordImport.conflicts.isEmpty)
            }.toggleStyle(.checkbox).importCard(model)
            if let preview = importer.preview {
                VStack(alignment: .leading, spacing: 10) {
                    Label("Ready to bring over", systemImage: "tray.and.arrow.down").font(.system(size: 12, weight: .semibold))
                    Text("\(preview.bookmarks.count) bookmarks · \(preview.history.count) history entries").font(.system(size: 12))
                    ForEach(Array(preview.bookmarks.prefix(3).enumerated()), id: \.offset) { _, bookmark in
                        Text(bookmark.title).font(.system(size: 11)).lineLimit(1).foregroundStyle(.secondary)
                    }
                    ForEach(preview.warnings, id: \.self) { warning in Text(warning).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                    if !preview.bookmarks.isEmpty || !preview.history.isEmpty {
                        Button(preview.unavailable.isEmpty ? "Import into Derivative" : "Import available data") { importer.commit(to: model.store) }
                            .buttonStyle(.borderedProminent).tint(model.accent).controlSize(.small).accessibilityIdentifier("import-confirm")
                    }
                    if !preview.unavailable.isEmpty {
                        Button("Try reading again") { importer.load() }.buttonStyle(.bordered).controlSize(.small)
                    }
                    Text("Existing tabs and favorites are kept. Duplicate bookmark URLs in the destination Space are skipped. Imported pages load when you open them.").font(.system(size: 10)).foregroundStyle(.secondary)
                }.importCard(model)
            }
            if !importer.message.isEmpty { Label(importer.message, systemImage: "checkmark.circle").font(.system(size: 11)).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("import-result") }
            if !importer.failure.isEmpty { Label(importer.failure, systemImage: "exclamationmark.triangle").font(.system(size: 11)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            if importer.preview == nil {
                HStack(spacing: 10) {
                    Button("Preview import") { importer.load() }.buttonStyle(.borderedProminent).tint(model.accent).controlSize(.small).disabled(!canRead || importer.busy).accessibilityIdentifier("import-preview")
                    if importer.busy { ProgressView().controlSize(.small); Text("Reading selected data…").font(.system(size: 11)).foregroundStyle(.secondary) }
                }
            }
            PasswordImportCard(model: model, destination: importer.spaceID)
            Text("Bookmark and history import stays on this Mac. Cookies, payment details, extensions, and sign-ins aren't imported. Derivative never changes the source browser's data.")
                .font(.system(size: 10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .disabled(importer.busy)
        .task { if importer.spaceID.isEmpty { importer.spaceID = model.store.state.activeSpaceId }; await importer.discover() }
        .onDisappear { importer.cancel() }
        .onChange(of: importer.selectedID) { _, _ in importer.reset() }
        .onChange(of: importer.bookmarks) { _, _ in importer.reset() }
        .onChange(of: importer.history) { _, _ in importer.reset() }
    }
}
private extension View {
    func importCard(_ model: BrowserModel) -> some View {
        self.padding(16).frame(maxWidth: .infinity, alignment: .leading).derivativeGlass(model, radius: 14, kind: .control)
    }
}
