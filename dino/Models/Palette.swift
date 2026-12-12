//
//  Palette.swift
//  dino
//
//  Zen-inspired dynamic macOS design tokens, Oklab space gradient math,
//  translucent glass surfaces, and shared toast notifications.
//

import SwiftUI
import AppKit
import Combine

/// Dynamic design tokens adapting across Dark, Light, System, and Space accents.
enum Theme {
    // MARK: - Appearance Resolution Helper
    private static func dynamic(dark: NSColor, light: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [.darkAqua, .aqua])
            return match == .aqua ? light : dark
        })
    }

    // MARK: - Core Surfaces (Zen Verified Tokens)
    /// Opaque window fallback when Reduce Transparency is enabled (`#1B1B1B` / `#EBEBEB`)
    static let frame = dynamic(dark: NSColor(hex: 0x1B1B1B), light: NSColor(hex: 0xEBEBEB))
    /// Translucent tint layered over macOS vibrancy
    static let frameWash = dynamic(
        dark: NSColor(hex: 0x101010, opacity: 0.42),
        light: NSColor(hex: 0xEBEBEB, opacity: 0.45)
    )
    /// Web content well / card base (`#202020` / `#FFFFFF`)
    static let page = dynamic(dark: NSColor(hex: 0x202020), light: NSColor(hex: 0xFFFFFF))
    /// Elevated control / popover base
    static let surface = dynamic(dark: NSColor(hex: 0x262629), light: NSColor(hex: 0xF4F4F5))
    static let surfaceHover = dynamic(dark: NSColor(hex: 0x313136), light: NSColor(hex: 0xEAEAEF))
    static let surfaceActive = dynamic(dark: NSColor(hex: 0x3B3B41), light: NSColor(hex: 0xDFDFE6))

    /// Zen Translucent Chrome Fills (sidebar buttons, URL pill, Essentials rest tiles)
    static let chromeFill = dynamic(
        dark: NSColor(hex: 0xFFFFFF, opacity: 0.08),
        light: NSColor(hex: 0x000000, opacity: 0.055)
    )
    static let chromeHover = dynamic(
        dark: NSColor(hex: 0xFFFFFF, opacity: 0.13),
        light: NSColor(hex: 0x000000, opacity: 0.09)
    )
    static let chromeActive = dynamic(
        dark: NSColor(hex: 0xFFFFFF, opacity: 0.18),
        light: NSColor(hex: 0x000000, opacity: 0.13)
    )

    // MARK: - Zen Settings Window Tokens (`settings.tokens.json` / `zen-settings-window.css`)
    static let settingsBg = dynamic(dark: NSColor(hex: 0x1E1E1E), light: NSColor(hex: 0xF3F3F4))
    static let settingsSidebarTint = dynamic(
        dark: NSColor(hex: 0x262626, opacity: 0.40),
        light: NSColor(hex: 0xE9E9EB, opacity: 0.40)
    )
    static let settingsCardBg = dynamic(
        dark: NSColor(hex: 0xFFFFFF, opacity: 0.045),
        light: NSColor(hex: 0xFFFFFF, opacity: 0.78)
    )
    static let settingsDivider = dynamic(
        dark: NSColor(hex: 0xFFFFFF, opacity: 0.08),
        light: NSColor(hex: 0x000000, opacity: 0.08)
    )
    static let settingsButtonBg = dynamic(
        dark: NSColor(hex: 0xFFFFFF, opacity: 0.09),
        light: NSColor(hex: 0x000000, opacity: 0.07)
    )

    // MARK: - Hairline Borders
    static let border = dynamic(
        dark: NSColor(hex: 0xFFFFFF, opacity: 0.10),
        light: NSColor(hex: 0x000000, opacity: 0.09)
    )
    static let borderHover = dynamic(
        dark: NSColor(hex: 0xFFFFFF, opacity: 0.18),
        light: NSColor(hex: 0x000000, opacity: 0.16)
    )

    // MARK: - Typography & Accents
    static let ink = dynamic(
        dark: NSColor(hex: 0xFFFFFF, opacity: 0.90),
        light: NSColor(hex: 0x000000, opacity: 0.88)
    )
    static let muted = dynamic(
        dark: NSColor(hex: 0xFFFFFF, opacity: 0.62),
        light: NSColor(hex: 0x000000, opacity: 0.58)
    )
    static let faint = dynamic(
        dark: NSColor(hex: 0xFFFFFF, opacity: 0.40),
        light: NSColor(hex: 0x000000, opacity: 0.38)
    )
    static let frost = Color(hex: 0x8AB4F8, opacity: 0.45)
    static let accent = Color.accentColor
    static let accentFaint = Color.accentColor.opacity(0.16)

    // MARK: - Interactive States
    static let hover = chromeHover
    static let press = chromeActive
    static let activeTab = dynamic(
        dark: NSColor(hex: 0xFFFFFF, opacity: 0.15),
        light: NSColor(hex: 0xFFFFFF, opacity: 0.80)
    )
    static let activeTabHairline = border
    static let commandDim = Color(hex: 0x000000, opacity: 0.45)
    static let commandVeil = dynamic(
        dark: NSColor(hex: 0x1A1A1A, opacity: 0.84),
        light: NSColor(hex: 0xFFFFFF, opacity: 0.92)
    )
    static let shadowPeek = Color(hex: 0x000000, opacity: 0.45)

    // MARK: - Zen Geometry & Radii
    static let pageInset: CGFloat = 8
    @MainActor static var pageCornerRadius: CGFloat {
        pageCornerRadius(for: WindowCorners.shared.radius)
    }

    /// Concentric inner radius (`outer - separation`), bounded to `[6, 24]`.
    static func pageCornerRadius(for radius: CGFloat?) -> CGFloat {
        guard let radius else { return 6 }
        return min(max(radius - pageInset, 6), 24)
    }

    static let rowHeight: CGFloat = 34
    static let tabRadius: CGFloat = 12
    static let controlRadius: CGFloat = 8
    static let fieldRadius: CGFloat = 12
    static let panelRadius: CGFloat = 15
    static let trafficLightsWidth: CGFloat = 78

    /// Returns high-contrast foreground ink (`.white` or dark charcoal) for an arbitrary hex fill.
    static func onAccentInk(for hex: String) -> Color {
        var sanitized = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if sanitized.hasPrefix("#") { sanitized.removeFirst() }
        guard sanitized.count == 6, let value = UInt32(sanitized, radix: 16) else {
            return .white
        }
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        let luminance = 0.299 * r + 0.587 * g + 0.114 * b
        return luminance > 0.62 ? Color(hex: 0x151517) : .white
    }
    static let rowSpacing: CGFloat = 2
    static let rowPadding: CGFloat = 12
    static let sectionSpacing: CGFloat = 16

    // MARK: - Typography
    static func font(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        Font.system(size: size, weight: weight)
    }

    static let tabFont = Font.system(size: 13)
    static let labelFont = Font.system(size: 12)
    static let groupHeaderFont = Font.system(size: 13, weight: .semibold)
    static let hintFont = Font.system(size: 11)
    static let panelTitleFont = Font.system(size: 22, weight: .medium)

    // MARK: - Shadows & Rims
    static let tileRimTop = dynamic(
        dark: NSColor(hex: 0xFFFFFF, opacity: 0.14),
        light: NSColor(hex: 0xFFFFFF, opacity: 0.65)
    )
    static let tileRimBottom = dynamic(
        dark: NSColor(hex: 0xFFFFFF, opacity: 0.04),
        light: NSColor(hex: 0x000000, opacity: 0.08)
    )
    static let shadowSoft = Color(hex: 0x000000, opacity: 0.14)
    static let shadowLift = Color(hex: 0x000000, opacity: 0.24)

    // MARK: - Motion Curves (Zen + Emil Precision)
    enum Motion {
        static let hover = Animation.easeOut(duration: 0.14)
        static let press = Animation.easeOut(duration: 0.10)
        static let toolbar = Animation.easeInOut(duration: 0.15)
        static let compactSpring = Animation.spring(response: 0.25, dampingFraction: 0.86)
        static let overlay = Animation.spring(response: 0.24, dampingFraction: 0.90)
        static let tabPressScale: CGFloat = 0.985
        static let buttonPressScale: CGFloat = 0.96
    }

    static let glide = Motion.compactSpring

    static let spaceColors: [(name: String, hex: String)] = [
        ("blue", "#8AB4F8"),
        ("mint", "#81C995"),
        ("lavender", "#C58AF9"),
        ("coral", "#F28B82"),
        ("amber", "#FDD663"),
        ("cyan", "#78D9EC"),
        ("rose", "#FF8BCB"),
        ("slate", "#9AA0A6")
    ]

    static func spaceColor(_ hex: String) -> Color {
        Color(hex: hex)
    }

    // MARK: - Oklab Perceptual Color & Space Gradient Helpers
    enum ZenColor {
        static func rgb(fromHex hex: String) -> (r: Double, g: Double, b: Double) {
            var clean = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
            if clean.count == 3 {
                clean = clean.map { "\($0)\($0)" }.joined()
            }
            guard clean.count == 6, let val = UInt32(clean, radix: 16) else {
                return (138.0 / 255.0, 180.0 / 255.0, 248.0 / 255.0)
            }
            return (
                Double((val >> 16) & 0xFF) / 255.0,
                Double((val >> 8) & 0xFF) / 255.0,
                Double(val & 0xFF) / 255.0
            )
        }

        private static func toLinear(_ c: Double) -> Double {
            c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }

        private static func toGamma(_ c: Double) -> Double {
            let clamped = max(0, min(1, c))
            return clamped <= 0.0031308 ? clamped * 12.92 : 1.055 * pow(clamped, 1.0 / 2.4) - 0.055
        }

        private static func toOklab(_ rgb: (r: Double, g: Double, b: Double)) -> (L: Double, a: Double, b: Double) {
            let lr = toLinear(rgb.r), lg = toLinear(rgb.g), lb = toLinear(rgb.b)
            let l = cbrt(0.4122214708 * lr + 0.5363325363 * lg + 0.0514459929 * lb)
            let m = cbrt(0.2119034982 * lr + 0.6806995451 * lg + 0.1073969566 * lb)
            let s = cbrt(0.0883024619 * lr + 0.2817188376 * lg + 0.6299787005 * lb)
            return (
                0.2104542553 * l + 0.793617785 * m - 0.0040720468 * s,
                1.9779984951 * l - 2.428592205 * m + 0.4505937099 * s,
                0.0259040371 * l + 0.7827717662 * m - 0.808675766 * s
            )
        }

        private static func fromOklab(_ lab: (L: Double, a: Double, b: Double)) -> Color {
            let l = pow(lab.L + 0.3963377774 * lab.a + 0.2158037573 * lab.b, 3)
            let m = pow(lab.L - 0.1055613458 * lab.a - 0.0638541728 * lab.b, 3)
            let s = pow(lab.L - 0.0894841775 * lab.a - 1.291485548 * lab.b, 3)
            let r = toGamma(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s)
            let g = toGamma(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s)
            let b = toGamma(-0.0041960863 * l - 0.7034186147 * m + 1.707614701 * s)
            return Color(.sRGB, red: r, green: g, blue: b, opacity: 1.0)
        }

        /// Perceptually smooth Oklab stops between 2+ hex colors so gradients stay rich without grey midpoints.
        static func oklabStops(between hexA: String, and hexB: String, steps: Int = 6, alpha: Double = 1.0) -> [Color] {
            let labA = toOklab(rgb(fromHex: hexA))
            let labB = toOklab(rgb(fromHex: hexB))
            let count = max(2, steps)
            return (0..<count).map { idx in
                let t = Double(idx) / Double(count - 1)
                let color = fromOklab((
                    labA.L + (labB.L - labA.L) * t,
                    labA.a + (labB.a - labA.a) * t,
                    labA.b + (labB.b - labA.b) * t
                ))
                return alpha < 1.0 ? color.opacity(alpha) : color
            }
        }
    }

    enum FirstLight {
        static func spaceHex(_ nameOrHex: String) -> UInt32 {
            switch nameOrHex.lowercased() {
            case "blue": return 0x8AB4F8
            case "mint": return 0x81C995
            case "lavender": return 0xC58AF9
            case "coral": return 0xF28B82
            case "amber": return 0xFDD663
            case "cyan": return 0x78D9EC
            case "rose": return 0xFF8BCB
            case "slate": return 0x9AA0A6
            default:
                let clean = nameOrHex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
                if let val = UInt32(clean, radix: 16) { return val }
                return 0x8AB4F8
            }
        }
    }
}

