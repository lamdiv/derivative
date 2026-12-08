import Foundation
import SQLite3

@main struct ImportTests {
    static func sql(_ db: OpaquePointer?, _ text: String) {
        assert(sqlite3_exec(db, text, nil, nil, nil) == SQLITE_OK, String(cString: sqlite3_errmsg(db)))
    }
    @MainActor static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("DerivativeImportTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let html = """
        <!DOCTYPE NETSCAPE-Bookmark-file-1>
        <META HTTP-EQUIV="Content-Type" CONTENT="text/html; charset=UTF-8">
        <TITLE>Bookmarks</TITLE><H1>Bookmarks</H1>
        <DL><p>
        <DT><H3>Work &amp; Play</H3>
        <DL><p>
          <DT><A HREF="https://example.org/?a=1&amp;b=2" ADD_DATE="123" ICON="data:huge-icon">A &amp; B &#x1F331;</A>
          <DT><H3>Reading</H3><DL><p><DT><A href='https://reading.test/'>Café &#233;</A></DL><p>
          <DT><A HREF="javascript:alert(1)">Unsafe</A>
          <DT><A HREF="file:///Users/private">Private</A>
          <DT><A HREF="https://user:secret@example.org">Credentials</A>
          <script><a href="https://evil.test/">Fake bookmark</a></script>
        </DL><p>
        <DT><A HREF=https://outside.test/>Outside</A>
        </DL><p>
        """
        let parsed = try BrowserImporter.htmlBookmarks(Data(html.utf8))
        assert(parsed.count == 3, "Parsed \(parsed)")
        assert(parsed[0].title == "A & B 🌱" && parsed[0].url == "https://example.org/?a=1&b=2")
        assert(parsed[0].folders == ["Work & Play"] && parsed[1].folders == ["Work & Play", "Reading"])
        assert(parsed[1].title == "Café é" && parsed[2].folders.isEmpty)
        let utf16 = try BrowserImporter.htmlBookmarks(html.data(using: .utf16)!)
        assert(utf16 == parsed)
        do { _ = try BrowserImporter.htmlBookmarks(Data("not bookmarks".utf8)); assertionFailure("Reject unsupported HTML") } catch { }
        let json: [String: Any] = ["roots": ["bookmark_bar": ["type": "folder", "name": "Bookmarks bar", "children": [
            ["type": "url", "name": "One", "url": "https://one.test/"],
            ["type": "folder", "name": "Deep", "children": [["type": "url", "name": "Two", "url": "https://two.test/"], ["type": "url", "name": "Bad", "url": "chrome://settings"]]]
        ]]]]
        let chromium = root.appendingPathComponent("Library/Application Support/Google/Chrome/Profile 2")
        try FileManager.default.createDirectory(at: chromium, withIntermediateDirectories: true)
        let bookmarkBytes = try JSONSerialization.data(withJSONObject: json)
        try bookmarkBytes.write(to: chromium.appendingPathComponent("Bookmarks"))
        var chrome: OpaquePointer?
        assert(sqlite3_open(chromium.appendingPathComponent("History").path, &chrome) == SQLITE_OK)
        defer { sqlite3_close(chrome) }
        sql(chrome, "PRAGMA journal_mode=WAL; PRAGMA wal_autocheckpoint=0; CREATE TABLE urls(url TEXT, title TEXT, last_visit_time INTEGER, hidden INTEGER)")
        let now = Date().timeIntervalSince1970 - 100
        sql(chrome, "INSERT INTO urls VALUES ('https://history.test/', 'History', \(Int64((now + 11644473600) * 1000000)), 0), ('https://hidden.test/', 'Hidden', 13300000000000000, 1), ('file:///private', 'Unsafe', 13300000000000000, 0)")
        let discovered = BrowserImporter.discover(home: root)
        assert(discovered.count == 1 && discovered[0].name == "Chrome · Profile 2")
        let chromeData = try BrowserImporter.load(discovered[0], options: BrowserImportOptions())
        assert(chromeData.bookmarks.count == 2 && chromeData.history.count == 1)
        assert(chromeData.bookmarks[1].folders == ["Bookmarks bar", "Deep"])
        assert(abs(chromeData.history[0].visitedAt - now) < 0.01, "Convert Chromium timestamp")
        let afterBookmarks = try Data(contentsOf: chromium.appendingPathComponent("Bookmarks"))
        assert(afterBookmarks == bookmarkBytes)
        var statement: OpaquePointer?
        assert(sqlite3_prepare_v2(chrome, "SELECT COUNT(*) FROM urls", -1, &statement, nil) == SQLITE_OK)
        assert(sqlite3_step(statement) == SQLITE_ROW && sqlite3_column_int(statement, 0) == 3)
        sqlite3_finalize(statement)
        let bookmarksOnly = try BrowserImporter.load(discovered[0], options: BrowserImportOptions(bookmarks: true, history: false))
        assert(bookmarksOnly.history.isEmpty && bookmarksOnly.bookmarks.count == 2)
        let firefox = root.appendingPathComponent("firefox")
        try FileManager.default.createDirectory(at: firefox, withIntermediateDirectories: true)
        var places: OpaquePointer?
        assert(sqlite3_open(firefox.appendingPathComponent("places.sqlite").path, &places) == SQLITE_OK)
        defer { sqlite3_close(places) }
        sql(places, "PRAGMA journal_mode=WAL; PRAGMA wal_autocheckpoint=0; CREATE TABLE moz_places(id INTEGER, url TEXT, title TEXT, last_visit_date INTEGER, hidden INTEGER); CREATE TABLE moz_bookmarks(id INTEGER, parent INTEGER, type INTEGER, title TEXT, fk INTEGER, position INTEGER, guid TEXT)")
        sql(places, "INSERT INTO moz_places VALUES (1, 'https://firefox.test/', 'Firefox', \(Int64(now * 1000000)), 0); INSERT INTO moz_bookmarks VALUES (1, 0, 2, '', NULL, 0, 'root________'), (2, 1, 2, 'Bookmarks Menu', NULL, 0, 'menu________'), (8, 2, 2, 'Read', NULL, 0, 'folder______'), (9, 8, 1, 'Saved', 1, 0, 'saved_______'), (77, 1, 2, 'Tags', NULL, 1, 'tags________'), (78, 77, 2, 'Research', NULL, 0, 'tag_________'), (79, 78, 1, 'Tag duplicate', 1, 0, 'duplicate___')")
        let firefoxData = try BrowserImporter.load(BrowserImporter.profile(at: firefox), options: BrowserImportOptions())
        assert(firefoxData.bookmarks.count == 1 && firefoxData.bookmarks[0].folders == ["Bookmarks Menu", "Read"])
        assert(firefoxData.history.count == 1 && abs(firefoxData.history[0].visitedAt - now) < 0.01)
        // A history-only import must report corrupt input rather than silently succeeding.
        // Existing connection still owns the WAL; test corruption with a separate database path.
        let broken = root.appendingPathComponent("broken")
        try FileManager.default.createDirectory(at: broken, withIntermediateDirectories: true)
        try Data("not SQLite".utf8).write(to: broken.appendingPathComponent("History"))
        do { _ = try BrowserImporter.load(BrowserImportSource(name: "Broken", location: broken, kind: .chromium), options: BrowserImportOptions(bookmarks: false, history: true)); assertionFailure("Reject corrupt history") } catch { }
        // Chromium can hold an exclusive history lock for its entire session.
        // Preview must keep readable bookmarks and explain how to retry history.
        let locked = root.appendingPathComponent("locked")
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        try bookmarkBytes.write(to: locked.appendingPathComponent("Bookmarks"))
        var lockedDB: OpaquePointer?
        assert(sqlite3_open(locked.appendingPathComponent("History").path, &lockedDB) == SQLITE_OK)
        sql(lockedDB, "CREATE TABLE urls(url TEXT, title TEXT, last_visit_time INTEGER); INSERT INTO urls VALUES ('https://locked.test/', 'Locked', 13400000000000000); PRAGMA locking_mode=EXCLUSIVE; BEGIN EXCLUSIVE;")
        let partial = try BrowserImporter.load(BrowserImporter.profile(at: locked), options: BrowserImportOptions())
        assert(partial.bookmarks.count == 2 && partial.history.isEmpty && partial.unavailable == ["Browsing history"])
        assert(partial.warnings.contains { $0.contains("locked") && $0.contains("⌘Q") })
        do { _ = try BrowserImporter.load(BrowserImporter.profile(at: locked), options: BrowserImportOptions(bookmarks: false, history: true)); assertionFailure("History-only preview must report the lock") }
        catch { assert(error.localizedDescription.contains("locked")) }
        sql(lockedDB, "COMMIT"); sqlite3_close(lockedDB)
        let unlocked = try BrowserImporter.load(BrowserImporter.profile(at: locked), options: BrowserImportOptions())
        assert(unlocked.history.count == 1 && unlocked.unavailable.isEmpty, "Retry after browser quit; accept history without optional hidden column")
        let store = BrowserStore(directory: root.appendingPathComponent("destination"))
        let active = store.open("https://keep.test/")!
        let oldFavorites = store.state.favorites
        let input = BrowserImportData(bookmarks: parsed + [parsed[0]], history: chromeData.history + firefoxData.history)
        let first = try store.importData(input, sourceName: "Test browser", spaceID: "work")
        assert(first.bookmarks == 3 && first.history == 2 && first.duplicates == 1)
        assert(store.state.activeTabId == active && store.state.activeSpaceId == "personal" && store.state.favorites == oldFavorites)
        assert(store.state.tabs.filter { $0.spaceId == "work" }.allSatisfy { $0.pinned && $0.folderId != nil && $0.lastActive == 0 })
        assert(store.state.folders.allSatisfy { $0.collapsed && $0.spaceId == "work" })
        let committed = store.state
        let second = try store.importData(input, sourceName: "Test browser", spaceID: "work")
        assert(second.bookmarks == 0 && second.history == 0 && store.state == committed)
        let reloaded = BrowserStore(directory: root.appendingPathComponent("destination"))
        assert(reloaded.state == committed, "Import must survive restarting")
        let beforeInvalid = store.state
        do { _ = try store.importData(input, sourceName: "Invalid", spaceID: "missing"); assertionFailure("Reject missing Space") } catch { }
        assert(store.state == beforeInvalid)
        var full = store.state
        full.folders += (0..<(300 - full.folders.count)).map { BrowserFolder(id: UUID().uuidString, spaceId: "work", name: "Other \($0)") }
        store.state = full
        do { _ = try store.importData(BrowserImportData(bookmarks: [ImportBookmark(title: "New", url: "https://new.test/", folders: ["New"])]), sourceName: "New source", spaceID: "work"); assertionFailure("Reject overflow") } catch { }
        assert(store.state == full, "Failed import must not partially add anything")
        let failureDirectory = root.appendingPathComponent("not-a-directory")
        try Data("occupied".utf8).write(to: failureDirectory)
        let failing = BrowserStore(directory: failureDirectory)
        let beforeWrite = failing.state
        do { _ = try failing.importData(input, sourceName: "Test", spaceID: "work"); assertionFailure("Reject failed disk write") } catch { }
        assert(failing.state == beforeWrite)
        print("PASS: HTML/Chromium/Firefox import, folders, URL safety, WAL snapshots, source preservation, timestamps, category selection, repeat deduplication, persistence, and atomic failure.")
    }
}
