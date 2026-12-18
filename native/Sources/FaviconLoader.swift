import AppKit
import Foundation
import CryptoKit
import ImageIO

/// Public icon requests use no website cookies, credentials, or third-party icon service.
@MainActor final class FaviconLoader {
    static let shared = FaviconLoader()
    private let images = NSCache<NSString, NSImage>()
    private let failures = NSCache<NSString, NSDate>()
    private var pending: [String: Task<NSImage?, Never>] = [:]
    private nonisolated let session: URLSession
    /// Icons Chromium loaded for open pages, kept between launches (one PNG per site).
    var directory: URL?

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil; config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 6; config.timeoutIntervalForResource = 12
        session = URLSession(configuration: config)
        images.countLimit = 256; images.totalCostLimit = 8 * 1024 * 1024
        failures.countLimit = 256
    }
    private nonisolated static func webURL(_ url: URL?) -> URL? {
        guard let url, var parts = URLComponents(url: url, resolvingAgainstBaseURL: true),
              ["http", "https"].contains(parts.scheme?.lowercased() ?? ""), parts.host != nil else { return nil }
        parts.user = nil; parts.password = nil; parts.fragment = nil
        return parts.url
    }
    private var darkMarks: [ObjectIdentifier: Bool] = [:]
    /// True for near-black, colorless icons (GitHub, X, Notion…) that vanish
    /// on a dark sidebar. Those are shown inverted in dark mode, as Arc does.
    func isDarkMonochrome(_ image: NSImage) -> Bool {
        let key = ObjectIdentifier(image)
        if let known = darkMarks[key] { return known }
        var pixels = [UInt8](repeating: 0, count: 16 * 16 * 4)
        var result = false
        if let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
           let context = CGContext(data: &pixels, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 64,
                                   space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
            context.draw(cg, in: CGRect(x: 0, y: 0, width: 16, height: 16))
            var count = 0.0, luminance = 0.0, chroma = 0.0
            for i in stride(from: 0, to: pixels.count, by: 4) where pixels[i+3] > 160 {
                let a = Double(pixels[i+3]) / 255
                let r = Double(pixels[i]) / 255 / a, g = Double(pixels[i+1]) / 255 / a, b = Double(pixels[i+2]) / 255 / a
                luminance += 0.2126*r + 0.7152*g + 0.0722*b; chroma += max(r, g, b) - min(r, g, b); count += 1
            }
            // Mostly-transparent glyphs only: a full dark square tile is the site's own design.
            if count > 12 && count < 16*16*0.9 { result = luminance/count < 0.25 && chroma/count < 0.12 }
        }
        darkMarks[key] = result
        return result
    }
    static let updated = Notification.Name("DerivativeFaviconUpdated")
    /// Where an icon belongs, most specific first: the page, its section of
    /// the site (the first path part, e.g. docs.google.com/document vs
    /// /spreadsheets, which share a host but not an icon), and the site.
    private nonisolated static func keys(_ value: String) -> (page: URL, section: URL?, root: URL)? {
        guard let page = webURL(URL(string: value)), var parts = URLComponents(url: page, resolvingAgainstBaseURL: true) else { return nil }
        parts.query = nil
        let segments = parts.path.split(separator: "/")
        parts.path = "/" + segments.joined(separator: "/")
        guard let exact = parts.url else { return nil }
        var section: URL?
        if let first = segments.first { parts.path = "/" + first; section = parts.url }
        parts.path = "/"
        guard let root = parts.url else { return nil }
        return (exact, section, root)
    }
    /// Accept the icon Chromium loaded for an open page. It always becomes the
    /// icon of that page and its section; for the whole site it replaces our
    /// own guess only when that is missing or smaller.
    func store(page value: String, png: Data, remember: Bool = true) {
        guard let keys = Self.keys(value), let source = CGImageSourceCreateWithData(png as CFData, nil),
              let cg = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return }
        let image = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height)), cost = cg.width * cg.height * 4
        var files: [URL] = []
        for key in [keys.page, keys.section].compactMap({ $0 }) where key != keys.root {
            images.setObject(image, forKey: key.absoluteString as NSString, cost: cost)
            // Saved per section only (not per page), so the folder stays small.
            if key == keys.section, let file = saved(key) { files.append(file) }
        }
        let root = keys.root.absoluteString as NSString
        if images.object(forKey: root).map({ $0.size.width < CGFloat(cg.width) }) ?? true {
            images.setObject(image, forKey: root, cost: cost); failures.removeObject(forKey: root)
            if let file = saved(keys.root) { files.append(file) }
        }
        NotificationCenter.default.post(name: Self.updated, object: keys.root.absoluteString)
        if remember, !files.isEmpty {
            Task.detached(priority: .utility) {
                for file in files {
                    try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try? png.write(to: file, options: .atomic)
                }
            }
        }
    }
    private func saved(_ root: URL) -> URL? {
        guard let directory else { return nil }
        let name = SHA256.hash(data: Data(root.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(name + ".png")
    }
    /// Forget saved icons (with Clear cache).
    func clearSaved() {
        guard let directory else { return }
        try? FileManager.default.removeItem(at: directory)
    }
    func cachedImage(for value: String) -> NSImage? {
        guard let keys = Self.keys(value) else { return nil }
        for key in [keys.page, keys.section, keys.root].compactMap({ $0 }) {
            if let image = images.object(forKey: key.absoluteString as NSString) { return image }
        }
        return nil
    }
    func image(for value: String) async -> NSImage? {
        guard let keys = Self.keys(value) else { return nil }
        if let image = cachedImage(for: value) { return image }
        // The icon this section of the site showed last time (Docs vs Sheets), saved from an earlier visit.
        if let section = keys.section, let file = saved(section), let image = await Task.detached(priority: .userInitiated, operation: { () -> NSImage? in
            guard let data = try? Data(contentsOf: file), let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let cg = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
            return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        }).value {
            images.setObject(image, forKey: section.absoluteString as NSString, cost: Int(image.size.width * image.size.height) * 4)
            return image
        }
        let root = keys.root, key = root.absoluteString
        if let image = images.object(forKey: key as NSString) { return image }
        if let retry = failures.object(forKey: key as NSString), retry.timeIntervalSinceNow > 0 { return nil }
        if let task = pending[key] { return await task.value }
        let file = saved(root)
        let task = Task { () -> NSImage? in
            // A page's own icon from an earlier visit beats a fresh guess, and needs no network.
            if let file, let image = await Task.detached(priority: .userInitiated, operation: { () -> NSImage? in
                guard let data = try? Data(contentsOf: file), let source = CGImageSourceCreateWithData(data as CFData, nil),
                      let cg = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
                return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            }).value { return image }
            return await self.load(root: root)
        }
        pending[key] = task
        let image = await task.value; pending[key] = nil
        if let image { images.setObject(image, forKey: key as NSString, cost: Int(image.size.width * image.size.height) * 4) }
        else { failures.setObject(NSDate(timeIntervalSinceNow: 60), forKey: key as NSString) }
        return image
    }
    private nonisolated func load(root: URL) async -> NSImage? {
        let conventional = root.appendingPathComponent("favicon.ico")
        // A favicon.ico that is already sharp is enough; a tiny 16 or 32 px one
        // looks blurry on a Retina tile, so look for a bigger declared icon.
        let ico = await icon(conventional)
        if let ico, ico.size.width >= Self.sharp { return ico }
        // Rendering an unopened favorite or history result must not visit its
        // saved path or replay query tokens just to discover an icon.
        guard let (data, response) = await resource(root, limit: 256 * 1024, headOnly: true),
              response.mimeType?.lowercased().contains("html") == true else { return ico }
        var best = ico
        for url in Self.candidates(in: data, base: response.url ?? root).prefix(4) where url != conventional {
            guard let image = await icon(url) else { continue }
            if image.size.width >= Self.sharp { return image }
            if image.size.width > best?.size.width ?? 0 { best = image }
        }
        return best
    }
    /// Pixels needed for a crisp icon on a Retina favorite tile.
    nonisolated static let sharp: CGFloat = 48
    private nonisolated func icon(_ url: URL) async -> NSImage? {
        guard let (data, _) = await resource(url, limit: 1024 * 1024, headOnly: false),
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        // .ico files hold several sizes; decode the largest, not the first (often 16 px).
        var index = 0, widest = 0
        for frame in 0..<CGImageSourceGetCount(source) {
            let width = (CGImageSourceCopyPropertiesAtIndex(source, frame, nil) as? [CFString: Any])?[kCGImagePropertyPixelWidth] as? Int ?? 0
            if width > widest { widest = width; index = frame }
        }
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, index, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 64, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }
    private nonisolated func resource(_ url: URL, limit: Int, headOnly: Bool) async -> (Data, HTTPURLResponse)? {
        do {
            var request = URLRequest(url: url)
            request.setValue(headOnly ? "text/html" : "image/*", forHTTPHeaderField: "Accept")
            let (bytes, response) = try await session.bytes(for: request)
            guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode), Self.webURL(response.url) != nil else { return nil }
            var data = Data()
            for try await byte in bytes {
                if data.count >= limit { return headOnly ? (data, response) : nil }
                data.append(byte)
                if headOnly, byte == 62, String(decoding: data.suffix(7), as: UTF8.self).lowercased() == "</head>" { break }
            }
            return (data, response)
        } catch { return nil }
    }
    nonisolated static func candidates(in data: Data, base: URL) -> [URL] {
        // Tidy HTML parses declarations without executing scripts or loading subresources.
        guard let document = try? XMLDocument(data: data, options: [.documentTidyHTML, .nodeLoadExternalEntitiesNever]) else { return [] }
        let baseURL = (try? document.nodes(forXPath: "//base[@href]").first as? XMLElement).flatMap { $0.attribute(forName: "href")?.stringValue }.flatMap { webURL(URL(string: $0, relativeTo: base)?.absoluteURL) } ?? base
        let links = (try? document.nodes(forXPath: "//link[@href]")) ?? []
        var candidates: [(URL, Int)] = []
        for case let link as XMLElement in links {
            let rel = (link.attribute(forName: "rel")?.stringValue ?? "").lowercased().split(whereSeparator: { $0.isWhitespace })
            guard rel.contains("icon") || rel.contains("apple-touch-icon"),
                  let href = link.attribute(forName: "href")?.stringValue,
                  let url = webURL(URL(string: href, relativeTo: baseURL)?.absoluteURL) else { continue }
            let type = link.attribute(forName: "type")?.stringValue?.lowercased() ?? ""
            // Rank by how sharp the icon will be: declared size, or 180 for
            // apple-touch icons. ImageIO can't reliably decode SVG, so it goes last.
            let declared = (link.attribute(forName: "sizes")?.stringValue ?? "").lowercased().split(separator: " ")
                .compactMap { Int($0.split(separator: "x").first ?? "") }.max()
            let svg = type.contains("svg") || url.pathExtension.lowercased() == "svg"
            let size = svg ? -1 : declared ?? (rel.contains("apple-touch-icon") ? 180 : 32)
            if !candidates.contains(where: { $0.0 == url }) { candidates.append((url, size)) }
        }
        return candidates.enumerated().sorted { $0.element.1 == $1.element.1 ? $0.offset < $1.offset : $0.element.1 > $1.element.1 }.map { $0.element.0 }
    }
}
