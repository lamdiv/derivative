import Foundation
import SQLite3

struct ImportBookmark: Equatable {
    var title: String
    var url: String
    var folders: [String] = []
}
struct BrowserImportData {
    var bookmarks: [ImportBookmark] = []
    var history: [BrowserHistory] = []
    var warnings: [String] = []
    var unavailable: [String] = []
}
struct BrowserImportOptions {
    var bookmarks = true
    var history = true
}
struct BrowserImportSource: Identifiable, Equatable {
    enum Kind { case chromium, firefox, html }
    var name: String
    var location: URL
    var kind: Kind
    /// macOS protects some browsers' data; the person must open the folder once to allow reading it.
    var locked = false
    var id: String { location.path }
    var supportsHistory: Bool { kind != .html }
}
enum BrowserImportError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case let .message(message) = self { return message }; return nil }
}

/// Only selected bookmark/history files are opened. Never reads Login Data,
/// Cookies, session tokens, Keychain items, or a browser's encryption keys.
enum BrowserImporter {
    static let bookmarkLimit = 5000
    static let historyLimit = 2000
    static let fileLimit = 32 * 1024 * 1024

    static func discover(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [BrowserImportSource] {
        let support = home.appendingPathComponent("Library/Application Support")
        let roots = [("Chrome", "Google/Chrome"), ("Brave", "BraveSoftware/Brave-Browser"),
                     ("Edge", "Microsoft Edge"), ("Chromium", "Chromium"), ("Arc", "Arc/User Data")]
        var found: [BrowserImportSource] = []
        for (browser, relative) in roots {
            let root = support.appendingPathComponent(relative)
            let children: [URL]
            do { children = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) }
            catch {
                // The folder exists but macOS's app-data protection hides it until the person allows access.
                let code = (error as NSError).code, underlying = ((error as NSError).userInfo[NSUnderlyingErrorKey] as? NSError)?.code
                if code == NSFileReadNoPermissionError || underlying == Int(EPERM) || underlying == Int(EACCES) {
                    found.append(BrowserImportSource(name: browser + " · allow access", location: root, kind: .chromium, locked: true))
                }
                continue
            }
            for child in children.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
                where child.lastPathComponent == "Default" || child.lastPathComponent.hasPrefix("Profile ") {
                if isFile(child.appendingPathComponent("Bookmarks")) || isFile(child.appendingPathComponent("History")) {
                    found.append(BrowserImportSource(name: browser + " · " + child.lastPathComponent, location: child, kind: .chromium))
                }
            }
        }
        let firefox = support.appendingPathComponent("Firefox/Profiles")
        for child in ((try? FileManager.default.contentsOfDirectory(at: firefox, includingPropertiesForKeys: nil)) ?? []).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            if isFile(child.appendingPathComponent("places.sqlite")) {
                found.append(BrowserImportSource(name: "Firefox · " + child.lastPathComponent, location: child, kind: .firefox))
            }
        }
        return found
    }
    /// Profiles inside one browser's data folder (after access was allowed).
    static func profiles(in root: URL, browser: String) -> [BrowserImportSource] {
        let children = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return children.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
            .filter { ($0.lastPathComponent == "Default" || $0.lastPathComponent.hasPrefix("Profile ")) && (isFile($0.appendingPathComponent("Bookmarks")) || isFile($0.appendingPathComponent("History"))) }
            .map { BrowserImportSource(name: browser + " · " + $0.lastPathComponent, location: $0, kind: .chromium) }
    }
    static func profile(at location: URL) throws -> BrowserImportSource {
        if isFile(location.appendingPathComponent("places.sqlite")) {
            return BrowserImportSource(name: "Firefox · " + location.lastPathComponent, location: location, kind: .firefox)
        }
        if isFile(location.appendingPathComponent("Bookmarks")) || isFile(location.appendingPathComponent("History")) {
            return BrowserImportSource(name: "Browser · " + location.lastPathComponent, location: location, kind: .chromium)
        }
        throw BrowserImportError.message("Choose a browser profile folder containing Bookmarks, History, or places.sqlite. You can also import an exported bookmarks HTML file.")
    }
    static func isFile(_ url: URL) -> Bool {
        var directory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &directory) && !directory.boolValue
    }
    static func read(_ url: URL) throws -> Data {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard (attributes[.size] as? NSNumber)?.intValue ?? Int.max <= fileLimit else {
            throw BrowserImportError.message("This bookmark file is too large. Export a smaller collection (up to 32 MB) and try again.")
        }
        return try Data(contentsOf: url)
    }
    static func load(_ source: BrowserImportSource, options: BrowserImportOptions) throws -> BrowserImportData {
        try Task.checkCancellation()
        guard options.bookmarks || options.history else { throw BrowserImportError.message("Choose at least one type of data to import.") }
        var result = BrowserImportData()
        var failures: [String] = []
        func attempt(_ category: String, _ read: () throws -> Void) throws {
            do { try read() }
            catch is CancellationError { throw CancellationError() }
            catch {
                result.unavailable.append(category)
                failures.append(category + ": " + error.localizedDescription)
            }
        }
        if source.kind == .html {
            guard options.bookmarks else { throw BrowserImportError.message("HTML exports contain bookmarks only.") }
            result.bookmarks = try htmlBookmarks(read(source.location))
        } else if source.kind == .firefox {
            let database = try ImportDatabase(source.location.appendingPathComponent("places.sqlite"))
            if options.bookmarks { try attempt("Bookmarks") { result.bookmarks = try firefoxBookmarks(database) } }
            if options.history { try attempt("Browsing history") { result.history = try history(database, firefox: true) } }
        } else {
            if options.bookmarks {
                let file = source.location.appendingPathComponent("Bookmarks")
                if isFile(file) { try attempt("Bookmarks") { result.bookmarks = try chromiumBookmarks(read(file)) } }
                else { result.warnings.append("No bookmark file was found in this profile. Arc Spaces and pinned tabs aren't included in its Chromium bookmark file; use an HTML export if available.") }
            }
            if options.history {
                let file = source.location.appendingPathComponent("History")
                if isFile(file) { try attempt("Browsing history") { result.history = try history(ImportDatabase(file), firefox: false) } }
                else { result.warnings.append("No browsing history was found in this profile.") }
            }
        }
        if !failures.isEmpty && result.bookmarks.isEmpty && result.history.isEmpty {
            throw BrowserImportError.message(source.name + " — " + failures.joined(separator: "\n"))
        }
        result.warnings += failures.map { "Not included in this preview — " + $0 }
        if result.bookmarks.count > bookmarkLimit { throw BrowserImportError.message("This collection has more than 5,000 bookmarks. Export a smaller collection and try again.") }
        return result
    }
    static func cleanTitle(_ title: String, url: String) -> String {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return String((title.isEmpty ? (URL(string: url)?.host ?? url) : title).prefix(500))
    }
    static func chromiumBookmarks(_ bytes: Data) throws -> [ImportBookmark] {
        guard let data = try JSONSerialization.jsonObject(with: bytes) as? [String: Any], let roots = data["roots"] as? [String: Any] else {
            throw BrowserImportError.message("This isn't a supported Chromium bookmarks file.")
        }
        var result: [ImportBookmark] = []
        func visit(_ node: [String: Any], path: [String], depth: Int) throws {
            try Task.checkCancellation()
            guard depth < 64 else { throw BrowserImportError.message("The bookmark folders are nested too deeply to import.") }
            if node["type"] as? String == "url", let url = node["url"] as? String, safeURL(url) {
                result.append(ImportBookmark(title: cleanTitle(node["name"] as? String ?? "", url: url), url: url, folders: path))
                guard result.count <= bookmarkLimit else { throw BrowserImportError.message("Import supports up to 5,000 bookmarks at a time.") }
            } else if node["type"] as? String == "folder", let children = node["children"] as? [[String: Any]] {
                let name = String((node["name"] as? String ?? "Folder").prefix(160))
                for child in children { try visit(child, path: path + [name], depth: depth + 1) }
            }
        }
        for key in roots.keys.sorted() { if let node = roots[key] as? [String: Any] { try visit(node, path: [], depth: 0) } }
        return result
    }
    static func safeURL(_ value: String) -> Bool {
        guard value.utf8.count <= 16384, let url = SavedBrowserState.webURL(value), url.user == nil, url.password == nil else { return false }
        return true
    }
    static func history(_ database: ImportDatabase, firefox: Bool) throws -> [BrowserHistory] {
        // Chromium timestamps are microseconds since 1601; Firefox uses Unix microseconds.
        let table = firefox ? "moz_places" : "urls"
        let columns = try database.rows("PRAGMA table_info(" + table + ")").compactMap { $0.count > 1 ? $0[1] : nil }
        let hidden = columns.contains("hidden") ? " AND hidden = 0" : ""
        let query = firefox
          ? "SELECT substr(url, 1, 16385), substr(COALESCE(title, ''), 1, 500), last_visit_date / 1000000.0 FROM moz_places WHERE last_visit_date > 0" + hidden + " ORDER BY last_visit_date DESC LIMIT 2000"
          : "SELECT substr(url, 1, 16385), substr(COALESCE(title, ''), 1, 500), last_visit_time / 1000000.0 - 11644473600 FROM urls WHERE last_visit_time > 0" + hidden + " ORDER BY last_visit_time DESC LIMIT 2000"
        return try database.rows(query).compactMap { row in
            guard row.count == 3, safeURL(row[0]), let time = Double(row[2]), time.isFinite, time > 0, time <= Date().timeIntervalSince1970 + 86400 else { return nil }
            return BrowserHistory(url: row[0], title: cleanTitle(row[1], url: row[0]), visitedAt: time)
        }
    }
    static func firefoxBookmarks(_ database: ImportDatabase) throws -> [ImportBookmark] {
        let rows = try database.rows("SELECT b.id, b.parent, b.type, substr(COALESCE(b.title, ''), 1, 500), substr(COALESCE(p.url, ''), 1, 16385), b.position, b.guid FROM moz_bookmarks b LEFT JOIN moz_places p ON b.fk = p.id ORDER BY b.parent, b.position LIMIT 20001")
        guard rows.count <= 20000 else { throw BrowserImportError.message("This Firefox bookmark collection is too large. Import a smaller HTML export instead.") }
        let nodes = Dictionary(rows.map { ($0[0], $0) }, uniquingKeysWith: { first, _ in first })
        var result: [ImportBookmark] = []
        for row in rows where row[2] == "1" && safeURL(row[4]) {
            var path: [String] = [], parent = row[1], seen = Set<String>()
            while let node = nodes[parent], node[2] == "2" {
                guard seen.insert(parent).inserted, seen.count < 64 else { throw BrowserImportError.message("This Firefox bookmark folder structure is invalid.") }
                // Firefox's tags are metadata, not a second set of bookmarks.
                if node[6] == "tags________" { path = []; break }
                if !node[3].isEmpty { path.insert(String(node[3].prefix(160)), at: 0) }
                parent = node[1]
            }
            if seen.contains(where: { nodes[$0]?[6] == "tags________" }) { continue }
            result.append(ImportBookmark(title: cleanTitle(row[3], url: row[4]), url: row[4], folders: path))
        }
        return result
    }

    /// Parses Netscape bookmark exports as text. Does not render HTML, execute
    /// scripts, resolve external entities, or fetch icons/resources from URLs.
    static func htmlBookmarks(_ bytes: Data) throws -> [ImportBookmark] {
        guard bytes.count <= fileLimit, let text = String(data: bytes, encoding: .utf8) ?? String(data: bytes, encoding: .utf16) else {
            throw BrowserImportError.message("Choose a UTF-8 or UTF-16 bookmarks HTML export.")
        }
        let tokens = try NSRegularExpression(pattern: #"<!--[\s\S]*?-->|<(?:"[^"]*"|'[^']*'|[^'">])*>|[^<]+"#)
        let attribute = try NSRegularExpression(pattern: #"(?i)\bhref\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))"#)
        var stack: [String?] = [], pendingFolder: String?, folderText: String?, link: String?, title = ""
        var result: [ImportBookmark] = [], recognized = false
        var suppressed: String?
        func finishLink() throws {
            if let url = link, safeURL(url) {
                result.append(ImportBookmark(title: cleanTitle(decodeEntities(title), url: url), url: url, folders: stack.compactMap { $0 }))
                guard result.count <= bookmarkLimit else { throw BrowserImportError.message("Import supports up to 5,000 bookmarks at a time.") }
            }
            link = nil; title = ""
        }
        for match in tokens.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            try Task.checkCancellation()
            guard let range = Range(match.range, in: text) else { continue }
            let token = String(text[range])
            if token.hasPrefix("<!--") { continue }
            if token.hasPrefix("<") {
                let lower = token.lowercased()
                let tag = lower.dropFirst().prefix { $0.isLetter || $0.isNumber || $0 == "/" }
                if let active = suppressed { if tag == "/" + active { suppressed = nil }; continue }
                if tag == "script" || tag == "style" { suppressed = String(tag); continue }
                switch tag {
                case "h3": folderText = ""
                case "/h3": pendingFolder = decodeEntities(folderText ?? "").trimmingCharacters(in: .whitespacesAndNewlines); folderText = nil
                case "dl": recognized = true; stack.append(pendingFolder); pendingFolder = nil
                    if stack.count > 64 { throw BrowserImportError.message("The bookmark folders are nested too deeply to import.") }
                case "/dl": try finishLink(); if !stack.isEmpty { stack.removeLast() }
                case "a":
                    try finishLink()
                    if let match = attribute.firstMatch(in: token, range: NSRange(token.startIndex..., in: token)),
                       let group = (1...3).first(where: { match.range(at: $0).location != NSNotFound }), let range = Range(match.range(at: group), in: token) {
                        link = decodeEntities(String(token[range])); recognized = true
                    }
                case "/a": try finishLink()
                default: break
                }
            } else if suppressed == nil {
                if folderText != nil { folderText! += String(token.prefix(1000)) }
                if link != nil { title += String(token.prefix(1000)) }
            }
        }
        try finishLink()
        guard recognized else { throw BrowserImportError.message("This doesn't look like a bookmarks HTML export. Export bookmarks from your browser and choose that file.") }
        return result
    }
    static func decodeEntities(_ text: String) -> String {
        let named = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "ndash": "–", "mdash": "—", "hellip": "…", "copy": "©", "reg": "®", "trade": "™", "eacute": "é"]
        guard let pattern = try? NSRegularExpression(pattern: #"&(#x[0-9a-fA-F]+|#X[0-9a-fA-F]+|#[0-9]+|[A-Za-z]+);"#) else { return text }
        var result = text
        for match in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let whole = Range(match.range, in: result), let part = Range(match.range(at: 1), in: text) else { continue }
            let entity = String(text[part]); var replacement = named[entity]
            if entity.hasPrefix("#") {
                let hex = entity.lowercased().hasPrefix("#x")
                if let code = UInt32(entity.dropFirst(hex ? 2 : 1), radix: hex ? 16 : 10), code != 0, let scalar = UnicodeScalar(code) { replacement = String(scalar) }
            }
            if let replacement { result.replaceSubrange(whole, with: replacement) }
        }
        return result
    }
}

