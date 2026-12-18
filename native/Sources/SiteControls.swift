import SwiftUI

// Explicit alias selects the property wrapper on SDKs that also export a State macro.
private typealias ViewState<Value> = SwiftUI.State<Value>

struct SidebarAddressBar: View {
    @ObservedObject var model: BrowserModel
    @ViewState<String?> private var copiedURL = nil
    @ViewState<Bool> private var addressHovered = false
    var body: some View {
        HStack(spacing: 1) {
            Button(action: model.search) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(.secondary)
                    // Keep the start of the site name readable ("edgeframe.li…", not "edge…e.live"),
                    // and shrink a little before cutting anything off.
                    Text(model.displayAddress).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.tail)
                        .minimumScaleFactor(0.85).layoutPriority(1)
                    Spacer(minLength: 0)
                }.padding(.horizontal, 11).frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
                    .background(addressHovered ? model.wash : .clear, in: RoundedRectangle(cornerRadius: 10)).contentShape(Rectangle())
            }.buttonStyle(SidebarImmediateButtonStyle()).onHover { addressHovered = $0 }
                .accessibilityLabel("Edit address").help(model.address+" · ⌘L")
            ForEach(model.pinnedExtensionItems) { item in ExtensionIconButton(model: model, item: item) }
            AddressAction(icon: copiedURL == model.address ? "checkmark" : "link", title: copiedURL == model.address ? "Link copied" : "Copy link", wash: model.wash) {
                model.send("copy"); copiedURL = model.address
            }
            AddressAction(icon: "slider.horizontal.3", title: "Site controls", wash: model.wash, selected: model.siteControlsOpen) {
                model.send("site.controls")
            }.popover(isPresented: $model.siteControlsOpen, arrowEdge: .trailing) {
                SiteControlsPanel(model: model)
            }
            .background {
                Color.clear.popover(isPresented: Binding(get: { model.addedExtension != nil && !model.siteControlsOpen }, set: { if !$0 { model.addedExtension = nil } }), arrowEdge: .trailing) {
                    if let item = model.addedExtension { ExtensionAddedCallout(model: model, item: item) }
                }
            }
        }.padding(.trailing, 5).derivativeGlass(model, radius: 12, kind: .control)
            .popover(isPresented: Binding(get: { model.extensionPopupID != nil && model.extensionPopupAnchor == "address" },
                                          set: { if !$0 { model.send("extension.close") } }), arrowEdge: .trailing) {
                ExtensionPopupView(model: model)
            }
            .task(id: copiedURL) {
                guard copiedURL != nil else { return }
                do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
                copiedURL = nil
            }
    }
}
private struct AddressAction: View {
    let icon: String
    let title: String
    let wash: Color
    var selected = false
    let action: () -> Void
    @ViewState<Bool> private var hovered = false
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 14, weight: .medium))
                .frame(width: 28, height: 28).contentShape(RoundedRectangle(cornerRadius: 7))
                .background(hovered || selected ? wash : .clear, in: RoundedRectangle(cornerRadius: 7))
        }.buttonStyle(.plain).accessibilityLabel(title).help(title)
            .onHover { hovered = $0 }.animation(.easeOut(duration: 0.12), value: hovered)
    }
}
/// Arc-style site panel: quick actions on top, this tab's settings as rows,
/// and the connection status with a "more" menu at the bottom.
private struct SiteControlsPanel: View {
    @ObservedObject var model: BrowserModel
    private var zoom: Int { model.pageZoom }
    @ViewState<Bool> private var muted = false
    @ViewState<Bool> private var copied = false
    private let zoomSteps = PageZoom.steps
    private var secure: Bool { URL(string: model.address)?.scheme == "https" }
    private func refresh() { model.pageZoom = Int(DerivativePageZoom()); muted = DerivativePageMuted() }
    private func setZoom(_ value: Int) { model.send("page.zoom", ["percent": String(value)]) }
    private func run(_ action: String) { model.siteControlsOpen = false; DispatchQueue.main.async { model.send(action) } }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                if let url = URL(string: model.address), SavedBrowserState.webURL(model.address) != nil {
                    ShareLink(item: url) { tileLabel("square.and.arrow.up") }.buttonStyle(.plain).help("Share").accessibilityLabel("Share page")
                } else { tile("square.and.arrow.up", "Share") {}.disabled(true).opacity(0.5) }
                tile(copied ? "checkmark" : "link", copied ? "Copied" : "Copy link") { model.send("copy"); copied = true }
                tile("text.magnifyingglass", "Find in page (⌘F)") { run("command.find") }
                tile("hammer", "Developer tools") { run("devtools.open") }
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("This tab").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                row(icon: "plus.magnifyingglass", title: "Page zoom", detail: zoom == 100 ? "Default" : "\(zoom)%") {
                    HStack(spacing: 0) {
                        Button { setZoom(zoomSteps.last(where: { $0 < zoom }) ?? 25) } label: { Image(systemName: "minus").frame(width: 26, height: 26) }
                            .disabled(zoom <= 25).accessibilityLabel("Zoom out")
                        Button { setZoom(100) } label: { Text("\(zoom)%").font(.system(size: 11, weight: .medium)).monospacedDigit().frame(width: 42, height: 26) }
                            .help("Reset zoom").accessibilityLabel("Reset zoom, currently \(zoom) percent")
                        Button { setZoom(zoomSteps.first(where: { $0 > zoom }) ?? 300) } label: { Image(systemName: "plus").frame(width: 26, height: 26) }
                            .disabled(zoom >= 300).accessibilityLabel("Zoom in")
                    }.background(model.wash, in: RoundedRectangle(cornerRadius: 8))
                }
                row(icon: muted ? "speaker.slash.fill" : "speaker.wave.2.fill", title: "Sound", detail: muted ? "Muted" : "On") {
                    Toggle("Mute current tab", isOn: Binding(get: { !muted }, set: { on in muted = !on; model.send("page.mute", ["muted": String(!on)]) }))
                        .labelsHidden().toggleStyle(.switch).controlSize(.mini).accessibilityLabel("Mute current tab")
                }
            }
            if SitePermission.origin(model.address) != nil {
                VStack(alignment: .leading, spacing: 10) {
                    Text("This site").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    ForEach(SitePermission.kinds.filter { $0.key != "clipboard" || model.sitePermission("clipboard") != "ask" }, id: \.key) { kind in
                        let value = model.sitePermission(kind.key)
                        let popups = kind.key == "popups"
                        row(icon: kind.icon, title: kind.title, detail: popups ? (value == "allow" ? "Allowed" : model.blockedPopups > 0 ? "Blocked \(model.blockedPopups) on this page" : "Blocked") : value == "allow" ? "Allowed" : value == "block" ? "Blocked" : "Ask first") {
                            Menu {
                                if !popups { Button { model.send("site.permission", ["kind": kind.key, "value": "ask"]) } label: { if value == "ask" { Label("Ask first", systemImage: "checkmark") } else { Text("Ask first") } } }
                                Button { model.send("site.permission", ["kind": kind.key, "value": "allow"]) } label: { if value == "allow" { Label("Allow", systemImage: "checkmark") } else { Text("Allow") } }
                                Button { model.send("site.permission", ["kind": kind.key, "value": popups ? "ask" : "block"]) } label: { if value == "block" || (popups && value != "allow") { Label("Block", systemImage: "checkmark") } else { Text("Block") } }
                            } label: { Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).frame(width: 24, height: 24).background(model.wash, in: RoundedRectangle(cornerRadius: 7)) }
                                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("\(kind.title) permission")
                        }
                    }
                }
            }
            if model.store.space.id != "private" { SiteControlsExtensions(model: model) }
            Divider().opacity(0.3)
            HStack {
                Label(secure ? "Secure" : "Not secure", systemImage: secure ? "lock.fill" : "lock.open")
                    .font(.system(size: 11, weight: .medium)).padding(.horizontal, 9).padding(.vertical, 6)
                    .background(model.wash, in: RoundedRectangle(cornerRadius: 8))
                    .foregroundStyle(secure ? model.ink : Color.orange)
                    .help(secure ? "This page uses an encrypted HTTPS connection." : "This page isn't encrypted. Don't enter passwords or card details.")
                Spacer()
                Menu {
                    Button("Reload page") { run("command.reload") }
                    Button("Copy link") { model.send("copy") }
                    Button("Reset permissions for this site") { model.send("site.permissions.reset") }
                    Divider()
                    Button("Privacy settings…") { model.settingsSection = "Privacy"; run("settings") }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 12, weight: .semibold)).frame(width: 28, height: 28).background(model.wash, in: Circle())
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("More site options")
            }
        }.padding(14).frame(width: 268).foregroundStyle(model.ink).derivativeGlass(model, radius: 16, kind: .panel)
            .buttonStyle(.plain).preferredColorScheme(model.dark ? .dark : .light)
            .onAppear { refresh(); model.send("page.blur") }.onDisappear { model.send("page.focus") }
            .onChange(of: model.store.state.activeTabId) { _, _ in refresh() }
            .onChange(of: model.address) { _, _ in refresh(); copied = false }
            .task(id: copied) { guard copied else { return }; try? await Task.sleep(for: .seconds(1.5)); copied = false }
    }
    private func tileLabel(_ icon: String) -> some View {
        Image(systemName: icon).font(.system(size: 15, weight: .medium)).frame(maxWidth: .infinity, minHeight: 42)
            .background(model.wash, in: RoundedRectangle(cornerRadius: 10)).contentShape(RoundedRectangle(cornerRadius: 10))
    }
    private func tile(_ icon: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { tileLabel(icon) }.buttonStyle(.plain).help(title).accessibilityLabel(title)
    }
    private func row<Control: View>(icon: String, title: String, detail: String, @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 12, weight: .medium)).frame(width: 30, height: 30).background(model.wash, in: Circle())
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 12, weight: .medium))
                Text(detail).font(.system(size: 10)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 6)
            control()
        }
    }
}
