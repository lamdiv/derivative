import AppKit
import SwiftUI

/// "Save password?" after signing in, like Chrome's key bubble. Only the site and
/// username reach this side; the password stays in the browser engine (Browser.mm).
struct PasswordOffer: Equatable {
    let token: String
    let space: String
    let origin: String
    let username: String
    let update: Bool
    var saved = false
}

/// Sites the person said never to save passwords for, per Space, kept with the
/// rest of the browser's data (Password Never Save.json).
@MainActor enum PasswordNeverList {
    static var directory: URL?
    private static var file: URL? { directory?.appendingPathComponent("Password Never Save.json") }
    private static func load() -> [String: [String]] {
        guard let file, let data = try? Data(contentsOf: file) else { return [:] }
        return (try? JSONDecoder().decode([String: [String]].self, from: data)) ?? [:]
    }
    static func contains(space: String, origin: String) -> Bool { load()[space]?.contains(origin) ?? false }
    static func add(space: String, origin: String) {
        guard let file else { return }
        var all = load(); var list = all[space] ?? []
        guard !list.contains(origin) else { return }
        list.append(origin); all[space] = list
        try? JSONEncoder().encode(all).write(to: file, options: .atomic)
    }
}

/// Lets clicks through everywhere except on the card itself.
@MainActor final class PasswordPromptHost: NSHostingView<PasswordPromptView> {
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard rootView.model.passwordOffer != nil, let hit = super.hitTest(point), hit !== self else { return nil }
        return hit
    }
}

struct PasswordPromptView: View {
    @ObservedObject var model: BrowserModel
    var body: some View {
        ZStack(alignment: .topTrailing) {
            if let offer = model.passwordOffer {
                card(offer).transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: model.passwordOffer)
    }

    private func card(_ offer: PasswordOffer) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: offer.saved ? "checkmark.circle.fill" : "key.fill").font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(offer.saved ? Color.green : model.accent)
                    .frame(width: 32, height: 32).background(model.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 2) {
                    Text(offer.saved ? "Password saved" : offer.update ? "Update saved password?" : "Save password?").font(.system(size: 13, weight: .semibold))
                    Text(SavedBrowserState.displayAddress(offer.origin)).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                Button { answer(offer, 0) } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).frame(width: 20, height: 20) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help("Not now").accessibilityLabel("Not now")
            }
            if !offer.saved {
                VStack(alignment: .leading, spacing: 6) {
                    row("person", offer.username.isEmpty ? "No username" : offer.username)
                    row("lock", String(repeating: "•", count: 10))
                }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(model.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: 9))
                HStack(spacing: 8) {
                    if !offer.update {
                        Button("Never for this site") { PasswordNeverList.add(space: offer.space, origin: offer.origin); answer(offer, 2) }
                            .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(offer.update ? "Update" : "Save") { save(offer) }
                        .buttonStyle(.borderedProminent).tint(model.accent).controlSize(.small).keyboardShortcut(.defaultAction)
                        .accessibilityIdentifier("save-password")
                }
            }
        }
        .padding(14).frame(width: 300)
        .derivativeGlass(model, radius: 16, kind: .panel, elevated: true)
        .padding(.top, 12).padding(.trailing, 12)
    }

    private func row(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 14)
            Text(text).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
        }
    }
    private func save(_ offer: PasswordOffer) { offer.token.withCString { DerivativePasswordAnswer($0, 1) } }
    private func answer(_ offer: PasswordOffer, _ choice: Int32) {
        if !offer.saved { offer.token.withCString { DerivativePasswordAnswer($0, choice) } }
        if model.passwordOffer?.token == offer.token { model.passwordOffer = nil }
    }
}

@_cdecl("DerivativePasswordNeverSave") @MainActor func passwordNeverSave(_ space: UnsafePointer<CChar>, _ origin: UnsafePointer<CChar>) -> Bool {
    PasswordNeverList.contains(space: String(cString: space), origin: String(cString: origin))
}
@_cdecl("DerivativePasswordOffer") @MainActor func passwordOffer(_ token: UnsafePointer<CChar>, _ space: UnsafePointer<CChar>, _ origin: UnsafePointer<CChar>, _ username: UnsafePointer<CChar>, _ update: Bool) {
    guard let model = currentController?.model else { String(cString: token).withCString { DerivativePasswordAnswer($0, 0) }; return }
    // A newer offer replaces an unanswered one.
    if let old = model.passwordOffer, !old.saved { old.token.withCString { DerivativePasswordAnswer($0, 0) } }
    let offer = PasswordOffer(token: String(cString: token), space: String(cString: space), origin: String(cString: origin), username: String(cString: username), update: update)
    model.passwordOffer = offer
    // Like Chrome's bubble, it doesn't wait forever.
    DispatchQueue.main.asyncAfter(deadline: .now() + 45) { [weak model] in
        guard let model, model.passwordOffer?.token == offer.token, model.passwordOffer?.saved == false else { return }
        offer.token.withCString { DerivativePasswordAnswer($0, 0) }; model.passwordOffer = nil
    }
}
@_cdecl("DerivativePasswordSaved") @MainActor func passwordSaved(_ token: UnsafePointer<CChar>, _ saved: Bool) {
    guard let model = currentController?.model, model.passwordOffer?.token == String(cString: token) else { return }
    if !saved { model.passwordOffer = nil; model.error = "Couldn't save the password. Please try again."; return }
    model.passwordOffer?.saved = true
    let token = String(cString: token)
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak model] in if model?.passwordOffer?.token == token { model?.passwordOffer = nil } }
}
