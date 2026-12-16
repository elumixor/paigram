import Foundation

/// Money on a browser task's grant as pai reads and writes it (pai's `protocol/amount.ts`, its vectors in
/// `amount.test.ts`): ISO 4217's minor-unit exponents of the currencies in use, a cap as he types it read strictly
/// (`cap`), and minor units as he reads them (`text`: "€100.00", "1,000 JPY") and as a cap field holds them (`major`:
/// "100.00", "1000").
public enum PaiAmount {
    public struct Failure: LocalizedError, Equatable {
        public let message: String

        public var errorDescription: String? { message }
    }

    /// A cap or a sum in minor units, a positive safe integer.
    public struct Cap: Equatable {
        public let amount: Int64
        public let currency: String
    }

    /// ISO 4217's minor-unit exponents of the currencies in use (funds, metals and test codes left out): pai's table.
    private static let byExponent: [Int: String] = [
        0: "BIF CLP DJF GNF ISK JPY KMF KRW PYG RWF UGX VND VUV XAF XOF XPF",
        2: "AED AFN ALL AMD AOA ARS AUD AWG AZN BAM BBD BDT BMD BND BOB BRL BSD BTN BWP BYN BZD CAD CDF CHF CNY COP CRC CUP CVE CZK "
            + "DKK DOP DZD EGP ERN ETB EUR FJD FKP GBP GEL GHS GIP GMD GTQ GYD HKD HNL HTG HUF IDR ILS INR IRR JMD KES KGS KHR KPW KYD "
            + "KZT LAK LBP LKR LRD LSL MAD MDL MGA MKD MMK MNT MOP MRU MUR MVR MWK MXN MYR MZN NAD NGN NIO NOK NPR NZD PAB PEN PGK PHP "
            + "PKR PLN QAR RON RSD RUB SAR SBD SCR SDG SEK SGD SHP SLE SOS SRD SSP STN SVC SYP SZL THB TJS TMT TOP TRY TTD TWD TZS UAH "
            + "USD UYU UZS VED VES WST XCD XCG YER ZAR ZMW ZWG",
        3: "BHD IQD JOD KWD LYD OMR TND",
    ]

    public static let exponents: [String: Int] = Dictionary(uniqueKeysWithValues: byExponent.flatMap { exponent, codes in
        codes.split(separator: " ").map { (String($0), exponent) }
    })

    /// The symbols written before an amount (pai's `money.ts`); any other currency goes after it as its code.
    private static let symbols = ["USD": "$", "EUR": "€", "GBP": "£"]
    /// The most digits a cap's whole part may have, as pai reads it.
    private static let wholeDigits = 15

    public static func exponent(_ currency: String) throws -> Int {
        guard let exponent = exponents[currency] else { throw Failure(message: "\(currency) is no ISO 4217 currency in use") }
        return exponent
    }

    /// A cap as he writes it ("200", "200.00", "EUR"): digits and at most the currency's decimals, more than zero.
    public static func cap(amount: String, currency: String) throws -> Cap {
        let code = currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let exponent = try exponent(code)
        let parts = amount.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        let whole = parts[0], fraction = parts.count > 1 ? parts[1] : ""
        guard (1...wholeDigits).contains(whole.utf8.count), digits(whole), parts.count == 1 || (!fraction.isEmpty && digits(fraction)),
              !fraction.utf8.dropFirst(exponent).contains(where: { $0 != zero }) else {
            throw Failure(message: "“\(amount)” is an amount in \(code) written as “200” or “200.00”, at most \(exponent) decimals")
        }
        let kept = String(fraction.prefix(exponent)).padding(toLength: exponent, withPad: "0", startingAt: 0)
        let (scaled, over) = Int64(whole)!.multipliedReportingOverflow(by: power(exponent))
        let value = scaled + (Int64(kept) ?? 0)
        guard value > 0, !over, value < PaiCanonical.maxSafeInteger else {
            throw Failure(message: "the cap in \(code) is more than nothing and less than \(PaiCanonical.maxSafeInteger) minor units")
        }
        return Cap(amount: value, currency: code)
    }

    /// Minor units as he reads them: "€100.00", "$1,234.56", "1,000 JPY", "1.500 BHD".
    public static func text(_ minor: Int64, currency: String) throws -> String {
        let (whole, fraction) = try split(minor, currency: currency)
        let grouped = whole.reversed().enumerated().reduce(into: "") { out, next in
            if next.offset > 0, next.offset % 3 == 0 { out.append(",") }
            out.append(next.element)
        }
        let number = String(grouped.reversed()) + (fraction.isEmpty ? "" : ".\(fraction)")
        return symbols[currency].map { "\($0)\(number)" } ?? "\(number) \(currency)"
    }

    /// Minor units as a cap field holds them: 10000 EUR "100.00", 1000 JPY "1000", 1500 BHD "1.500".
    public static func major(_ minor: Int64, currency: String) throws -> String {
        let (whole, fraction) = try split(minor, currency: currency)
        return fraction.isEmpty ? whole : "\(whole).\(fraction)"
    }

    /// Its whole and minor digits in the currency's exponent.
    private static func split(_ minor: Int64, currency: String) throws -> (whole: String, fraction: String) {
        guard minor >= 0, minor <= PaiCanonical.maxSafeInteger else { throw Failure(message: "\(minor) is no count of minor units") }
        let exponent = try exponent(currency)
        let digits = String(minor)
        let padded = String(repeating: "0", count: max(0, exponent + 1 - digits.count)) + digits
        return (String(padded.dropLast(exponent)), String(padded.suffix(exponent)))
    }

    private static func power(_ exponent: Int) -> Int64 {
        (0..<exponent).reduce(1) { value, _ in value * 10 }
    }

    private static let zero = UInt8(ascii: "0")

    /// ASCII digits only, as pai's `\d`.
    private static func digits(_ text: Substring) -> Bool {
        text.utf8.allSatisfy { (zero...UInt8(ascii: "9")).contains($0) }
    }
}
