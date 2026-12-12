import SwiftUI
import AppKit

let browserShortcuts: [(String, String)] = [
    ("New tab", "⌘ T"), ("Edit address", "⌘ L"), ("Show / hide sidebar", "⌘ S"),
    ("Close tab", "⌘ W"), ("Reopen closed tab", "⇧ ⌘ T"), ("New private tab", "⇧ ⌘ N"), ("Pin / unpin tab", "⌘ D"),
    ("Copy page URL", "⇧ ⌘ C"), ("Reload", "⌘ R"), ("Reload without cache", "⇧ ⌘ R"),
    ("Zoom in / out", "⌘ + / −"), ("Actual size", "⌘ 0"),
    ("Recent tabs", "⌃ Tab"), ("Previous recent tab", "⇧ ⌃ Tab"),
    ("Previous / next tab", "⌥ ⌘ ↑ / ↓"), ("Previous / next Space", "⌥ ⌘ ← / →"),
    ("Switch to Space 1–9", "⌃ 1–9"), ("Switch to tab 1–8 / last", "⌘ 1–8 / 9"),
    ("Back / forward", "⌘ [ / ]"), ("Find in page", "⌘ F"), ("Next / previous match", "⌘ G / ⇧ ⌘ G"), ("Settings", "⌘ ,")
]
struct SettingsView: View {
    @ObservedObject var model: BrowserModel
    @State private var query = ""
    /// Sidebar sections, with the words a search should find them by.
    private let sections: [(title: String, icon: String, keywords: String)] = [
        ("General", "gearshape", "search engine google duckduckgo default browser links"),
        ("Tabs", "square.on.square", "archive sleep restore pick up where you left off closed split session"),
        ("Appearance", "paintpalette", "theme light dark system color vivid soft intensity sidebar position width behavior float"),
        ("Spaces", "square.stack", "space rename color delete new"),
        ("Privacy", "hand.raised", "passwords private browsing clear history cache cookies data sign-ins security permissions camera microphone location notifications pop-ups popups"),
        ("Import", "tray.and.arrow.down", "import bookmarks history passwords chrome firefox safari arc brave"),
        ("Downloads", "arrow.down.circle", "downloads files finder"),
        ("Shortcuts", "command", "keyboard shortcuts keys"),
        ("About", "info.circle", "version updates check automatic install about"),
    ]
    private var visibleSections: [(title: String, icon: String, keywords: String)] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return sections }
        return sections.filter { $0.title.localizedCaseInsensitiveContains(q) || $0.keywords.localizedCaseInsensitiveContains(q) }
    }
    var body: some View {
        HStack(spacing: 0) {
            // Sidebar navigation, like System Settings.
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    NativeBrand().scaleEffect(0.42).frame(width: 26, height: 26).foregroundStyle(model.accent)
                    Text("Settings").font(.system(size: 15, weight: .semibold))
                }.padding(.horizontal, 6).padding(.bottom, 10)
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(.secondary)
                    TextField("Search", text: $query).textFieldStyle(.plain).font(.system(size: 12))
                        .onSubmit { if let first = visibleSections.first { model.settingsSection = first.title } }
                        .accessibilityLabel("Search settings")
                }.padding(.horizontal, 9).padding(.vertical, 7).background(model.wash.opacity(0.6), in: RoundedRectangle(cornerRadius: 8)).padding(.bottom, 8)
                ForEach(visibleSections, id: \.title) { section in
                    let selected = model.settingsSection == section.title
                    Button { model.settingsSection = section.title } label: {
                        HStack(spacing: 9) {
                            Image(systemName: section.icon).font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(selected ? .white : model.accent)
                                .frame(width: 22, height: 22).background(selected ? model.accent : model.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
                            Text(section.title).font(.system(size: 12, weight: selected ? .semibold : .regular))
                            Spacer(minLength: 0)
                        }.padding(.horizontal, 6).padding(.vertical, 5).frame(maxWidth: .infinity, alignment: .leading)
                            .background(selected ? model.wash : .clear, in: RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle())
                    }.accessibilityLabel(section.title+" settings").accessibilityValue(selected ? "Selected" : "")
                }
                if visibleSections.isEmpty { Text("No matches").font(.system(size: 11)).foregroundStyle(.secondary).padding(8) }
                Spacer(minLength: 0)
            }.padding(14).frame(width: 196).frame(maxHeight: .infinity, alignment: .top)
                .background(model.wash.opacity(0.35))
            Divider().opacity(0.3)
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Spacer()
                    Button { model.send("overlay.close") } label: {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).frame(width: 26, height: 26).background(model.wash, in: Circle())
                    }.accessibilityLabel("Close settings").help("Close (Esc)")
                }.padding(.top, 14).padding(.horizontal, 16)
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        switch model.settingsSection {
                        case "Import": ImportSettingsView(model: model)
                        case "Appearance": appearance
                        case "Spaces": spaces
                        case "Tabs": tabs
                        case "Privacy": privacy
                        case "Downloads": downloads
                        case "Shortcuts": shortcuts
                        case "About": about
                        default: general
                        }
                    }.padding(.horizontal, 26).padding(.bottom, 24).frame(maxWidth: .infinity, alignment: .leading)
                }.scrollIndicators(.automatic).id(model.settingsSection)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .buttonStyle(SidebarImmediateButtonStyle()).foregroundStyle(model.ink)
            .derivativeGlass(model, radius: 20, kind: .panel, elevated: true)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .preferredColorScheme(model.dark ? .dark : .light).onExitCommand { model.send("overlay.close") }
    }
    /// One settings row: an icon tile, a title with a one-line hint, and the control on the right.
    private func row<Control: View>(_ icon: String, _ title: String, hint: String? = nil, @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 11) {
            Image(systemName: icon).font(.system(size: 11, weight: .semibold)).foregroundStyle(model.accent)
                .frame(width: 26, height: 26).background(model.accent.opacity(0.13), in: RoundedRectangle(cornerRadius: 7))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12, weight: .medium))
                if let hint { Text(hint).font(.system(size: 10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 12)
            control()
        }.padding(.vertical, 2)
    }
    /// A preference choice: segmented for a few short options, a menu otherwise.
    private func option(_ icon: String, _ title: String, hint: String? = nil, key: String, value: String, options: [(String, String)]) -> some View {
        row(icon, title, hint: hint) {
            let binding = Binding(get: { value }, set: { model.send("preferences", [key: $0]) })
            if options.count <= 4 && options.allSatisfy({ $0.1.count <= 9 }) && !options.contains(where: { $0.0 == "custom" }) {
                Picker(title, selection: binding) { ForEach(options, id: \.0) { Text($0.1).tag($0.0) } }
                    .pickerStyle(.segmented).labelsHidden().fixedSize().controlSize(.small)
            } else {
                Picker(title, selection: binding) { ForEach(options, id: \.0) { id, label in Text(label).tag(id).disabled(id == "custom") } }
                    .labelsHidden().frame(width: 165).controlSize(.small)
            }
        }
    }
    private func heading(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 20, weight: .semibold))
            Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            content()
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading).derivativeGlass(model, radius: 14, kind: .control)
    }

    private var appearance: some View {
        VStack(alignment: .leading, spacing: 16) {
            heading("Appearance", "Choose your light, then give each Space its own color.")
            HStack(spacing: 10) {
                appearanceChoice("system", title: "System", detail: "Follows your Mac")
                appearanceChoice("light", title: "Light", detail: "A little daylight")
                appearanceChoice("dark", title: "Dark", detail: "Soft after hours")
            }
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Color for "+model.store.space.name).font(.system(size: 12, weight: .medium))
                    Spacer()
                    Text(model.palette.name).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 9), count: 5), spacing: 9) {
                    ForEach(SpacePalette.all) { palette in
                        Button { model.send("space.color", id: model.store.space.id, ["color": palette.id]) } label: {
                            VStack(spacing: 7) {
                                RoundedRectangle(cornerRadius: 10).fill(palette.gradient(dark: model.dark, vivid: model.vivid))
                                    .frame(height: 44)
                                    .overlay(alignment: .bottomLeading) {
                                        Circle().fill(LinearGradient(colors: [palette.accent, palette.glow], startPoint: .topLeading, endPoint: .bottomTrailing))
                                            .frame(width: 14, height: 14).padding(7)
                                    }
                                    .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(model.store.space.color == palette.id ? palette.accent : .white.opacity(model.dark ? 0.06 : 0.5), lineWidth: model.store.space.color == palette.id ? 2 : 0.5) }
                                    .overlay { if model.store.space.color == palette.id { Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(model.ink) } }
                                Text(palette.name).font(.system(size: 10, weight: .medium))
                            }.padding(6).frame(maxWidth: .infinity)
                                .background(model.store.space.color == palette.id ? model.wash : .clear, in: RoundedRectangle(cornerRadius: 13))
                                .contentShape(RoundedRectangle(cornerRadius: 13))
                        }.accessibilityLabel(palette.name+" Space color").accessibilityValue(model.store.space.color == palette.id ? "Selected" : "")
                    }
                }
            }
            group("Color") {
                option("sparkles", "Intensity", hint: "Vivid tints the whole window with the Space color.", key: "colorIntensity", value: model.store.state.preferences.colorIntensity ?? "soft", options: [("soft", "Soft"), ("vivid", "Vivid")])
            }
            group("Sidebar") {
                option("sidebar.left", "Position", key: "sidebarSide", value: model.store.state.preferences.sidebarSide ?? "left", options: [("left", "Left"), ("right", "Right")])
                Divider().opacity(0.2)
                option("rectangle.lefthalf.inset.filled", "Behavior", key: "sidebarMode", value: model.effectiveSidebarMode, options: [("fixed", "Always visible"), ("hover", "Float on hover"), ("hidden", "Hidden")])
                Divider().opacity(0.2)
                option("arrow.left.and.right", "Width", key: "sidebarSize", value: model.store.state.preferences.customSidebarWidth == nil ? model.store.state.preferences.sidebarSize : "custom", options: (model.store.state.preferences.customSidebarWidth == nil ? [] : [("custom", "Custom")]) + [("compact", "Compact"), ("comfortable", "Comfortable"), ("wide", "Wide")])
                if let width = model.store.state.preferences.customSidebarWidth {
                    Text("Custom width: \(Int(width)) pt. Choose a preset to reset.").font(.system(size: 11)).foregroundStyle(.secondary)
                } else {
                    Text("Drag the sidebar’s inner edge to resize.").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
        }
    }
    private func appearanceChoice(_ id: String, title: String, detail: String) -> some View {
        let selected = model.store.state.preferences.theme == id
        return Button { model.send("preferences", ["theme": id]) } label: {
            VStack(alignment: .leading, spacing: 9) {
                ZStack {
                    AppearancePreview(palette: model.palette, dark: id == "dark" || (id == "system" && NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua))
                    if id == "system" { Image(systemName: "circle.lefthalf.filled").font(.system(size: 14)).padding(6).background(.ultraThinMaterial, in: Circle()).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing).padding(5) }
                }
                HStack { Text(title).font(.system(size: 12, weight: .semibold)); Spacer(); Image(systemName: selected ? "checkmark.circle.fill" : "circle").foregroundStyle(selected ? model.accent : model.ink.opacity(0.25)) }
                Text(detail).font(.system(size: 10)).foregroundStyle(.secondary)
            }.padding(9).frame(maxWidth: .infinity, alignment: .leading)
                .background(model.wash.opacity(selected ? 1 : 0.3), in: RoundedRectangle(cornerRadius: 15))
                .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(selected ? model.accent.opacity(0.65) : .clear, lineWidth: 1).allowsHitTesting(false))
                .contentShape(RoundedRectangle(cornerRadius: 15))
        }.accessibilityLabel(title+" appearance").accessibilityValue(selected ? "Selected" : "")
    }
    private var general: some View {
        VStack(alignment: .leading, spacing: 18) {
            heading("General", "The everyday things.")
            group("Browser") {
                DefaultBrowserRow(model: model)
                Divider().opacity(0.2)
                option("magnifyingglass", "Search engine", hint: "Used by ⌘T and the address bar.", key: "searchEngine", value: model.store.state.preferences.searchEngine, options: [("google", "Google"), ("duckduckgo", "DuckDuckGo")])
            }
        }
    }
    private var tabs: some View {
        VStack(alignment: .leading, spacing: 18) {
            heading("Tabs", "Keep the sidebar tidy without losing anything.")
            group("Tidying") {
                option("archivebox", "Archive unused Today tabs", hint: "Find them again by typing “archive” in ⌘T.", key: "archiveAfterHours", value: String(model.store.state.preferences.archiveAfterHours ?? 12), options: [("12", "12 hours"), ("24", "1 day"), ("168", "1 week"), ("0", "Never")])
                Divider().opacity(0.2)
                option("moon.zzz", "Sleep background tabs", hint: "Frees memory; a tab wakes when you open it.", key: "tabSleepMinutes", value: String(model.store.state.preferences.tabSleepMinutes ?? 30), options: [("15", "15 min"), ("30", "30 min"), ("120", "2 hours"), ("0", "Never")])
            }
            group("When you return") {
                row("arrow.counterclockwise", "Pick up where you left off", hint: "Restore tabs, split views, and recently closed tabs.") {
                    Toggle("Pick up where you left off", isOn: Binding(get: { model.store.state.preferences.restoreSession }, set: { model.send("preferences", ["restoreSession": String($0)]) }))
                        .labelsHidden().toggleStyle(.switch).controlSize(.small)
                }
            }
        }
    }
    private var privacy: some View {
        VStack(alignment: .leading, spacing: 18) {
            heading("Privacy", "Your data stays on this Mac, with sign-ins kept separate for each Space.")
            group("Private browsing") {
                row("eyeglasses", "Private tabs", hint: "Nothing is saved: no history, cookies, or logins. ⇧⌘N") {
                    Button("Open private tab") { model.send("overlay.close"); model.send("private.open") }.buttonStyle(.bordered).controlSize(.small)
                }
            }
            group("Passwords") {
                row("key", "Saved passwords", hint: "Encrypted on this Mac for "+model.store.space.name+".") {
                    HStack(spacing: 6) {
                        Button("Import…") { model.browserImport.spaceID = model.store.state.activeSpaceId; model.settingsSection = "Import" }
                            .accessibilityIdentifier("open-password-import")
                        Button("Manage…") { model.send("passwords", id: model.store.space.id) }
                            .accessibilityIdentifier("open-password-manager")
                    }.buttonStyle(.bordered).controlSize(.small)
                }
            }
            group("Site permissions") {
                let sites = permissionSites
                if sites.isEmpty {
                    Text("Sites ask before using your camera, microphone, location, or notifications, and pop-ups are blocked. Your answers show up here.")
                        .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(sites, id: \.id) { site in
                        HStack(spacing: 10) {
                            SiteIcon(url: site.origin, title: site.host, size: 18)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(site.host).font(.system(size: 12, weight: .medium)).lineLimit(1)
                                Text(site.summary).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(2)
                            }
                            Spacer(minLength: 8)
                            Button("Reset") { model.send("site.permissions.reset", ["space": site.space, "origin": site.origin]) }
                                .buttonStyle(.bordered).controlSize(.small).accessibilityLabel("Reset permissions for "+site.host)
                        }
                    }
                }
            }
            group("Browsing data") {
                row("trash", "Clear browsing data", hint: "You'll be asked to confirm.") {
                    HStack(spacing: 6) {
                        ForEach(["history", "cache", "cookies"], id: \.self) { target in
                            Button(target.capitalized) { model.send("clear.request", id: target) }.accessibilityLabel("Clear "+target)
                        }
                    }.buttonStyle(.bordered).controlSize(.small)
                }
            }
        }
    }
    private struct PermissionSite { let id, space, origin, host, summary: String }
    private var permissionSites: [PermissionSite] {
        _ = model.permissionsRevision
        var grouped: [String: [(String, String)]] = [:]
        for (key, value) in model.store.state.sitePermissions ?? [:] {
            let parts = key.split(separator: "|", maxSplits: 2).map(String.init); guard parts.count == 3 else { continue }
            grouped[parts[0] + "|" + parts[1], default: []].append((parts[2], value))
        }
        return grouped.keys.sorted().compactMap { key in
            let parts = key.split(separator: "|", maxSplits: 1).map(String.init); guard parts.count == 2 else { return nil }
            let spaceName = model.store.state.spaces.first { $0.id == parts[0] }?.name ?? parts[0]
            let titles = Dictionary(uniqueKeysWithValues: SitePermission.kinds.map { ($0.key, $0.title) })
            let choices = grouped[key]!.sorted { $0.0 < $1.0 }.map { (titles[$0.0] ?? $0.0) + ($0.1 == "allow" ? " allowed" : " blocked") }
            return PermissionSite(id: key, space: parts[0], origin: parts[1], host: (URL(string: parts[1])?.host ?? parts[1]) + " · " + spaceName, summary: choices.joined(separator: ", "))
        }
    }
    private var about: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                NativeBrand().scaleEffect(0.8).frame(width: 52, height: 52).foregroundStyle(model.accent)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Derivative").font(.system(size: 18, weight: .semibold))
                    Text("A little space for a curious internet.").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }.padding(.top, 4)
            group("Updates") { BrowserUpdateSettings() }
            HStack(spacing: 14) {
                Link("Website", destination: URL(string: "https://derivativebrowser.com/")!)
                Link("Source on GitHub", destination: URL(string: "https://github.com/lamdiv/derivative")!)
                Link("Report a problem", destination: URL(string: "https://github.com/lamdiv/derivative/issues")!)
            }.font(.system(size: 11)).foregroundStyle(model.accent)
        }
    }
    private func swatches(value: String, label: String, select: @escaping (String) -> Void) -> some View {
        HStack(spacing: 6) {
            ForEach(SpacePalette.all) { palette in
                Button { select(palette.id) } label: {
                    Circle().fill(LinearGradient(colors: [palette.accent, palette.glow], startPoint: .topLeading, endPoint: .bottomTrailing)).frame(width: 18, height: 18)
                        .overlay { if value == palette.id { Image(systemName: "checkmark").font(.system(size: 8, weight: .bold)).foregroundStyle(.black.opacity(0.7)) } }
                        .padding(3).contentShape(Circle())
                }.accessibilityLabel(palette.name+" for "+label).accessibilityValue(value == palette.id ? "Selected" : "").help(palette.name)
            }
        }
    }
    private var spaces: some View {
        VStack(alignment: .leading, spacing: 14) {
            heading("Spaces", "Each Space keeps its own website sign-ins, tabs, and color.")
            ForEach(model.store.state.spaces) { space in
                HStack(spacing: 10) {
                    SpaceGlyph(icon: space.icon).foregroundStyle(SpacePalette.named(space.color).accent).frame(width: 30, height: 30).background(model.wash, in: RoundedRectangle(cornerRadius: 9))
                    TextField("Space name", text: Binding(get: { model.store.state.spaces.first { $0.id == space.id }?.name ?? space.name }, set: { model.store.renameSpace(space.id, name: $0) }))
                        .textFieldStyle(.plain).font(.system(size: 12, weight: .medium)).padding(8).background(model.wash.opacity(0.5), in: RoundedRectangle(cornerRadius: 8)).accessibilityLabel("Rename "+space.name)
                    swatches(value: space.color, label: space.name) { model.send("space.color", id: space.id, ["color": $0]) }
                    Button { model.send("space.delete", id: space.id) } label: { Image(systemName: "trash").font(.system(size: 12)).frame(width: 26, height: 30) }
                        .disabled(model.store.state.spaces.count == 1 || model.store.state.tabs.contains { $0.spaceId == space.id }).help("Only empty Spaces can be deleted").accessibilityLabel("Delete "+space.name)
                }.padding(10).derivativeGlass(model, radius: 13, kind: .control)
            }
            group("A new Space") {
                HStack(spacing: 10) {
                    TextField("Name your Space", text: $model.newSpaceName).textFieldStyle(.plain).padding(9).background(model.wash, in: RoundedRectangle(cornerRadius: 8)).onSubmit(createSpace)
                    Button("Add Space", action: createSpace).buttonStyle(.bordered).controlSize(.small).disabled(model.newSpaceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                swatches(value: model.newSpaceColor, label: "new Space") { model.newSpaceColor = $0 }
            }
        }
    }
    private func createSpace() { model.store.createSpace(name: model.newSpaceName, color: model.newSpaceColor, icon: model.newSpaceColor == "blush" ? "✿" : model.newSpaceColor == "blue" ? "☁" : "✳"); model.newSpaceName = "" }
    private var shortcuts: some View {
        VStack(alignment: .leading, spacing: 14) {
            heading("Shortcuts", "Your everyday shortcuts, all in one place.")
            VStack(spacing: 0) {
                ForEach(browserShortcuts, id: \.0) { title, keys in
                    HStack {
                        Text(title).font(.system(size: 12)); Spacer()
                        Text(keys).font(.system(size: 11, weight: .medium, design: .monospaced)).padding(.horizontal, 8).padding(.vertical, 5).background(model.wash, in: RoundedRectangle(cornerRadius: 6))
                    }.padding(.vertical, 8)
                    if title != browserShortcuts.last?.0 { Divider().opacity(0.15) }
                }
            }.padding(.horizontal, 12)
        }
    }
    private var downloads: some View {
        VStack(alignment: .leading, spacing: 14) {
            heading("Downloads", "A little home for the things you keep.")
            if model.downloads.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "tray").font(.system(size: 30, weight: .light)).foregroundStyle(model.accent).frame(width: 65, height: 65).background(model.wash, in: RoundedRectangle(cornerRadius: 20))
                    Text("Nothing here just yet").font(.system(size: 14, weight: .medium))
                    Text("Downloaded files will appear here.").font(.system(size: 11)).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity).padding(.vertical, 45)
            }
            ForEach(model.downloads) { download in
                HStack(spacing: 12) {
                    Image(systemName: "arrow.down.doc").foregroundStyle(model.accent).frame(width: 30)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(download.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                        Text(download.status == "progressing" ? "\(Int(download.received/1024)) KB of \(Int(download.total/1024)) KB" : download.status.capitalized).font(.system(size: 10)).foregroundStyle(.secondary)
                        if download.status == "progressing" { ProgressView(value: download.total > 0 ? download.received/download.total : nil).controlSize(.small) }
                    }
                    Spacer()
                    if download.status == "completed" {
                        Button { model.send("download.reveal", id: download.id) } label: { Image(systemName: "folder") }.help("Show in Finder").accessibilityLabel("Show "+download.name+" in Finder")
                        Button { model.send("download.open", id: download.id) } label: { Image(systemName: "arrow.up.right") }.help("Open download").accessibilityLabel("Open "+download.name)
                    } else if download.status == "progressing" { Button { model.send("download.cancel", id: download.id) } label: { Image(systemName: "xmark") }.help("Cancel download").accessibilityLabel("Cancel "+download.name) }
                }.padding(12).derivativeGlass(model, radius: 12, kind: .control)
            }
        }
    }
}
struct RecentTabsView: View {
    @ObservedObject var model: BrowserModel
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Recent tabs").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).padding(8)
            ForEach(Array(model.recentIDs.enumerated()), id: \.element) { index, id in
                if let tab = model.store.state.tabs.first(where: { $0.id == id }) {
                    Button { model.selectTab(id) } label: { HStack(spacing: 12) { SiteIcon(url: tab.url, title: tab.title, size: 20); Text(tab.title).lineLimit(1); Spacer() }.padding(12).frame(maxWidth: .infinity, alignment: .leading).background(model.wash.opacity(index == model.recentIndex ? 1 : 0), in: RoundedRectangle(cornerRadius: 10)) }.buttonStyle(.plain)
                }
            }
        }.padding(12).foregroundStyle(model.ink).background(model.surface, in: RoundedRectangle(cornerRadius: 18)).preferredColorScheme(model.dark ? .dark : .light)
    }
}

