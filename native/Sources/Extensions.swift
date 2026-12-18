import AppKit
import SwiftUI

private typealias ViewState<Value> = SwiftUI.State<Value>

/// A Chrome extension installed in a Space, read from that Space's Chromium profile.
struct InstalledExtension: Identifiable, Equatable {
    let id: String
    let name: String
    let iconPath: String?
    let popup: String?
    let enabled: Bool
    var fromStore = false   // Installed from the Chrome Web Store (not unpacked).
    var popupURL: String? { popup.map { "chrome-extension://\(id)/\($0.hasPrefix("/") ? String($0.dropFirst()) : $0)" } }
    var icon: NSImage? { iconPath.flatMap { NSImage(contentsOfFile: $0) } }
}

/// Reads installed extensions straight from the Space profile Chromium writes
/// (Secure Preferences + each extension's manifest), so no engine call is needed.
enum ExtensionCatalog {
    static func spaceDirectory(_ space: String) -> URL? {
        guard space != "private", let root = getenv("DERIVATIVE_NATIVE_USER_DATA") else { return nil }
        return URL(fileURLWithPath: String(cString: root)).appendingPathComponent("Space-\(space)")
    }
    /// Changes whenever Chromium rewrites the extension settings (install, remove, enable).
    static func stamp(_ space: String) -> Date? {
        guard let file = spaceDirectory(space)?.appendingPathComponent("Secure Preferences") else { return nil }
        return (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
    }
    static func load(_ space: String) -> [InstalledExtension] {
        guard let directory = spaceDirectory(space),
              let data = try? Data(contentsOf: directory.appendingPathComponent("Secure Preferences")),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let settings = (root["extensions"] as? [String: Any])?["settings"] as? [String: Any] else { return [] }
        var found: [InstalledExtension] = []
        for (id, value) in settings {
            // 1: Web Store/internal, 4: unpacked. Skip Chromium's built-in components (PDF viewer).
            guard let entry = value as? [String: Any], let location = entry["location"] as? Int, location == 1 || location == 4,
                  let path = entry["path"] as? String else { continue }
            let folder = path.hasPrefix("/") ? URL(fileURLWithPath: path) : directory.appendingPathComponent("Extensions").appendingPathComponent(path)
            guard let manifestData = try? Data(contentsOf: folder.appendingPathComponent("manifest.json")),
                  let manifest = try? JSONSerialization.jsonObject(with: manifestData) as? [String: Any] else { continue }
            let action = (manifest["action"] ?? manifest["browser_action"]) as? [String: Any]
            let name = localized(manifest["name"] as? String ?? id, folder: folder, locale: manifest["default_locale"] as? String)
            let disabled = !((entry["disable_reasons"] as? [Any])?.isEmpty ?? true) || (entry["state"] as? Int) == 0
            found.append(InstalledExtension(id: id, name: name, iconPath: icon(action?["default_icon"], manifest["icons"], folder),
                                            popup: action?["default_popup"] as? String, enabled: !disabled, fromStore: location == 1))
        }
        return found.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
    private static func icon(_ actionIcon: Any?, _ icons: Any?, _ folder: URL) -> String? {
        func best(_ value: Any?) -> String? {
            if let single = value as? String { return single }
            guard let sizes = value as? [String: String] else { return nil }
            let ranked = sizes.compactMap { key, path in Int(key).map { ($0, path) } }.sorted { $0.0 < $1.0 }
            return (ranked.first { $0.0 >= 32 } ?? ranked.last)?.1
        }
        guard let relative = best(actionIcon) ?? best(icons) else { return nil }
        let path = folder.appendingPathComponent(relative.hasPrefix("/") ? String(relative.dropFirst()) : relative).path
        return FileManager.default.fileExists(atPath: path) ? path : nil
    }
    private static func localized(_ value: String, folder: URL, locale: String?) -> String {
        guard value.hasPrefix("__MSG_"), value.hasSuffix("__") else { return value }
        let key = value.dropFirst(6).dropLast(2).lowercased()
        let preferred = Locale.preferredLanguages.flatMap { [$0.replacingOccurrences(of: "-", with: "_"), String($0.prefix(2))] }
        for candidate in preferred + [locale ?? "en", "en"] {
            let file = folder.appendingPathComponent("_locales/\(candidate)/messages.json")
            guard let data = try? Data(contentsOf: file), let messages = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            if let match = messages.first(where: { $0.key.lowercased() == key })?.value as? [String: Any], let text = match["message"] as? String { return text }
        }
        return value
    }
    static func pinned(_ space: String) -> [String] { UserDefaults.standard.stringArray(forKey: "pinnedExtensions.\(space)") ?? [] }
    static func setPinned(_ ids: [String], space: String) { UserDefaults.standard.set(ids, forKey: "pinnedExtensions.\(space)") }
}

/// Small extension button for the address bar and Site Controls.
struct ExtensionIconButton: View {
    @ObservedObject var model: BrowserModel
    let item: InstalledExtension
    @ViewState<Bool> private var hovered = false
    var body: some View {
        Button { model.send("extension.open", id: item.id) } label: {
            ExtensionIcon(item: item, size: 16)
                .frame(width: 28, height: 28).contentShape(RoundedRectangle(cornerRadius: 7))
                .background(hovered || model.extensionPopupID == item.id ? model.wash : .clear, in: RoundedRectangle(cornerRadius: 7))
        }.buttonStyle(.plain).help(item.name).accessibilityLabel(item.name)
            .onHover { hovered = $0 }.animation(.easeOut(duration: 0.12), value: hovered)
            .popover(isPresented: Binding(get: { model.extensionPopupID == item.id && model.extensionPopupAnchor == "pinned" },
                                          set: { if !$0 { model.send("extension.close") } }), arrowEdge: .trailing) {
                ExtensionPopupView(model: model)
            }
    }
}

struct ExtensionIcon: View {
    let item: InstalledExtension
    let size: CGFloat
    var body: some View {
        if let image = item.icon {
            Image(nsImage: image).resizable().interpolation(.high).frame(width: size, height: size)
                .saturation(item.enabled ? 1 : 0).opacity(item.enabled ? 1 : 0.5)
        } else {
            Image(systemName: "puzzlepiece.extension").font(.system(size: size * 0.8, weight: .medium)).frame(width: size, height: size)
        }
    }
}

/// For extensions without a panel of their own (or turned off). Panels open in their own window (Browser.mm).
struct ExtensionPopupView: View {
    @ObservedObject var model: BrowserModel
    var body: some View {
        if let item = model.extensions.first(where: { $0.id == model.extensionPopupID }) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) { ExtensionIcon(item: item, size: 18); Text(item.name).font(.system(size: 13, weight: .semibold)) }
                    Text(item.enabled ? "This extension works on pages by itself and has no panel." : "This extension is turned off.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                    Button("Manage Extensions…") { model.send("extension.close"); model.send("extensions.manage") }.font(.system(size: 12))
                }.padding(14).frame(width: 240, alignment: .leading)
        }
    }
}

