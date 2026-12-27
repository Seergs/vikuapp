import SwiftUI

public extension Color {
    /// Builds a `Color` from a `0xRRGGBB` literal, e.g. `Color(hex: 0x196AFF)`.
    internal init(hex: UInt32) {
        let red = Double((hex >> 16) & 0xFF) / 255
        let green = Double((hex >> 8) & 0xFF) / 255
        let blue = Double(hex & 0xFF) / 255
        self.init(.sRGB, red: red, green: green, blue: blue)
    }

    /// Parses a Vikunja API `hex_color` value (`"RRGGBB"`, with or without a
    /// leading `#`) as it comes back on `Project`/`Label`. Returns `nil` for
    /// the empty string (no color set server-side) or anything malformed,
    /// so callers can fall back to a design-system default.
    init?(vikuHex hexString: String) {
        guard let value = Self.parseVikuHex(hexString) else { return nil }
        self.init(hex: value)
    }

    /// Same parsing as `init?(vikuHex:)`, softened for use as a label accent:
    /// the hue is kept, but saturation/lightness are clamped to the app's
    /// muted-accent band instead of whatever they happened to be picked at.
    /// Grays, black, and white have no meaningful hue, so they stay neutral.
    /// Vikunja labels carry an arbitrary hex chosen through Vikunja's own web
    /// client (or a previous, more saturated version of this app's own
    /// swatch palette), at any saturation — pinned everywhere a label's color
    /// is drawn as a chip/pill so a task list reads as tinted accents rather
    /// than a row of saturated blocks. Dark appearance uses a lighter variant
    /// so violet, red, and pink text stays legible.
    init?(vikuMutedHex hexString: String) {
        guard let variants = Self.mutedVariants(ofHex: hexString) else { return nil }
        self = .platformAppearance(light: variants.light, dark: variants.dark)
    }

    /// The light/dark sRGB pair behind `init?(vikuMutedHex:)`, exposed so tests
    /// can check the values without resolving an adaptive color.
    internal static func mutedVariants(ofHex hexString: String) -> (light: UInt32, dark: UInt32)? {
        guard let value = parseVikuHex(hexString) else { return nil }
        let hue = Hue(rgbHex: value)
        return (
            light: hue.mutedHex(saturation: 0.60, lightness: 0.42),
            dark: hue.mutedHex(saturation: 0.60, lightness: 0.68),
        )
    }

    private static func parseVikuHex(_ hexString: String) -> UInt32? {
        var hex = hexString.trimmingCharacters(in: .whitespacesAndNewlines)
        if hex.hasPrefix("#") {
            hex.removeFirst()
        }
        guard hex.count == 6 else { return nil }
        return UInt32(hex, radix: 16)
    }
}

/// The hue extracted from an RGB hex value, plus how colorful that value was,
/// so it can be recombined with the app's own saturation/lightness
/// (`mutedHex`). Plain math rather than
/// `UIColor`/`NSColor` accessors, since this package also builds for macOS to
/// run its tests, where `UIColor` doesn't exist (see `Color+Platform.swift`).
private struct Hue {
    let degrees: Double
    /// Spread between the strongest and weakest RGB component, 0 for pure grays.
    /// Unlike HSL saturation, it stays low for near-white and near-black colors.
    let sourceChroma: Double

    /// Colors at or above this chroma get the full muted saturation. Below it,
    /// saturation fades out so grays stay gray instead of picking up a tint.
    private static let fullSaturationChroma = 0.2

    init(rgbHex hex: UInt32) {
        let red = Double((hex >> 16) & 0xFF) / 255
        let green = Double((hex >> 8) & 0xFF) / 255
        let blue = Double(hex & 0xFF) / 255

        let maxComponent = max(red, green, blue)
        let minComponent = min(red, green, blue)
        let delta = maxComponent - minComponent
        self.sourceChroma = delta

        guard delta > 0 else {
            self.degrees = 0
            return
        }

        var hue: Double = switch maxComponent {
        case red: ((green - blue) / delta).truncatingRemainder(dividingBy: 6)
        case green: (blue - red) / delta + 2
        default: (red - green) / delta + 4
        }
        hue *= 60
        if hue < 0 {
            hue += 360
        }
        self.degrees = hue
    }

    /// The app's muted-accent band, in HSL — not `Color(hue:saturation:
    /// brightness:)`'s HSB/HSV, which was tried first and looked wrong:
    /// HSB's "brightness" scales chroma down together with darkness, so at a
    /// muted brightness every hue collapses toward the same gray-brown.
    /// HSL's lightness keeps chroma (and so each hue's identity) at full
    /// strength near the middle of the lightness range, which is exactly
    /// where a muted accent sits.
    func mutedHex(saturation: Double, lightness: Double) -> UInt32 {
        let saturation = saturation * min(1, sourceChroma / Self.fullSaturationChroma)
        let chroma = (1 - abs(2 * lightness - 1)) * saturation
        let hPrime = degrees / 60
        let secondLargestComponent = chroma * (1 - abs(hPrime.truncatingRemainder(dividingBy: 2) - 1))
        let lightnessOffset = lightness - chroma / 2

        let rgb = switch hPrime {
        case 0 ..< 1: RGBFraction(red: chroma, green: secondLargestComponent, blue: 0)
        case 1 ..< 2: RGBFraction(red: secondLargestComponent, green: chroma, blue: 0)
        case 2 ..< 3: RGBFraction(red: 0, green: chroma, blue: secondLargestComponent)
        case 3 ..< 4: RGBFraction(red: 0, green: secondLargestComponent, blue: chroma)
        case 4 ..< 5: RGBFraction(red: secondLargestComponent, green: 0, blue: chroma)
        default: RGBFraction(red: chroma, green: 0, blue: secondLargestComponent)
        }

        return [rgb.red, rgb.green, rgb.blue].reduce(0) { hex, component in
            hex << 8 | UInt32(((component + lightnessOffset) * 255).rounded())
        }
    }
}

/// A plain (non-tuple) carrier for the three RGB fractions `mutedHex`
/// builds up per hue segment, since SwiftLint caps tuples at two members.
private struct RGBFraction {
    let red: Double
    let green: Double
    let blue: Double
}