struct PageErrorView: View {
    @ObservedObject var model: BrowserModel
    let id: String
    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "cloud").font(.system(size: 36, weight: .light)).foregroundStyle(model.accent)
            Text("A little trouble loading this page").font(.system(size: 19, weight: .medium)).multilineTextAlignment(.center)
            Text(model.store.state.tabs.first { $0.id == id }?.error ?? "Please try again.").font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("Try again") { model.send("tab.reload", id: id) }.buttonStyle(.bordered)
        }.padding(30).frame(maxWidth: .infinity, maxHeight: .infinity).background(model.surface).foregroundStyle(model.ink).preferredColorScheme(model.dark ? .dark : .light)
    }
}

/// Shows whether Derivative opens links from other apps, and offers to make it so.
struct DefaultBrowserRow: View {
    @ObservedObject var model: BrowserModel
    @State private var isDefault = DefaultBrowser.isCurrent
    @State private var asking = false
    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: "safari").font(.system(size: 11, weight: .semibold)).foregroundStyle(model.accent)
                .frame(width: 26, height: 26).background(model.accent.opacity(0.13), in: RoundedRectangle(cornerRadius: 7))
            VStack(alignment: .leading, spacing: 2) {
                Text("Default browser").font(.system(size: 12, weight: .medium))
                Text(isDefault ? "Links from other apps open in Derivative, in a peek card." : "Open links from Mail, Messages, and other apps in Derivative.")
                    .font(.system(size: 10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            if isDefault {
                Label("Default", systemImage: "checkmark.circle.fill").font(.system(size: 11, weight: .medium)).foregroundStyle(model.accent)
            } else {
                Button(asking ? "Waiting…" : "Make default") {
                    asking = true
                    DefaultBrowser.makeCurrent { ok in asking = false; isDefault = ok || DefaultBrowser.isCurrent }
                }.buttonStyle(.borderedProminent).tint(model.accent).controlSize(.small).disabled(asking)
                    .accessibilityLabel("Make Derivative your default browser")
            }
        }.padding(.vertical, 2)
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in isDefault = DefaultBrowser.isCurrent }
    }
}
enum DefaultBrowser {
    static var isCurrent: Bool {
        guard let app = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com/")!) else { return false }
        return Bundle(url: app)?.bundleIdentifier == Bundle.main.bundleIdentifier
    }
    /// macOS asks the person to confirm; the callback reports the final state.
    static func makeCurrent(_ done: @escaping @MainActor (Bool) -> Void) {
        let app = Bundle.main.bundleURL
        NSWorkspace.shared.setDefaultApplication(at: app, toOpenURLsWithScheme: "http") { first in
            NSWorkspace.shared.setDefaultApplication(at: app, toOpenURLsWithScheme: "https") { second in
                Task { @MainActor in done(first == nil && second == nil) }
            }
        }
    }
}
