#if ORDEN_CODE
import Foundation

/// Orden's access code, pasted where a catalogue goes, stands for its subscription: the code alone, a message
/// with it, or a link carrying it all become Orden's /hsub link, which the core then fetches like any other.
/// The code is evened out the way Orden's server does it (normCode): Cyrillic look-alikes typed on a Russian
/// layout become Latin, the invisible characters copying leaves are dropped, long dashes become hyphens; the
/// prefix and the hyphens may be missing. Works on scalars: a zero-width joiner would otherwise join the
/// letter before it into one Character.
enum AccessCode {
    private static let subscription = "https://joinorden.com/hsub/ORDEN-"

    /// Cyrillic А В Е К М Н О Р С Т У Х, which look like these Latin letters.
    private static let twins: [Unicode.Scalar: Unicode.Scalar] = [
        "\u{0410}": "A", "\u{0412}": "B", "\u{0415}": "E", "\u{041A}": "K", "\u{041C}": "M", "\u{041D}": "H",
        "\u{041E}": "O", "\u{0420}": "P", "\u{0421}": "C", "\u{0422}": "T", "\u{0423}": "Y", "\u{0425}": "X",
    ]
    private static let invisible: Set<Unicode.Scalar> = [
        "\u{00AD}", "\u{200B}", "\u{200C}", "\u{200D}", "\u{200E}", "\u{200F}", "\u{2060}", "\u{FEFF}",
    ]
    private static let dashes: Set<Unicode.Scalar> = [
        "\u{2010}", "\u{2011}", "\u{2012}", "\u{2013}", "\u{2014}", "\u{2015}", "\u{2212}",
    ]

    /// The subscription link of the code in `input`, or nil when it has none.
    static func link(_ input: String) -> String? {
        code(input).map { subscription + $0.dropFirst("ORDEN-".count) }
    }

    /// The code in `input` as Orden writes it, "ORDEN-XXXXX-XXXXX"; nil when it has none.
    static func code(_ input: String) -> String? {
        var scalars = String.UnicodeScalarView()
        for u in input.uppercased().unicodeScalars where !invisible.contains(u) {
            scalars.append(dashes.contains(u) ? "-" : twins[u] ?? u)
        }
        let s = String(scalars).trimmingCharacters(in: .whitespacesAndNewlines)
        // The whole input is the code (a cut-off "ORDEN-XXXXX" is not one); among other words or in a link
        // only the prefix tells it apart.
        let alone = #/^(?:ORDEN[-_ ]*)?(?!ORDEN)([0-9A-Z]{5})[-_ ]*([0-9A-Z]{5})$/#
        let inside = #/(?:^|[^0-9A-Z])ORDEN[-_ ]?([0-9A-Z]{5})[-_ ]?([0-9A-Z]{5})(?![0-9A-Z])/#
        guard let m = s.wholeMatch(of: alone)?.output ?? s.firstMatch(of: inside)?.output else { return nil }
        return "ORDEN-" + m.1 + "-" + m.2
    }
}
#endif