/// Address utilities for clean domain display.
enum WebAddress {
    static func site(of url: URL?) -> String {
        guard let url else { return "" }
        if url.isFileURL { return url.lastPathComponent }
        if url.scheme == "dino" { return url.host ?? url.absoluteString }
        guard let host = url.host(percentEncoded: false) else { return url.absoluteString }
        let site = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        if let port = url.port { return "\(site):\(port)" }
        return site
    }
}

extension Color {
    init(hex: UInt32, opacity: CGFloat = 1) {
        self.init(nsColor: NSColor(hex: hex, opacity: opacity))
    }
}

extension NSColor {
    convenience init(hex: UInt32, opacity: CGFloat = 1) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: opacity
        )
    }
}

/// Native NSVisualEffectView material bridge for true macOS vibrancy.
struct ZenVisualEffectView: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .underWindowBackground
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow
    var followsActiveState: Bool = true
    var cornerRadius: CGFloat = 0

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.isEmphasized = false
        view.wantsLayer = true
        update(view)
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        update(nsView)
    }

    private func update(_ view: NSVisualEffectView) {
        view.material = material
        view.blendingMode = blendingMode
        view.state = followsActiveState ? .followsWindowActiveState : .active
        if cornerRadius > 0 {
            view.layer?.cornerRadius = cornerRadius
            view.layer?.cornerCurve = .continuous
            view.layer?.masksToBounds = true
        } else {
            view.layer?.cornerRadius = 0
            view.layer?.masksToBounds = false
        }
    }
}

