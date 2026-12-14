import AppKit
import SwiftUI

private func tone(_ hex: UInt32) -> Color {
    Color(red: Double((hex >> 16) & 255)/255, green: Double((hex >> 8) & 255)/255, blue: Double(hex & 255)/255)
}

struct SpacePalette: Identifiable {
    let id: String
    let name: String
    let accent: Color
    /// Second hue the sidebar gradient drifts toward, the way Arc blends two colors.
    let glow: Color
    let light: Color
    let dark: Color
    let lightSidebar: Color
    let darkSidebar: Color
    /// Optional third color from the theme picker; the sidebar gradient ends on it.
    var third: Color? = nil
    // Dark mode is a calm near-neutral charcoal carrying only a hint of the
    // theme, so color reads as a mood rather than a wash.
    func surface(dark: Bool) -> Color { dark ? mix(tone(0x161619), self.dark, 0.30) : light }
    func sidebar(dark: Bool) -> Color { dark ? mix(tone(0x1D1D21), darkSidebar, 0.38) : lightSidebar }
    // Vivid pushes the Space color further into the window frame and sidebar.
    // The webpage itself always stays neutral.
    // Strength runs from 0 (Soft) to 1 (Vivid); the theme picker's slider sets anything between.
    func surface(dark: Bool, strength: CGFloat) -> Color { strength > 0 ? mix(surface(dark: dark), accent, (dark ? 0.06 : 0.14) * strength) : surface(dark: dark) }
    func sidebar(dark: Bool, strength: CGFloat) -> Color { strength > 0 ? mix(sidebar(dark: dark), accent, (dark ? 0.09 : 0.20) * strength) : sidebar(dark: dark) }
    /// The far end of the sidebar gradient.
    func sidebarGlow(dark: Bool, strength: CGFloat) -> Color { mix(sidebar(dark: dark, strength: strength), glow, dark ? 0.06 + 0.04 * strength : 0.24 + 0.08 * strength) }
    func sidebarThird(dark: Bool, strength: CGFloat) -> Color? { third.map { mix(sidebar(dark: dark, strength: strength), $0, dark ? 0.06 + 0.04 * strength : 0.24 + 0.08 * strength) } }
    func gradient(dark: Bool, strength: CGFloat) -> LinearGradient {
        LinearGradient(colors: [sidebar(dark: dark, strength: strength), sidebarGlow(dark: dark, strength: strength)] + (sidebarThird(dark: dark, strength: strength).map { [$0] } ?? []), startPoint: .topLeading, endPoint: .bottomTrailing)
    }
    func surface(dark: Bool, vivid: Bool) -> Color { surface(dark: dark, strength: vivid ? 1 : 0) }
    func sidebar(dark: Bool, vivid: Bool) -> Color { sidebar(dark: dark, strength: vivid ? 1 : 0) }
    func sidebarGlow(dark: Bool, vivid: Bool) -> Color { sidebarGlow(dark: dark, strength: vivid ? 1 : 0) }
    func gradient(dark: Bool, vivid: Bool) -> LinearGradient { gradient(dark: dark, strength: vivid ? 1 : 0) }
    /// "soft", "vivid", or a number from the picker's slider ("0.40").
    static func strength(_ intensity: String?) -> CGFloat {
        intensity == "vivid" ? 1 : intensity.flatMap { Double($0) }.map { CGFloat(min(1, max(0, $0))) } ?? 0
    }
    private func mix(_ base: Color, _ other: Color, _ amount: CGFloat) -> Color {
        guard let from = NSColor(base).usingColorSpace(.sRGB), let to = NSColor(other).usingColorSpace(.sRGB),
              let blended = from.blended(withFraction: amount, of: to) else { return base }
        return Color(nsColor: blended)
    }
    // Ids stay stable so saved Spaces keep their color; names and tones are new.
    static let all: [SpacePalette] = [
        .init(id: "lavender", name: "Lavender", accent: tone(0x8B5CF6), glow: tone(0xEC4899), light: tone(0xF6F2FF), dark: tone(0x1E1830), lightSidebar: tone(0xE6DCFF), darkSidebar: tone(0x2B2145)),
        .init(id: "blue", name: "Ocean", accent: tone(0x3B82F6), glow: tone(0x06B6D4), light: tone(0xF0F6FF), dark: tone(0x141B2B), lightSidebar: tone(0xD6E6FF), darkSidebar: tone(0x1B2944)),
        .init(id: "mint", name: "Mint", accent: tone(0x10B981), glow: tone(0x06B6D4), light: tone(0xF0FBF6), dark: tone(0x131F1B), lightSidebar: tone(0xD3F4E5), darkSidebar: tone(0x17312A)),
        .init(id: "aurora", name: "Aurora", accent: tone(0x14B8A6), glow: tone(0x8B5CF6), light: tone(0xEFFCFA), dark: tone(0x121E22), lightSidebar: tone(0xCCF4EE), darkSidebar: tone(0x173236)),
        .init(id: "midnight", name: "Midnight", accent: tone(0x6366F1), glow: tone(0x0EA5E9), light: tone(0xF2F3FF), dark: tone(0x12142A), lightSidebar: tone(0xDADDFF), darkSidebar: tone(0x1C2047)),
        .init(id: "blush", name: "Rose", accent: tone(0xEC4899), glow: tone(0x8B5CF6), light: tone(0xFFF1F7), dark: tone(0x25151F), lightSidebar: tone(0xFFD3E6), darkSidebar: tone(0x3B1C31)),
        .init(id: "sunset", name: "Sunset", accent: tone(0xF43F5E), glow: tone(0xF59E0B), light: tone(0xFFF2F0), dark: tone(0x24161A), lightSidebar: tone(0xFFD6D2), darkSidebar: tone(0x3D1F24)),
        .init(id: "peach", name: "Coral", accent: tone(0xF97362), glow: tone(0xF59E0B), light: tone(0xFFF4EF), dark: tone(0x23181A), lightSidebar: tone(0xFFDCD0), darkSidebar: tone(0x3A2320)),
        .init(id: "butter", name: "Amber", accent: tone(0xF59E0B), glow: tone(0xF97316), light: tone(0xFFF9EB), dark: tone(0x221C12), lightSidebar: tone(0xFDECC0), darkSidebar: tone(0x3A2D15)),
        .init(id: "cloud", name: "Graphite", accent: tone(0x64748B), glow: tone(0x94A3B8), light: tone(0xF5F7FA), dark: tone(0x181B21), lightSidebar: tone(0xE1E6ED), darkSidebar: tone(0x252A33))
    ]
    static func named(_ id: String) -> SpacePalette { all.first { $0.id == id } ?? custom(id) ?? all[0] }

