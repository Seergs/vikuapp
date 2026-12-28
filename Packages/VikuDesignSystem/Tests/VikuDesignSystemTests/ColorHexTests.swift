import SwiftUI
import Testing
@testable import VikuDesignSystem

struct ColorHexTests {
    @Test
    func `hex initializer matches components`() {
        let color = Color(hex: 0x196AFF)

        let expected = Color(.sRGB, red: 0x19 / 255, green: 0x6A / 255, blue: 0xFF / 255)
        #expect(color.resolve(in: .init()) == expected.resolve(in: .init()))
    }

    @Test
    func `viku hex parses with or without leading hash`() {
        #expect(Color(vikuHex: "196AFF")?.resolve(in: .init()) == Color(hex: 0x196AFF).resolve(in: .init()))
        #expect(Color(vikuHex: "#196AFF")?.resolve(in: .init()) == Color(hex: 0x196AFF).resolve(in: .init()))
    }

    @Test
    func `viku hex returns nil for empty or malformed input`() {
        #expect(Color(vikuHex: "") == nil)
        #expect(Color(vikuHex: "not-a-color") == nil)
        #expect(Color(vikuHex: "FF") == nil)
    }

    @Test
    func `viku muted hex keeps hue but clamps saturation and lightness per appearance`() throws {
        // Light is HSL(0°, 60%, 42%) and dark is HSL(0°, 60%, 68%).
        let muted = try #require(Color.mutedVariants(ofHex: "EF4444"))
        #expect(muted.light == 0xAB2B2B)
        #expect(muted.dark == 0xDE7C7C)
    }

    @Test
    func `viku muted hex ignores the input's own saturation and lightness`() throws {
        // Only the hue is kept, so a saturated red and a dark, washed-out red
        // land on the same muted color. This is what lets an already-muted
        // swatch (`VikuColor.SwatchPalette`) match its full-strength original.
        let fromSaturated = try #require(Color.mutedVariants(ofHex: "FF0000"))
        let fromMuted = try #require(Color.mutedVariants(ofHex: "802020"))
        #expect(fromSaturated == fromMuted)
    }

    @Test(arguments: ["808080", "000000", "FFFFFF"])
    func `viku muted hex keeps colors without a hue neutral`(hex: String) throws {
        let muted = try #require(Color.mutedVariants(ofHex: hex))
        #expect(muted.light == 0x6B6B6B)
        #expect(muted.dark == 0xADADAD)
    }

    @Test(arguments: ["808081", "F1F5F9", "6B7280"])
    func `viku muted hex keeps near grays subdued`(hex: String) throws {
        let muted = try #require(Color.mutedVariants(ofHex: hex))
        #expect(spread(of: muted.light) < 0.25)
        #expect(spread(of: muted.dark) < 0.25)
    }

    @Test(arguments: VikuColor.SwatchPalette.labelSwatches)
    func `label swatches get the full muted saturation`(hex: String) throws {
        let muted = try #require(Color.mutedVariants(ofHex: hex))
        #expect(abs(spread(of: muted.light) - 0.504) < 0.01)
        #expect(abs(spread(of: muted.dark) - 0.384) < 0.01)
    }

    /// Checked on the standard dark card and on Solarized's lighter one.
    @Test(arguments: VikuColor.SwatchPalette.labelSwatches, [0x1C1C1E, 0x073642] as [UInt32])
    func `label swatches stay legible on a dark card`(hex: String, cardHex: UInt32) throws {
        // The chip draws its text over a 14% tint of the same color.
        let muted = try #require(Color.mutedVariants(ofHex: hex))
        let text = components(of: muted.dark)
        let card = components(of: cardHex)
        let chip = zip(text, card).map { $0 * 0.14 + $1 * 0.86 }
        let ratio = ContrastRatio.ratio(
            ContrastRatio.luminance(red: text[0], green: text[1], blue: text[2]),
            ContrastRatio.luminance(red: chip[0], green: chip[1], blue: chip[2]),
        )
        #expect(ratio >= 3)
    }

    @Test
    func `viku muted hex returns nil for empty or malformed input`() {
        #expect(Color(vikuMutedHex: "") == nil)
        #expect(Color(vikuMutedHex: "not-a-color") == nil)
        #expect(Color(vikuMutedHex: "FF") == nil)
    }

    private func components(of hex: UInt32) -> [Double] {
        [16, 8, 0].map { Double((hex >> $0) & 0xFF) / 255 }
    }

    private func spread(of hex: UInt32) -> Double {
        let values = components(of: hex)
        return (values.max() ?? 0) - (values.min() ?? 0)
    }
}
