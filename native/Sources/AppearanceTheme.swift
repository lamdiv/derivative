import AppKit
import SwiftUI

private func tone(_ hex: UInt32) -> Color {
    Color(red: Double((hex >> 16) & 255)/255, green: Double((hex >> 8) & 255)/255, blue: Double(hex & 255)/255)
}

struct SpacePalette: Identifiable {
    let id: String
    let name: String
    let accent: Color
    let light: Color
    let dark: Color
    let lightSidebar: Color
    let darkSidebar: Color
    func surface(dark: Bool) -> Color { dark ? self.dark : light }
    func sidebar(dark: Bool) -> Color { dark ? darkSidebar : lightSidebar }
    // Vivid carries the Space color into the window frame and sidebar, the way
    // Arc tints its chrome. The webpage itself always stays neutral.
    func surface(dark: Bool, vivid: Bool) -> Color { vivid ? mix(surface(dark: dark), dark ? 0.20 : 0.20) : surface(dark: dark) }
    func sidebar(dark: Bool, vivid: Bool) -> Color { vivid ? mix(sidebar(dark: dark), dark ? 0.32 : 0.34) : sidebar(dark: dark) }
    private func mix(_ base: Color, _ amount: CGFloat) -> Color {
        guard let from = NSColor(base).usingColorSpace(.sRGB), let to = NSColor(accent).usingColorSpace(.sRGB),
              let blended = from.blended(withFraction: amount, of: to) else { return base }
        return Color(nsColor: blended)
    }
    // Neutral reading surfaces keep the webpage in focus. Space color lives in
    // the sidebar's subtle tint and small accents rather than a full color wash.
    static let all: [SpacePalette] = [
        .init(id: "lavender", name: "Lilac", accent: tone(0xA390C5), light: tone(0xFAF9FC), dark: tone(0x303036), lightSidebar: tone(0xEFEDF3), darkSidebar: tone(0x3C3943)),
        .init(id: "mint", name: "Mint", accent: tone(0x79A48F), light: tone(0xF9FBFA), dark: tone(0x2F3332), lightSidebar: tone(0xEAF0ED), darkSidebar: tone(0x37413D)),
        .init(id: "peach", name: "Peach", accent: tone(0xC39C83), light: tone(0xFCFAF8), dark: tone(0x34312F), lightSidebar: tone(0xF3ECE6), darkSidebar: tone(0x433D38)),
        .init(id: "blue", name: "Sky", accent: tone(0x8BABC7), light: tone(0xF9FAFC), dark: tone(0x303238), lightSidebar: tone(0xEBEFF4), darkSidebar: tone(0x383E48)),
        .init(id: "blush", name: "Rose", accent: tone(0xC097AC), light: tone(0xFCF9FA), dark: tone(0x343034), lightSidebar: tone(0xF3EAEE), darkSidebar: tone(0x433A40)),
        .init(id: "butter", name: "Butter", accent: tone(0xB5A16D), light: tone(0xFCFBF8), dark: tone(0x34332E), lightSidebar: tone(0xF2EFE5), darkSidebar: tone(0x434035)),
        .init(id: "cloud", name: "Cloud", accent: tone(0x96A3B4), light: tone(0xFAFBFC), dark: tone(0x303237), lightSidebar: tone(0xEDEFF2), darkSidebar: tone(0x3B3F46))
    ]
    static func named(_ id: String) -> SpacePalette { all.first { $0.id == id } ?? all[0] }
}

/// Code-drawn preview: no extra webviews, screenshot files, or blur layers.
struct AppearancePreview: View {
    let palette: SpacePalette
    let dark: Bool
    var body: some View {
        HStack(spacing: 5) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 3) { ForEach(0..<3) { _ in Circle().fill(.primary.opacity(0.22)).frame(width: 3, height: 3) } }
                HStack(spacing: 3) { ForEach(0..<3) { _ in RoundedRectangle(cornerRadius: 3).fill(.white.opacity(0.35)).frame(height: 11) } }
                RoundedRectangle(cornerRadius: 3).fill(.white.opacity(0.45)).frame(height: 7)
                RoundedRectangle(cornerRadius: 3).fill(.primary.opacity(0.08)).frame(height: 5).padding(.trailing, 7)
                Spacer(minLength: 0)
            }.padding(7).frame(width: 48).background(palette.sidebar(dark: dark), in: RoundedRectangle(cornerRadius: 7))
            VStack(spacing: 5) {
                Spacer(minLength: 0)
                Image(systemName: "sparkle").font(.system(size: 15, weight: .light)).foregroundStyle(palette.accent)
                Capsule().fill(.primary.opacity(0.09)).frame(width: 32, height: 4)
                Spacer(minLength: 0)
            }.frame(maxWidth: .infinity).background(dark ? .white.opacity(0.025) : .white.opacity(0.65), in: RoundedRectangle(cornerRadius: 7))
        }.padding(6).frame(height: 76).background(palette.surface(dark: dark), in: RoundedRectangle(cornerRadius: 11))
            .environment(\.colorScheme, dark ? .dark : .light).accessibilityHidden(true)
    }
}
