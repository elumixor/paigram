import XCTest
@testable import PaiGlance

/// Money on a grant against pai's vectors (`protocol/amount.test.ts`), case for case: the ISO 4217 table, a cap as
/// he types it, minor units as he reads them; and the cap field's own form (the web's `majorText`).
final class PaiAmountTests: XCTestCase {
    func testISO4217EachCodeOnceItsExponent() throws {
        XCTAssertEqual(PaiAmount.exponents.count, 155)
        XCTAssertEqual(PaiAmount.exponents.values.filter { $0 == 0 }.count, 16)
        XCTAssertEqual(PaiAmount.exponents.values.filter { $0 == 3 }.count, 7)
        XCTAssertEqual(try ["EUR", "CZK", "JPY", "ISK", "BHD", "KWD"].map(PaiAmount.exponent), [2, 2, 0, 0, 3, 3])
        for bad in ["XXX", "eur", "", "EURO"] { XCTAssertThrowsError(try PaiAmount.exponent(bad), bad) }
    }

    func testACapAsHeWritesIt() throws {
        XCTAssertEqual(try PaiAmount.cap(amount: "200.00", currency: "EUR"), PaiAmount.Cap(amount: 20000, currency: "EUR"))
        XCTAssertEqual(try PaiAmount.cap(amount: " 200 ", currency: "eur"), PaiAmount.Cap(amount: 20000, currency: "EUR"))
        XCTAssertEqual(try PaiAmount.cap(amount: "1000", currency: "JPY"), PaiAmount.Cap(amount: 1000, currency: "JPY"))
        XCTAssertEqual(try PaiAmount.cap(amount: "1000.00", currency: "JPY"), PaiAmount.Cap(amount: 1000, currency: "JPY"))
        XCTAssertEqual(try PaiAmount.cap(amount: "1.5", currency: "BHD"), PaiAmount.Cap(amount: 1500, currency: "BHD"))
        let refused = [("1,000.00", "EUR"), ("0", "EUR"), ("0.00", "EUR"), ("12.345", "EUR"), ("100", "XYZ"), ("-5", "EUR"), ("", "EUR"), ("1e3", "EUR"),
                       ("1000.5", "JPY"), (String(repeating: "9", count: 16), "EUR")]
        for (amount, currency) in refused { XCTAssertThrowsError(try PaiAmount.cap(amount: amount, currency: currency), amount) }
    }

    func testMinorUnitsAsHeReadsThem() throws {
        XCTAssertEqual(try PaiAmount.text(10000, currency: "EUR"), "€100.00")
        XCTAssertEqual(try PaiAmount.text(123456, currency: "USD"), "$1,234.56")
        XCTAssertEqual(try PaiAmount.text(0, currency: "GBP"), "£0.00")
        XCTAssertEqual(try PaiAmount.text(1, currency: "EUR"), "€0.01")
        XCTAssertEqual(try PaiAmount.text(1790, currency: "CZK"), "17.90 CZK")
        XCTAssertEqual(try PaiAmount.text(1000, currency: "JPY"), "1,000 JPY")
        XCTAssertEqual(try PaiAmount.text(123456789, currency: "JPY"), "123,456,789 JPY")
        XCTAssertEqual(try PaiAmount.text(1500, currency: "BHD"), "1.500 BHD")
        XCTAssertThrowsError(try PaiAmount.text(-1, currency: "EUR"))
    }

    func testTheCapFieldsForm() throws {
        XCTAssertEqual(try PaiAmount.major(10000, currency: "EUR"), "100.00")
        XCTAssertEqual(try PaiAmount.major(1000, currency: "JPY"), "1000")
        XCTAssertEqual(try PaiAmount.major(1500, currency: "BHD"), "1.500")
        XCTAssertEqual(try PaiAmount.major(5, currency: "EUR"), "0.05")
    }
}
