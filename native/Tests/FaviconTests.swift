import AppKit
import Foundation

@main struct FaviconTests {
    @MainActor static func main() async throws {
        let base = URL(string: CommandLine.arguments[1])!
        let missingBase = URL(string: CommandLine.arguments[2])!
        let html = Data("<html><head><base href='/assets/'><link rel='icon' type='image/svg+xml' href='mark.svg'><link rel='shortcut icon' type='image/png' href='mark.png'><link rel='icon' href='javascript:bad'><link rel='apple-touch-icon' href='touch.png'></head></html>".utf8)
        let candidates = FaviconLoader.candidates(in: html, base: base.appendingPathComponent("nested/page"))
        precondition(candidates.map(\.lastPathComponent) == ["touch.png", "mark.png", "mark.svg"], "Prefer the sharpest icon")
        assert(candidates[1].path == "/assets/mark.png")
        let sized = FaviconLoader.candidates(in: Data("<html><head><link rel='icon' sizes='16x16' href='s.png'><link rel='icon' sizes='192x192' href='l.png'></head></html>".utf8), base: base)
        precondition(sized.map(\.lastPathComponent) == ["l.png", "s.png"], "Larger declared sizes come first")
        let relative = FaviconLoader.candidates(in: Data("<html><head><link rel='icon' href='assets/favicon.png'></head></html>".utf8), base: base.appendingPathComponent("nested/page"))
        assert(relative.first?.path == "/nested/assets/favicon.png")
        let loader = FaviconLoader()
        async let first = loader.image(for: base.absoluteString+"unopened?token=review-only#fragment")
        async let duplicate = loader.image(for: base.absoluteString+"unopened?token=review-only#fragment")
        let (one, two) = await (first, duplicate)
        assert(one != nil && two != nil && one === two, "Concurrent requests must share the decoded image")
        assert(one!.size.width <= 64 && one!.size.height <= 64, "Downsample large icons")
        let cached = await loader.image(for: base.appendingPathComponent("another-page").absoluteString)
        assert(cached === one, "Cache across the same origin")
        let unsafe = await loader.image(for: "file:///tmp/private")
        assert(unsafe == nil)
        let missing = FaviconLoader()
        let failure = await missing.image(for: missingBase.appendingPathComponent("missing").absoluteString)
        let cachedFailure = await missing.image(for: missingBase.appendingPathComponent("missing").absoluteString)
        assert(failure == nil && cachedFailure == nil)
        // An icon Chromium loaded for an open page is remembered across launches,
        // without any network request; private pages are not written to disk.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("derivative-favicons-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let png = try Data(contentsOf: URL(fileURLWithPath: "native/Tests/Media/favicon-64.png"))
        let open = FaviconLoader(); open.directory = folder
        open.store(page: missingBase.appendingPathComponent("visited/page?q=1").absoluteString, png: png)
        let secret = FaviconLoader(); secret.directory = folder
        secret.store(page: "https://private.example/", png: png, remember: false)
        for _ in 0..<100 where ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).count < 2 { try await Task.sleep(nanoseconds: 20_000_000) }
        // The site's icon and its section's ("/visited"); nothing for the private page.
        precondition((try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.count == 2, "Only the non-private icon is saved")
        let relaunched = FaviconLoader(); relaunched.directory = folder
        let remembered = await relaunched.image(for: missingBase.appendingPathComponent("elsewhere").absoluteString)
        precondition(remembered != nil, "A saved page icon must load after relaunch")
        // Docs and Sheets share docs.google.com but not an icon: each page keeps the one Chromium gave it.
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 32, pixelsHigh: 32, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let small = rep.representation(using: .png, properties: [:])!
        let shared = FaviconLoader()
        shared.store(page: "https://docs.google.com/document/d/abc/edit", png: png, remember: false)
        shared.store(page: "https://docs.google.com/spreadsheets/d/xyz/edit?gid=0", png: small, remember: false)
        precondition(shared.cachedImage(for: "https://docs.google.com/document/d/other/edit")?.size.width == 64, "A Docs page must keep the Docs icon")
        precondition(shared.cachedImage(for: "https://docs.google.com/spreadsheets/d/xyz/edit")?.size.width == 32, "A Sheets page must show the Sheets icon")
        let forgotten = FaviconLoader(); forgotten.directory = folder
        forgotten.clearSaved()
        precondition(!FileManager.default.fileExists(atPath: folder.path), "Clear cache removes saved icons")
        if CommandLine.arguments.contains("--live") {
            let live = await FaviconLoader().image(for: "https://derivativebrowser.com/")
            precondition(live != nil, "Derivative's live declared favicon must decode")
            precondition(live!.size.width >= FaviconLoader.sharp, "Prefer the 180 px apple-touch icon over the 32 px one")
            print("PASS: derivativebrowser.com favicon decoded successfully.")
        }
        print("PASS: page-declared PNG favicon, redirects, relative/base URLs, invalid schemes, downsampling, shared cache, and negative cache.")
    }
}
