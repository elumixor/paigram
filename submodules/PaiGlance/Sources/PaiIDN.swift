import Foundation

/// A grant's sites as he reads them (docs/browser.md "What the device checks and shows"): a site is ASCII,
/// an internationalized label written as punycode (`xn--`, RFC 3492), so the screen shows its Unicode form beside it
/// (`unicode`) and flags a label whose letters come from more than one script (`mixesScripts`), a name that may pass
/// for another. The holder refuses public suffixes; this device only shows.
enum PaiIDN {
    private static let prefix = "xn--"
    private static let base = 36, tMin = 1, tMax = 26, skew = 38, damp = 700, initialBias = 72, initialN = 128
    private static let maxScalar = 0x10FFFF

    /// `host` with each `xn--` label in its Unicode form (one that does not decode stays as written); nil when no label
    /// is punycode.
    static func unicode(_ host: String) -> String? {
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.contains(where: { $0.hasPrefix(prefix) }) else { return nil }
        return labels.map { label in
            label.hasPrefix(prefix) ? decode(label.dropFirst(prefix.count)) ?? String(label) : String(label)
        }.joined(separator: ".")
    }

    /// Whether one label of `host` holds letters of two scripts or more.
    static func mixesScripts(_ host: String) -> Bool {
        host.split(separator: ".").contains { label in
            Set(label.unicodeScalars.filter(isLetter).map(script)).count > 1
        }
    }

    /// RFC 3492's decoding of a label's punycode (after `xn--`); nil when it is not punycode.
    static func decode(_ input: Substring) -> String? {
        let scalars = Array(input.unicodeScalars)
        guard scalars.allSatisfy(\.isASCII) else { return nil }
        let delimiter = scalars.lastIndex(of: "-") ?? 0
        var output = Array(scalars[..<delimiter]).map(\.value)
        var n = initialN, i = 0, bias = initialBias
        var at = delimiter > 0 ? delimiter + 1 : 0
        while at < scalars.count {
            let old = i
            var weight = 1, k = base
            while true {
                guard at < scalars.count, let digit = digit(scalars[at]) else { return nil }
                at += 1
                let (step, wide) = digit.multipliedReportingOverflow(by: weight)
                let (sum, over) = i.addingReportingOverflow(step)
                guard !wide, !over else { return nil }
                i = sum
                let t = k <= bias ? tMin : k >= bias + tMax ? tMax : k - bias
                if digit < t { break }
                let (next, past) = weight.multipliedReportingOverflow(by: base - t)
                guard !past else { return nil }
                weight = next
                k += base
            }
            bias = adapt(i - old, points: output.count + 1, first: old == 0)
            let (code, over) = n.addingReportingOverflow(i / (output.count + 1))
            guard !over, code <= maxScalar else { return nil }
            n = code
            i %= output.count + 1
            output.insert(UInt32(n), at: i)
            i += 1
        }
        var text = String.UnicodeScalarView()
        for value in output {
            guard let scalar = Unicode.Scalar(value) else { return nil }
            text.append(scalar)
        }
        return String(text)
    }

    private static func adapt(_ delta: Int, points: Int, first: Bool) -> Int {
        var delta = first ? delta / damp : delta / 2
        delta += delta / points
        var k = 0
        while delta > ((base - tMin) * tMax) / 2 {
            delta /= base - tMin
            k += base
        }
        return k + (base - tMin + 1) * delta / (delta + skew)
    }

    private static func digit(_ scalar: Unicode.Scalar) -> Int? {
        switch scalar.value {
        case 0x30...0x39: return Int(scalar.value) - 0x30 + 26
        case 0x41...0x5A: return Int(scalar.value) - 0x41
        case 0x61...0x7A: return Int(scalar.value) - 0x61
        default: return nil
        }
    }

    // MARK: Scripts

    /// The blocks of the scripts names are spoofed with; Han, kana and Hangul are one (Japanese and Korean mix them).
    private static let scripts: [(ClosedRange<UInt32>, String)] = [
        (0x0041...0x024F, "Latin"), (0x1E00...0x1EFF, "Latin"), (0x2C60...0x2C7F, "Latin"), (0xA720...0xA7FF, "Latin"), (0xAB30...0xAB6F, "Latin"),
        (0x0370...0x03FF, "Greek"), (0x1F00...0x1FFF, "Greek"),
        (0x0400...0x052F, "Cyrillic"), (0x1C80...0x1C8F, "Cyrillic"), (0x2DE0...0x2DFF, "Cyrillic"), (0xA640...0xA69F, "Cyrillic"),
        (0x0530...0x058F, "Armenian"), (0x0590...0x05FF, "Hebrew"), (0x0600...0x06FF, "Arabic"), (0x0750...0x077F, "Arabic"),
        (0x1100...0x11FF, "CJK"), (0x3040...0x30FF, "CJK"), (0x3400...0x4DBF, "CJK"), (0x4E00...0x9FFF, "CJK"), (0xAC00...0xD7AF, "CJK"), (0x20000...0x3FFFF, "CJK"),
    ]
    /// Scalars per block outside the table: each such block counts as a script of its own.
    private static let blockSize: UInt32 = 128

    private static func script(_ scalar: Unicode.Scalar) -> String {
        scripts.first { $0.0.contains(scalar.value) }?.1 ?? "block \(scalar.value / blockSize)"
    }

    private static func isLetter(_ scalar: Unicode.Scalar) -> Bool {
        [.uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter].contains(scalar.properties.generalCategory)
    }
}
