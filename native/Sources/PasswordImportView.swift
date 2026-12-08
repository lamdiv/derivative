import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct PasswordImportEntry: Decodable, Identifiable {
    var id: Int
    var url: String
    var username: String
    var status: String
    var conflict: Bool { status == "CONFLICT_PROFILE" || status == "CONFLICT_ACCOUNT" }
}
struct PasswordImportResult: Decodable {
    var status: String
    var numberImported: Int
    var displayedEntries: [PasswordImportEntry]
}
@MainActor final class PasswordImportModel: ObservableObject {
    @Published var busy = false
    @Published var result: PasswordImportResult?
    @Published var selected = Set<Int>()
    @Published var failure = ""
    @Published var fileName = ""
    @Published var spaceName = ""
    private var spaceID = "", token = ""
    private var scopedFile: URL?
    var conflicts: [PasswordImportEntry] {
        guard let result, result.status == "CONFLICTS" else { return [] }
        return result.displayedEntries.filter { $0.conflict || $0.status == "VALID" }
    }
    func choose(space: BrowserSpace) {
        guard !busy && conflicts.isEmpty else { return }
        let panel = NSOpenPanel()
        panel.title = "Bring your passwords"; panel.message = "Choose the password CSV exported from your previous browser. Passwords will be imported into " + space.name + "."
        panel.allowedContentTypes = [.commaSeparatedText]; panel.allowsMultipleSelection = false; panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let file = panel.url else { return }
        begin(file: file, space: space)
    }
    func begin(file: URL, space: BrowserSpace) {
        guard !busy && conflicts.isEmpty else { return }
        failure = ""; result = nil; selected = []; spaceID = space.id; spaceName = space.name; fileName = file.lastPathComponent
        if file.startAccessingSecurityScopedResource() { scopedFile = file }
        token = UUID().uuidString; busy = true
        let submitted = space.id.withCString { id in space.name.withCString { name in file.path.withCString { path in token.withCString { token in
            DerivativeImportPasswords(id, name, path, token)
        } } } }
        if !submitted { finishWithError("Couldn't start password import. Finish any import already open for this Space and try again.") }
    }
    func resolve(replacing ids: Set<Int>) {
        guard !busy, !conflicts.isEmpty, ids.isSubset(of: Set(conflicts.map(\.id))),
              let bytes = try? JSONEncoder().encode(ids.sorted()), let json = String(data: bytes, encoding: .utf8) else { return }
        failure = ""; token = UUID().uuidString; busy = true
        let submitted = spaceID.withCString { space in json.withCString { ids in token.withCString { token in DerivativeContinuePasswordImport(space, ids, token) } } }
        if !submitted { finishWithError("Couldn't finish this import. Open Password Manager for this Space to check its state before retrying.") }
    }
    func receive(token: String, json: String) {
        guard token == self.token else { return }
        busy = false; scopedFile?.stopAccessingSecurityScopedResource(); scopedFile = nil
        guard let data = json.data(using: .utf8), let value = try? JSONDecoder().decode(PasswordImportResult.self, from: data) else {
            finishWithError("Couldn't read the password import result. Please check Password Manager before retrying."); return
        }
        result = value; selected = []
        switch value.status {
        case "SUCCESS", "CONFLICTS": failure = ""
        case "BAD_FORMAT": failure = "This CSV doesn't have the expected password columns. Export a fresh password CSV from your previous browser and try again."
        case "IO_ERROR": failure = "The password file couldn't be read. Choose the exported CSV again."
        case "MAX_FILE_SIZE", "NUM_PASSWORDS_EXCEEDED": failure = "This password export is too large to import at once. Split it into smaller CSV files and try again."
        case "IMPORT_ALREADY_ACTIVE": failure = "Another password import is already open for this Space. Finish it before starting another."
        case "DISMISSED": failure = "The import was cancelled."
        default: failure = "Password import didn't finish. Open Password Manager to check whether any entries were added before retrying."
        }
    }
    private func finishWithError(_ message: String) {
        busy = false; scopedFile?.stopAccessingSecurityScopedResource(); scopedFile = nil; failure = message
    }
}

struct PasswordImportCard: View {
    @ObservedObject var model: BrowserModel
    @ObservedObject private var importer: PasswordImportModel
    let destination: String
    init(model: BrowserModel, destination: String) { self.model = model; self.importer = model.passwordImport; self.destination = destination }
    private var space: BrowserSpace { model.store.state.spaces.first { $0.id == destination } ?? model.store.space }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "key").font(.system(size: 18)).foregroundStyle(model.accent).frame(width: 34, height: 34).background(model.wash, in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 4) {
                    Text("Your passwords, at home").font(.system(size: 13, weight: .semibold))
                    Text("Import a password CSV into " + space.name + ".").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            Text("Export passwords from your old browser, then choose that CSV here. Your passwords stay in encrypted local storage, separate for each Space.")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if importer.busy {
                HStack(spacing: 9) { ProgressView().controlSize(.small); Text("Bringing passwords into " + importer.spaceName + "…").font(.system(size: 11)) }.accessibilityIdentifier("password-import-progress")
            }
            if let result = importer.result, result.status == "SUCCESS" {
                Label("Imported \(result.numberImported) passwords into \(importer.spaceName).", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 12, weight: .medium)).accessibilityIdentifier("password-import-result")
                if !result.displayedEntries.isEmpty {
                    Text("\(result.displayedEntries.count) entries weren't imported. Existing passwords were kept unless you chose to replace them.").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            if !importer.conflicts.isEmpty {
                Text("Some passwords are already saved in " + importer.spaceName + ".").font(.system(size: 12, weight: .medium))
                Text("Select only the saved passwords you want to replace. The others will be kept.").font(.system(size: 11)).foregroundStyle(.secondary)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(importer.conflicts) { entry in
                            Toggle(isOn: Binding(get: { importer.selected.contains(entry.id) }, set: { if $0 { importer.selected.insert(entry.id) } else { importer.selected.remove(entry.id) } })) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(entry.url.isEmpty ? "Unrecognized website" : SavedBrowserState.displayAddress(entry.url)).font(.system(size: 11, weight: .medium)).lineLimit(1)
                                    Text(entry.username.isEmpty ? "No username" : entry.username).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }.toggleStyle(.checkbox)
                        }
                    }.padding(6)
                }.frame(maxHeight: 180)
                HStack(spacing: 9) {
                    Button("Keep existing passwords") { importer.resolve(replacing: []) }.buttonStyle(.bordered)
                    Button("Replace selected") { importer.resolve(replacing: importer.selected) }.buttonStyle(.borderedProminent).tint(model.accent).disabled(importer.selected.isEmpty)
                }.controlSize(.small).disabled(importer.busy)
            }
            if !importer.failure.isEmpty { Label(importer.failure, systemImage: "exclamationmark.triangle").font(.system(size: 11)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            if importer.conflicts.isEmpty {
                Button("Choose password CSV…") { importer.choose(space: space) }
                    .buttonStyle(.borderedProminent).tint(model.accent).controlSize(.small).disabled(importer.busy).accessibilityIdentifier("choose-password-csv")
            }
            Text("Exported CSV files contain readable passwords. Remove the file after checking the import. Passkeys aren't included.")
                .font(.system(size: 10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading).derivativeGlass(model, radius: 14, kind: .control)
    }
}
@_cdecl("DerivativePasswordImportResult") @MainActor func passwordImportResult(_ token: UnsafePointer<CChar>, _ json: UnsafePointer<CChar>) {
    currentController?.model.passwordImport.receive(token: String(cString: token), json: String(cString: json))
}
