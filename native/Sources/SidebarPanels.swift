import SwiftUI

/// A sidebar row: a tab, or the split group standing where its anchor tab sits.
struct SidebarRow: Identifiable { var id: String; var tab: BrowserTab? }
/// Rows for one sidebar section, keeping the split group in place instead of
/// moving it to the top. The group sits where the split's anchor (the tab you
/// were on) sits.
@MainActor func sidebarRows(_ model: BrowserModel, _ belongs: (BrowserTab) -> Bool) -> [SidebarRow] {
    let split = model.splitIDs
    let anchor = model.store.state.tabs.first { $0.id == split.first }
    let hostsSplit = split.count == 2 && anchor.map(belongs) == true
    var rows: [SidebarRow] = [], placed = false
    for tab in model.store.currentTabs where tab.favoriteId == nil && belongs(tab) {
        if split.contains(tab.id) {
            if hostsSplit && tab.id == anchor?.id { rows.append(SidebarRow(id: "split:"+split.joined(separator: "+"))); placed = true }
            continue
        }
        rows.append(SidebarRow(id: tab.id, tab: tab))
    }
    if hostsSplit && !placed { rows.insert(SidebarRow(id: "split:"+split.joined(separator: "+")), at: 0) }
    return rows
}
struct NativeSplitGroup: View {
    @ObservedObject var model: BrowserModel
    @SidebarRowState<String?> private var hoveredID = nil
    @State private var groupHovered = false
    var body: some View {
        HStack(spacing: 2) {
            ForEach(model.splitIDs, id: \.self) { id in
                if let tab = model.store.state.tabs.first(where: { $0.id == id }) {
                    Button { model.selectTab(id) } label: {
                        HStack(spacing: 6) {
                            SiteIcon(url: tab.url, title: tab.title); Text(tab.title).font(.system(size: 11)).lineLimit(1); Spacer(minLength: 0)
                            if hoveredID == id {
                                // Closes this tab, like the × on any other tab row. The other tab stays open on its own.
                                Button { model.closeTab(id) } label: {
                                    Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(.secondary)
                                        .frame(width: 18, height: 18).background(model.wash, in: Circle()).contentShape(Circle())
                                }.buttonStyle(.plain).help("Close tab").accessibilityLabel("Close \(tab.title)")
                            }
                        }
                            .padding(.leading, 9).padding(.trailing, hoveredID == id ? 5 : 9).padding(.vertical, 9).frame(maxWidth: .infinity).contentShape(Rectangle())
                            .background(model.wash.opacity(model.store.state.activeTabId == id ? 1 : (hoveredID == id ? 0.65 : 0)), in: RoundedRectangle(cornerRadius: 8))
                    }.buttonStyle(SidebarImmediateButtonStyle()).accessibilityLabel("Focus split tab \(tab.title)")
                        .onHover { inside in if inside { hoveredID = id } else if hoveredID == id { hoveredID = nil } }
                }
            }
        }.sidebarItemGlass(model, radius: 10)
            .onHover { inside in withAnimation(.easeOut(duration: 0.12)) { groupHovered = inside } }
            .contextMenu {
                Button("Separate tabs") { model.send("split.close") }
                ForEach(model.splitIDs, id: \.self) { id in if let tab = model.store.state.tabs.first(where: { $0.id == id }) { Button("Close \(tab.title)") { model.closeTab(id) } } }
            }
    }
}
/// Arc-style download bulletin: a small card that rises above the sidebar
/// footer when a download starts, tracks progress, and fades after it ends.
struct DownloadToast: View {
    @ObservedObject var model: BrowserModel
    let item: BrowserDownload
    private var live: BrowserDownload { model.downloads.first { $0.id == item.id } ?? item }
    var body: some View {
        let current = live
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(model.accent.opacity(0.18)).frame(width: 32, height: 32)
                Image(systemName: current.status == "completed" ? "checkmark" : current.status == "progressing" ? "arrow.down" : "exclamationmark")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(model.accent)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(current.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                if current.status == "progressing" {
                    ProgressView(value: current.total > 0 ? current.received/current.total : nil).controlSize(.mini).tint(model.accent)
                } else {
                    Text(current.status == "completed" ? "Downloaded · click to open" : current.status.capitalized)
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            Button { withAnimation(.easeOut(duration: 0.15)) { model.downloadToast = nil } } label: {
                Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)).frame(width: 20, height: 20).contentShape(Rectangle())
            }.foregroundStyle(.secondary).accessibilityLabel("Dismiss download notice")
        }
        .padding(10).foregroundStyle(model.ink)
        .derivativeGlass(model, radius: 12, kind: .panel, elevated: true)
        .contentShape(RoundedRectangle(cornerRadius: 12))
        .onTapGesture {
            if current.status == "completed" { model.send("download.open", id: current.id); model.downloadToast = nil }
            else { model.downloadsExpanded = true }
        }
        .accessibilityElement(children: .combine).accessibilityLabel("Download \(current.name), \(current.status)")
    }
}
struct SidebarDownloads: View {
    @ObservedObject var model: BrowserModel
    var body: some View {
        Button { model.downloadsExpanded.toggle() } label: {
            Image(systemName: "arrow.down.circle")
                .font(.system(size: 14, weight: .medium))
                .frame(width: 28, height: 28)
                .background(model.downloadsExpanded ? model.wash : .clear, in: RoundedRectangle(cornerRadius: 8))
                .overlay(alignment: .topTrailing) {
                    if model.downloads.contains(where: { $0.status == "progressing" }) {
                        Circle().fill(model.accent).frame(width: 5, height: 5).padding(3)
                    }
                }
        }.help("Downloads")
            .onHover { model.hoverDownloads($0) }
            .accessibilityLabel(model.downloadsExpanded ? "Collapse downloads" : "Expand downloads")
            .popover(isPresented: $model.downloadsExpanded, arrowEdge: .bottom) {
                panel.onHover { model.hoverDownloads($0) }
            }
    }
    private var panel: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Downloads").font(.system(size: 14, weight: .semibold))
                Spacer()
                Button { model.downloadsExpanded = false } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).frame(width: 24, height: 24)
                        .background(model.wash, in: Circle())
                }.accessibilityLabel("Close downloads")
            }
            if model.downloads.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "tray").font(.system(size: 25, weight: .light)).foregroundStyle(model.accent)
                    Text("No downloads yet").font(.system(size: 12, weight: .medium))
                    Text("Files you download will appear here.").font(.system(size: 11)).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity).padding(.vertical, 25)
            } else {
                ScrollView {
                    VStack(spacing: 7) {
                        ForEach(model.downloads) { item in
                            HStack(spacing: 10) {
                                Image(systemName: "doc").font(.system(size: 18)).foregroundStyle(model.accent)
                                    .frame(width: 30, height: 34)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                                    if item.status == "progressing" { ProgressView(value: item.total > 0 ? item.received/item.total : nil).controlSize(.mini) }
                                    else { Text(item.status.capitalized).font(.system(size: 10)).foregroundStyle(.secondary) }
                                }
                                Spacer(minLength: 0)
                                if item.status == "completed" {
                                    Button { model.send("download.open", id: item.id) } label: { Image(systemName: "arrow.up.right") }.help("Open download").accessibilityLabel("Open download \(item.name)")
                                    Button { model.send("download.reveal", id: item.id) } label: { Image(systemName: "folder") }.help("Show in Finder").accessibilityLabel("Show \(item.name) in Finder")
                                } else if item.status == "progressing" { Button { model.send("download.cancel", id: item.id) } label: { Image(systemName: "xmark") }.help("Cancel download").accessibilityLabel("Cancel download \(item.name)") }
                            }.font(.system(size: 12)).padding(10).background(model.wash, in: RoundedRectangle(cornerRadius: 11))
                        }
                    }
                }.frame(height: min(330, CGFloat(model.downloads.count)*64)).scrollIndicators(.hidden)
            }
        }.padding(16).frame(width: 320)
            .foregroundStyle(model.ink).derivativeGlass(model, radius: 14, kind: .panel)
            .buttonStyle(.plain).preferredColorScheme(model.dark ? .dark : .light)
    }
}