/// Zen-style interactive press scale feedback (`scale(0.96)` or custom).
struct ZenPressableButtonStyle: ButtonStyle {
    var scale: CGFloat = Theme.Motion.buttonPressScale

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1.0)
            .animation(Theme.Motion.press, value: configuration.isPressed)
    }
}

/// Lightweight global floating toast manager (URL copied, tab suspended, screenshot, etc.).
@MainActor
final class ToastCenter: ObservableObject {
    static let shared = ToastCenter()

    struct ToastItem: Identifiable, Equatable {
        let id = UUID()
        let message: String
        let icon: String
    }

    @Published private(set) var currentToast: ToastItem? = nil
    private var dismissTask: Task<Void, Never>? = nil

    func show(_ message: String, icon: String = "checkmark.circle.fill", duration: Duration = .seconds(2.2)) {
        dismissTask?.cancel()
        withAnimation(Theme.Motion.overlay) {
            currentToast = ToastItem(message: message, icon: icon)
        }
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(Theme.Motion.toolbar) {
                    self?.currentToast = nil
                }
            }
        }
    }
}

/// Frosted backdrop with space tint and dual hairline rim for modal sheets.
struct CommandBarGlass: View {
    let shape: RoundedRectangle
    let color: Color
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        if reduceTransparency {
            shape.fill(Theme.page)
                .overlay { shape.fill(color.opacity(0.14)) }
                .overlay { shape.strokeBorder(Theme.activeTabHairline, lineWidth: 0.5) }
        } else {
            ZenVisualEffectView(material: .hudWindow, blendingMode: .withinWindow, followsActiveState: false)
                .clipShape(shape)
                .overlay { shape.fill(Theme.commandVeil) }
                .overlay { shape.fill(color.opacity(0.12)) }
                .overlay {
                    shape.strokeBorder(
                        LinearGradient(colors: [Theme.tileRimTop, Theme.tileRimBottom], startPoint: .top, endPoint: .bottom),
                        lineWidth: 0.8
                    )
                }
                .overlay { shape.strokeBorder(Theme.borderHover, lineWidth: 0.5) }
        }
    }
}