/// The Extensions section of the Site Controls panel: open, pin, or manage.
struct SiteControlsExtensions: View {
    @ObservedObject var model: BrowserModel
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Extensions").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                Button { model.siteControlsOpen = false; DispatchQueue.main.async { model.send("extensions.store") } } label: {
                    Image(systemName: "plus").font(.system(size: 10, weight: .semibold)).frame(width: 22, height: 22)
                        .background(model.wash, in: RoundedRectangle(cornerRadius: 6))
                }.help("Get extensions").accessibilityLabel("Get extensions")
            }
            if model.extensions.isEmpty {
                Text("Add ad blockers, dark mode and more from the Chrome Web Store.").font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(model.extensions) { item in
                HStack(spacing: 10) {
                    Button {
                        model.siteControlsOpen = false
                        DispatchQueue.main.async { model.send("extension.open", id: item.id) }
                    } label: {
                        HStack(spacing: 10) {
                            ExtensionIcon(item: item, size: 16).frame(width: 30, height: 30).background(model.wash, in: Circle())
                            Text(item.name).font(.system(size: 12, weight: .medium)).lineLimit(1).opacity(item.enabled ? 1 : 0.5)
                            Spacer(minLength: 6)
                        }.contentShape(Rectangle())
                    }.accessibilityLabel("Open \(item.name)")
                    let pinned = model.pinnedExtensions.contains(item.id)
                    Button { model.send("extension.pin", id: item.id, ["pinned": String(!pinned)]) } label: {
                        Image(systemName: pinned ? "pin.fill" : "pin").font(.system(size: 11, weight: .medium)).frame(width: 24, height: 24)
                            .background(pinned ? model.wash : .clear, in: RoundedRectangle(cornerRadius: 7))
                    }.help(pinned ? "Unpin from address bar" : "Pin to address bar").accessibilityLabel(pinned ? "Unpin \(item.name)" : "Pin \(item.name)")
                }
            }
        }
    }
}

/// Shown once, right after an extension is added from the Web Store, pointing
/// at Site controls, where extensions live, with a one-click pin.
struct ExtensionAddedCallout: View {
    @ObservedObject var model: BrowserModel
    let item: InstalledExtension
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                ExtensionIcon(item: item, size: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(item.name) is added").font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text("Find it here in Site controls \(Image(systemName: "slider.horizontal.3")), or pin it next to the address bar.")
                        .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 8) {
                Spacer()
                Button("Got it") { model.addedExtension = nil }.keyboardShortcut(.cancelAction)
                Button("Pin to Address Bar") { model.send("extension.pin", id: item.id, ["pinned": "true"]); model.addedExtension = nil }
                    .keyboardShortcut(.defaultAction)
            }.controlSize(.small)
        }.padding(14).frame(width: 290)
    }
}