/// SQLite's backup API includes committed WAL data. The source is opened
/// read-only; the snapshot lives in a private temporary directory and is deleted.
final class ImportDatabase {
    private var database: OpaquePointer?
    private let directory: URL
    init(_ source: URL) throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("DerivativeImport-" + UUID().uuidString)
        let size = try FileManager.default.attributesOfItem(atPath: source.path)[.size] as? NSNumber
        guard let size, size.int64Value <= 512 * 1024 * 1024 else {
            throw BrowserImportError.message("This browser database is too large to import directly. Use a bookmarks HTML export instead (database limit: 512 MB).")
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        var original: OpaquePointer?
        defer { sqlite3_close(original) }
        do {
            guard sqlite3_open_v2(source.path, &original, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else { throw Self.failure(original) }
            sqlite3_busy_timeout(original, 250)
            sqlite3_limit(original, SQLITE_LIMIT_LENGTH, 1024 * 1024)
            let snapshot = directory.appendingPathComponent("snapshot.sqlite")
            guard sqlite3_open_v2(snapshot.path, &database, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else { throw Self.unavailable }
            guard let backup = sqlite3_backup_init(database, "main", original, "main") else { throw Self.failure(database) }
            let deadline = Date().addingTimeInterval(10)
            let lockDeadline = Date().addingTimeInterval(1)
            var status: Int32 = SQLITE_OK
            repeat {
                if Task.isCancelled || Date() > deadline { break }
                status = sqlite3_backup_step(backup, 128)
                let snapshotSize = (try? FileManager.default.attributesOfItem(atPath: snapshot.path)[.size] as? NSNumber)?.int64Value ?? 0
                if snapshotSize > 512 * 1024 * 1024 { status = SQLITE_TOOBIG; break }
                if status == SQLITE_BUSY || status == SQLITE_LOCKED {
                    if Date() > lockDeadline { break }
                    Thread.sleep(forTimeInterval: 0.025)
                }
            } while status == SQLITE_OK || status == SQLITE_BUSY || status == SQLITE_LOCKED
            let finish = sqlite3_backup_finish(backup)
            try Task.checkCancellation()
            guard status == SQLITE_DONE && finish == SQLITE_OK else { throw Self.failure(database, code: status == SQLITE_OK ? SQLITE_BUSY : status) }
            sqlite3_exec(database, "PRAGMA trusted_schema=OFF; PRAGMA query_only=ON;", nil, nil, nil)
        } catch {
            sqlite3_close(database); database = nil
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }
    deinit { sqlite3_close(database); try? FileManager.default.removeItem(at: directory) }
    static var unavailable: BrowserImportError { .message("The history database couldn't be opened. Choose the profile folder manually if macOS denied access, or use a bookmarks HTML export.") }
    static func failure(_ database: OpaquePointer?, code: Int32? = nil) -> BrowserImportError {
        switch (code ?? sqlite3_errcode(database)) & 0xff {
        case SQLITE_BUSY, SQLITE_LOCKED:
            return .message("The source browser has locked its history database. Quit that browser completely (⌘Q), then try reading again. Bookmarks can still be imported separately.")
        case SQLITE_CANTOPEN, SQLITE_PERM, SQLITE_AUTH, SQLITE_READONLY:
            return .message("macOS couldn't grant access to this browser database. Choose its profile folder manually and try again, or use a bookmarks HTML export.")
        case SQLITE_CORRUPT, SQLITE_NOTADB:
            return .message("This isn't a readable SQLite browser database. Use a bookmarks HTML export from the source browser instead.")
        default:
            return .message("This browser's history format couldn't be read. Bookmarks can still be imported separately using an HTML export.")
        }
    }
    func rows(_ sql: String) throws -> [[String]] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else { throw Self.failure(database) }
        defer { sqlite3_finalize(statement) }
        var result: [[String]] = [], status = sqlite3_step(statement)
        while status == SQLITE_ROW {
            try Task.checkCancellation()
            result.append((0..<sqlite3_column_count(statement)).map { index in sqlite3_column_text(statement, index).map { String(cString: $0) } ?? "" })
            status = sqlite3_step(statement)
        }
        guard status == SQLITE_DONE else { throw Self.failure(database, code: status) }
        return result
    }
}

struct BrowserImportSummary {
    var bookmarks = 0
    var history = 0
    var duplicates = 0
}
extension SavedBrowserState {
    mutating func addImportedData(_ data: BrowserImportData, sourceName: String, spaceID: String) throws -> BrowserImportSummary {
        guard spaces.contains(where: { $0.id == spaceID }) else { throw BrowserImportError.message("Choose a Space to import into.") }
        var summary = BrowserImportSummary()
        var known = Set(tabs.filter { $0.spaceId == spaceID }.map(\.url) + favorites.filter { $0.spaceId == spaceID }.map(\.url))
        var folderIDs = Dictionary(folders.filter { $0.spaceId == spaceID }.map { ($0.name, $0.id) }, uniquingKeysWith: { first, _ in first })
        for bookmark in data.bookmarks where BrowserImporter.safeURL(bookmark.url) {
            guard known.insert(bookmark.url).inserted else { summary.duplicates += 1; continue }
            guard tabs.count < 10000 else { throw BrowserImportError.message("There isn't room for this collection. Import fewer bookmarks or close some tabs first.") }
            let name = (["From " + sourceName] + bookmark.folders).joined(separator: " › ")
            let folder: String
            if let id = folderIDs[name] { folder = id }
            else {
                guard folders.count < 300 else { throw BrowserImportError.message("There are too many bookmark folders. Import a smaller collection (up to 300 folders in total).") }
                folder = UUID().uuidString; folders.append(BrowserFolder(id: folder, spaceId: spaceID, name: name, collapsed: true)); folderIDs[name] = folder
            }
            tabs.append(BrowserTab(id: UUID().uuidString, spaceId: spaceID, url: bookmark.url, title: BrowserImporter.cleanTitle(bookmark.title, url: bookmark.url), pinned: true, folderId: folder, lastActive: 0))
            summary.bookmarks += 1
        }
        var merged = Dictionary(history.map { ($0.url, $0) }, uniquingKeysWith: { first, second in first.visitedAt >= second.visitedAt ? first : second })
        for visit in data.history where BrowserImporter.safeURL(visit.url) && visit.visitedAt.isFinite && visit.visitedAt > 0 && visit.visitedAt <= Date().timeIntervalSince1970 + 86400 {
            if let previous = merged[visit.url], previous.visitedAt >= visit.visitedAt { continue }
            merged[visit.url] = BrowserHistory(url: visit.url, title: BrowserImporter.cleanTitle(visit.title, url: visit.url), visitedAt: visit.visitedAt)
        }
        let old = Dictionary(history.map { ($0.url, $0.visitedAt) }, uniquingKeysWith: max)
        history = Array(merged.values.sorted { $0.visitedAt == $1.visitedAt ? $0.url < $1.url : $0.visitedAt > $1.visitedAt }.prefix(BrowserImporter.historyLimit))
        summary.history = history.filter { old[$0.url] != $0.visitedAt }.count
        return summary
    }
}
