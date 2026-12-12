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
        // Only offer browsers that are installed: leftover data from an app the
        // person deleted (an old Chrome folder, say) would just be confusing.
        let found = await Task.detached(priority: .userInitiated) { BrowserImporter.discover() }.value
            .filter { Self.appURL(for: Self.browserName($0)) != nil }
        sources = found
        if selectedID.isEmpty { selectedID = found.first?.id ?? "" }
    }
    static let bundleIDs = ["Chrome": "com.google.Chrome", "Brave": "com.brave.Browser", "Edge": "com.microsoft.edgemac",
                            "Chromium": "org.chromium.Chromium", "Arc": "company.thebrowser.Browser", "Firefox": "org.mozilla.firefox", "Safari": "com.apple.Safari"]
    static func browserName(_ source: BrowserImportSource) -> String { source.kind == .html ? "Bookmarks file" : source.name.components(separatedBy: " · ").first ?? source.name }
    static func profileName(_ source: BrowserImportSource) -> String {
        if source.locked { return "Allow access" }
        if source.kind == .html { return source.location.lastPathComponent }
        return source.name.components(separatedBy: " · ").dropFirst().joined(separator: " · ")
    }
    static func appURL(for browser: String) -> URL? { bundleIDs[browser].flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) } }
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
    func chooseOther() {
        let panel = NSOpenPanel()
        panel.title = "Import from a file or profile"
        panel.message = "Choose a bookmarks HTML export, or a browser profile folder (Default, Profile 1, or a Firefox profile)."
        panel.canChooseDirectories = true; panel.canChooseFiles = true; panel.allowsMultipleSelection = false; panel.showsHiddenFiles = true
        panel.allowedContentTypes = [.html, .folder]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if url.hasDirectoryPath { do { select(try BrowserImporter.profile(at: url)) } catch { failure = error.localizedDescription } }
        else { select(BrowserImportSource(name: url.lastPathComponent, location: url, kind: .html)) }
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
    private var canRead: Bool { importer.source.map { !$0.locked } == true && (importer.bookmarks || (importer.source?.supportsHistory == true && importer.history)) }
    private var safariInstalled: Bool { BrowserImportModel.appURL(for: "Safari") != nil }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Bring your bookmarks and history over from another browser on this Mac.").font(.system(size: 13)).foregroundStyle(.secondary)
            }
            card("Choose a browser") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                    ForEach(importer.sources) { source in
                        tile(icon: BrowserImportModel.appURL(for: BrowserImportModel.browserName(source)).map { NSWorkspace.shared.icon(forFile: $0.path) },
                             symbol: source.kind == .html ? "doc.text" : "folder", title: BrowserImportModel.browserName(source),
                             detail: BrowserImportModel.profileName(source), locked: source.locked, selected: importer.selectedID == source.id) {
                            importer.selectedID = source.id
                        }
                    }
                    if safariInstalled {
                        tile(icon: BrowserImportModel.appURL(for: "Safari").map { NSWorkspace.shared.icon(forFile: $0.path) }, symbol: "safari", title: "Safari",
                             detail: "Choose an export", locked: false, selected: false) { importer.chooseFile() }
                            .help("In Safari, choose File → Export → Bookmarks, then pick that file here.")
                    }
                    tile(icon: nil, symbol: "folder", title: "Other", detail: "Export file or profile", locked: false, selected: false) { importer.chooseOther() }
                        .help("Choose a bookmarks HTML export, or a browser profile folder.")
                }.accessibilityIdentifier("import-source")
                if let locked = importer.source, locked.locked {
                    HStack(spacing: 10) {
                        Image(systemName: "lock.shield").font(.system(size: 14)).foregroundStyle(Color.primary)
                        Text("macOS keeps \(BrowserImportModel.browserName(locked))'s data private until you allow access once.")
                            .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 6)
                        Button("Allow access…") { importer.allowAccess(locked) }.buttonStyle(.borderedProminent).tint(Color(nsColor: .systemGray)).controlSize(.small)
                            .accessibilityIdentifier("import-allow-access")
                    }.padding(10).background(model.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                }
            }
            card("What to bring") {
                row("bookmark", "Bookmarks", hint: "Added as pinned tabs in folders. Your Favorites stay as they are.") {
                    Toggle("Bookmarks", isOn: $importer.bookmarks).labelsHidden().toggleStyle(.switch).controlSize(.small).tint(Color(nsColor: .systemGray))
                }
                row("clock.arrow.circlepath", "Browsing history", hint: "The 2,000 most recent pages, searchable from ⌘T.") {
                    Toggle("Browsing history", isOn: $importer.history).labelsHidden().toggleStyle(.switch).controlSize(.small).tint(Color(nsColor: .systemGray))
                        .disabled(importer.source?.supportsHistory != true)
                }
                row("square.stack", "Add to Space", hint: "Where the bookmarks land.") {
                    Picker("Destination Space", selection: $importer.spaceID) {
                        ForEach(model.store.state.spaces.filter { $0.id != privateSpaceID }) { space in Text(space.name).tag(space.id) }
                    }.labelsHidden().fixedSize().controlSize(.small).disabled(model.passwordImport.busy || !model.passwordImport.conflicts.isEmpty)
                }
                if importer.preview == nil {
                    HStack(spacing: 10) {
                        if importer.busy { ProgressView().controlSize(.small); Text("Reading…").font(.system(size: 11)).foregroundStyle(.secondary) }
                        Spacer()
                        Button("Preview import") { importer.load() }.buttonStyle(.borderedProminent).tint(Color(nsColor: .systemGray)).controlSize(.regular)
                            .disabled(!canRead || importer.busy).accessibilityIdentifier("import-preview")
                    }.padding(.top, 2)
                }
            }
            if let preview = importer.preview {
                card("Ready to bring over") {
                    Text("\(preview.bookmarks.count) bookmarks · \(preview.history.count) history entries").font(.system(size: 13, weight: .medium))
                    ForEach(Array(preview.bookmarks.prefix(3).enumerated()), id: \.offset) { _, bookmark in
                        Label(bookmark.title, systemImage: "bookmark").font(.system(size: 11)).lineLimit(1).foregroundStyle(.secondary)
                    }
                    ForEach(preview.warnings, id: \.self) { warning in Text(warning).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                    Text("Existing tabs and favorites are kept, and duplicates are skipped. Imported pages load when you open them.").font(.system(size: 10)).foregroundStyle(.secondary)
                    HStack {
                        if !preview.unavailable.isEmpty { Button("Try reading again") { importer.load() }.buttonStyle(.bordered).controlSize(.small) }
                        Spacer()
                        Button("Cancel") { importer.reset() }.buttonStyle(.bordered).controlSize(.regular)
                        if !preview.bookmarks.isEmpty || !preview.history.isEmpty {
                            Button(preview.unavailable.isEmpty ? "Import" : "Import available data") { importer.commit(to: model.store) }
                                .buttonStyle(.borderedProminent).tint(Color(nsColor: .systemGray)).controlSize(.regular).accessibilityIdentifier("import-confirm")
                        }
                    }
                }
            }
            if !importer.message.isEmpty { Label(importer.message, systemImage: "checkmark.circle.fill").font(.system(size: 11)).foregroundStyle(Color.primary).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("import-result") }
            if !importer.failure.isEmpty { Label(importer.failure, systemImage: "exclamationmark.triangle").font(.system(size: 11)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            PasswordImportCard(model: model, destination: importer.spaceID)
            Label("Everything stays on this Mac. Cookies, payment details and extensions aren't imported, and the other browser's data is never changed.", systemImage: "lock")
                .font(.system(size: 10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .disabled(importer.busy)
        .task { if importer.spaceID.isEmpty || importer.spaceID == privateSpaceID { importer.spaceID = model.store.state.spaces.first { $0.id != privateSpaceID }?.id ?? "personal" }; await importer.discover() }
        .onDisappear { importer.cancel() }
        .onChange(of: importer.selectedID) { _, _ in importer.reset() }
        .onChange(of: importer.bookmarks) { _, _ in importer.reset() }
        .onChange(of: importer.history) { _, _ in importer.reset() }
    }
    private func card<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).padding(.leading, 4)
            VStack(alignment: .leading, spacing: 16) { content() }
                .padding(.horizontal, 18).padding(.vertical, 16).frame(maxWidth: .infinity, alignment: .leading)
                .background(model.ink.opacity(model.dark ? 0.04 : 0.03), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(model.ink.opacity(0.10), lineWidth: 1))
        }
    }
    private func row<Control: View>(_ icon: String, _ title: String, hint: String, @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 14)).foregroundStyle(.secondary).frame(width: 22)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 13))
                Text(hint).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 10)
            control()
        }
    }
    private func tile(icon: NSImage?, symbol: String, title: String, detail: String, locked: Bool, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { tileBody(icon: icon, symbol: symbol, title: title, detail: detail, locked: locked, selected: selected) }
            .buttonStyle(.plain).accessibilityLabel("\(title), \(detail)")
    }
    private func tileBody(icon: NSImage?, symbol: String, title: String, detail: String, locked: Bool, selected: Bool) -> some View {
        HStack(spacing: 10) {
            ZStack(alignment: .bottomTrailing) {
                if let icon { Image(nsImage: icon).resizable().frame(width: 30, height: 30) }
                else { Image(systemName: symbol).font(.system(size: 16)).foregroundStyle(.secondary).frame(width: 30, height: 30) }
                if locked { Image(systemName: "lock.fill").font(.system(size: 8, weight: .bold)).foregroundStyle(.white).padding(3).background(Circle().fill(Color.primary)).offset(x: 4, y: 4) }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Text(detail).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.primary) }
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(selected ? model.ink.opacity(0.10) : model.ink.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(selected ? Color.primary.opacity(0.8) : .clear, lineWidth: 1.5))
        .contentShape(RoundedRectangle(cornerRadius: 12))
    }
}
private extension View {
    func importCard(_ model: BrowserModel) -> some View {
        self.padding(16).frame(maxWidth: .infinity, alignment: .leading).derivativeGlass(model, radius: 14, kind: .control)
    }
}