    // MARK: Custom colors (Arc-style picker)
    // Saved as "custom:#RRGGBB" with up to two more colors after commas; they shade the sidebar gradient.
    static func isValid(_ id: String) -> Bool { all.contains { $0.id == id } || custom(id) != nil }
    static func customID(_ colors: [NSColor]) -> String { "custom:" + colors.prefix(3).map(hex).joined(separator: ",") }
    static func customColors(_ id: String) -> [NSColor]? {
        guard id.hasPrefix("custom:") else { return nil }
        let colors = id.dropFirst(7).split(separator: ",").compactMap { parse(String($0)) }
        return (1...3).contains(colors.count) && colors.count == id.dropFirst(7).split(separator: ",").count ? colors : nil
    }
    static func custom(_ id: String) -> SpacePalette? {
        guard let colors = customColors(id), let first = colors.first?.usingColorSpace(.sRGB) else { return nil }
        let hue = first.hueComponent, saturation = first.saturationComponent
        // Washed-out picks give washed-out frames, like Graphite; strong picks match the presets.
        let strength = max(0.12, min(1, saturation / 0.7))
        func hsb(_ s: CGFloat, _ b: CGFloat) -> Color { Color(nsColor: NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 1).withHue(hue, saturation: s * strength, brightness: b)) }
        let glow = colors.count > 1 ? colors[1] : NSColor(hue: (hue + 0.09).truncatingRemainder(dividingBy: 1), saturation: saturation, brightness: first.brightnessComponent, alpha: 1)
        return SpacePalette(id: id, name: "Custom", accent: Color(nsColor: first), glow: Color(nsColor: glow),
            light: hsb(0.055, 1), dark: hsb(0.5, 0.18), lightSidebar: hsb(0.16, 1), darkSidebar: hsb(0.55, 0.27),
            third: colors.count > 2 ? Color(nsColor: colors[2]) : nil)
    }
    static func hex(_ color: NSColor) -> String {
        let c = color.usingColorSpace(.sRGB) ?? color
        return String(format: "#%02X%02X%02X", Int(round(c.redComponent * 255)), Int(round(c.greenComponent * 255)), Int(round(c.blueComponent * 255)))
    }
    static func parse(_ text: String) -> NSColor? {
        guard text.count == 7, text.hasPrefix("#"), let value = UInt32(text.dropFirst(), radix: 16) else { return nil }
        return NSColor(srgbRed: CGFloat((value >> 16) & 255)/255, green: CGFloat((value >> 8) & 255)/255, blue: CGFloat(value & 255)/255, alpha: 1)
    }
}

private extension NSColor {
    func withHue(_ hue: CGFloat, saturation: CGFloat, brightness: CGFloat) -> NSColor {
        NSColor(hue: hue, saturation: saturation, brightness: brightness, alpha: 1).usingColorSpace(.sRGB)!
    }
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
            }.padding(7).frame(width: 48).background(palette.gradient(dark: dark, vivid: false), in: RoundedRectangle(cornerRadius: 7))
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
