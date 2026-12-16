import XCTest
@testable import PaiGlance

/// A browser task's grant on this device: every refusal of pai's `grantProblem` and `taskProblem` (pai's
/// `grant.test.ts` and `browser-task.test.ts`, case for case), the sites' Unicode forms, and the screen and question
/// built from the record alone.
final class PaiGrantTests: XCTestCase {
    private typealias Value = PaiCanonical.Value

    private static let card: Value = .object(["kind": "card", "item": "c1d2e3f4", "name": "RB Personal", "detail": "Visa 1234", "on": ["https://accounts.example.com"]])
    private static let login: Value = .object(["kind": "login", "item": "a1b2c3d4", "name": "Example", "detail": "viktor@https://accounts.example.com"])
    private static let signUp: Value = .object(["kind": "create_login", "item": "", "name": "Example shop", "detail": "https://shop.example.com"])
    private static let grant: [String: Value] = [
        "agent": "viktor", "grant": "4f1c0d1e-0000-4000-8000-000000000001", "task": "Pay all open invoices", "sites": ["example.com"],
        "vault": [card, signUp, login], "cap": ["amount": 10000, "currency": "EUR"], "spent": 0, "minutes": 120,
    ]
    private static let extend = grant.merging([
        "grant": "4f1c0d1e-0000-4000-8000-000000000002", "minutes": 60, "extends": "4f1c0d1e-0000-4000-8000-000000000001",
        "adds": ["sites": [], "vault": [], "minutes": 60],
    ]) { $1 }

    private func problem(_ base: [String: Value], _ change: [String: Value]) -> String {
        PaiGrant.problem(.object(base.merging(change) { $1 }))
    }

    private func with(_ entry: Value, _ change: [String: Value]) -> Value {
        .object((entry.object ?? [:]).merging(change) { $1 })
    }

    func testAWellFormedGrantFirstAndExtend() {
        XCTAssertEqual(problem(Self.grant, [:]), "")
        XCTAssertEqual(problem(Self.extend, [:]), "")
        XCTAssertEqual(problem(Self.grant, ["cap": .null, "vault": [Self.login]]), "")
        XCTAssertEqual(problem(Self.grant, ["vault": [], "sites": ["example.com", "xn--bcher-kva.example"]]), "")
        XCTAssertEqual(problem(Self.grant, ["vault": [with(Self.card, ["on": ["https://example.com", "https://pay.example.com:8443"]])]]), "")
    }

    func testEachMalformedFieldIsRefused() {
        let bad: [[String: Value]] = [
            ["extra": 1], ["agent": ""], ["agent": .string(String(repeating: "a", count: 65))], ["agent": "a\nb"],
            ["grant": "4F1C0D1E-0000-4000-8000-000000000001"], ["grant": "x"],
            ["task": ""], ["task": "a\u{200B}b"], ["task": "a\n\n\nb"], ["task": 7],
            ["sites": []], ["sites": ["com"]], ["sites": ["Example.com"]], ["sites": ["example.com", "example.com"]], ["sites": ["example.net", "example.com"]],
            ["sites": ["1.2.3.4"]], ["sites": ["-x.example.com"]], ["sites": .array((0..<9).map { .string("s\($0).example.com") })],
            ["cap": ["amount": 0, "currency": "EUR"]], ["cap": ["amount": 100, "currency": "eur"]], ["cap": ["amount": 100, "currency": "EUR", "note": "x"]], ["cap": .null],
            ["vault": [Self.login, Self.card]], ["vault": [Self.card, Self.card]], ["vault": [with(Self.card, ["on": []])]],
            ["vault": [with(Self.card, ["on": ["https://accounts.example.org"]])]], ["vault": [with(Self.card, ["on": ["https://example.com:443"]])]],
            ["vault": [with(Self.card, ["on": ["https://example.com/pay"]])]], ["vault": [with(Self.card, ["on": ["http://example.com"]])]],
            ["vault": [with(Self.card, ["on": ["https://b.example.com", "https://a.example.com"]])]], ["vault": [with(Self.login, ["on": ["https://example.com"]])]],
            ["vault": [with(Self.login, ["item": ""])]], ["vault": [with(Self.login, ["name": ""])]], ["vault": [with(Self.signUp, ["item": "x"])]],
            ["vault": [with(Self.signUp, ["detail": "https://example.org"])]], ["vault": [with(Self.login, ["kind": "key"])]],
            ["vault": .array((0..<7).map { with(Self.login, ["item": .string("item\($0)")]) })],
            ["spent": -1], ["minutes": 4], ["minutes": 721], ["extends": "4f1c0d1e-0000-4000-8000-000000000001"], ["adds": ["sites": [], "vault": []]],
        ]
        for change in bad { XCTAssertNotEqual(problem(Self.grant, change), "", "\(change)") }
        XCTAssertNotEqual(PaiGrant.problem(.null), "")
        XCTAssertNotEqual(PaiGrant.problem([.object(Self.grant)]), "")
    }

    func testAnExtendsAddsAreItsOwnInOrder() {
        let bad: [[String: Value]] = [
            ["extends": "4f1c0d1e-0000-4000-8000-000000000002"],
            ["adds": ["sites": ["example.org"], "vault": []]],
            ["adds": ["sites": [], "vault": [with(Self.login, ["item": "other"])]]],
            ["adds": ["sites": [], "vault": [Self.login, Self.card]]],
            ["adds": ["sites": [], "vault": [], "cap": 5000]],
            ["adds": ["sites": [], "vault": [], "minutes": 120]],
            ["adds": ["sites": [], "vault": [], "task": false]],
            ["adds": ["sites": [], "vault": [], "more": 1]],
            ["adds": ["vault": []]],
        ]
        for change in bad { XCTAssertNotEqual(problem(Self.extend, change), "", "\(change)") }
    }

    func testATaskTextIsOneFormEveryPartyTakes() {
        XCTAssertEqual(PaiGrant.taskProblem("Pay all open invoices\n\nKeep each PDF"), "")
        XCTAssertEqual(PaiGrant.taskProblem("Zaplaťte všechny faktury 😀"), "")
        XCTAssertEqual(PaiGrant.taskProblem(String(repeating: "😀", count: 2000)), "")
        XCTAssertEqual(PaiGrant.taskProblem(String(repeating: "x\n", count: 29) + "x"), "")
        let refusals: [(String, String)] = [
            ("", "empty"), (" \n ", "empty"), (String(repeating: "x", count: 2001), "longer"), (String(repeating: "x\n", count: 30) + "x", "lines"),
            ("a\tb", "control"), ("a\rb", "control"), ("a\u{200B}b", "control"), ("a\u{202E}b", "control"), ("a\u{0}b", "control"), ("a\n\n\nb", "blank"),
        ]
        for (text, why) in refusals { XCTAssertTrue(PaiGrant.taskProblem(text).contains(why), "\(text.debugDescription): \(PaiGrant.taskProblem(text))") }
    }

    func testHostnames() {
        for ok in ["example.com", "a.b.example.co.uk", "xn--80ak6aa92e.com", "a1.example"] { XCTAssertTrue(PaiGrant.isHostname(ok), ok) }
        for no in ["com", "Example.com", "example..com", "example.com.", "-a.example.com", "a-.example.com", "1.2.3.4", String(repeating: "a", count: 64) + ".com"] {
            XCTAssertFalse(PaiGrant.isHostname(no), no)
        }
    }

    // MARK: Sites as he reads them

    func testPunycodeDecodesAsRFC3492() {
        XCTAssertEqual(PaiIDN.decode("bcher-kva"), "bücher")
        XCTAssertEqual(PaiIDN.decode("e1afmkfd"), "пример")
        XCTAssertEqual(PaiIDN.decode("mnchen-strae-v9a90b"), "münchen-straße")
        XCTAssertEqual(PaiIDN.decode("hxargifdar"), "ελληνικά")
        XCTAssertEqual(PaiIDN.decode("r8jz45g"), "例え")
        XCTAssertNil(PaiIDN.decode("bcher-kv!"))
        XCTAssertEqual(PaiIDN.unicode("shop.xn--bcher-kva.example"), "shop.bücher.example")
        XCTAssertNil(PaiIDN.unicode("example.com"))
    }

    func testMixedScriptsAreFlagged() {
        XCTAssertTrue(PaiIDN.mixesScripts("\(PaiIDN.decode("pple-43d")!).com"), "Cyrillic а in apple")
        XCTAssertFalse(PaiIDN.mixesScripts("bücher.example"))
        XCTAssertFalse(PaiIDN.mixesScripts("пример.com"))
        XCTAssertFalse(PaiIDN.mixesScripts("例え.jp"))
    }

    // MARK: The screen

    private func record(_ json: String) throws -> Value {
        try JSONDecoder().decode(Value.self, from: Data(json.utf8))
    }

    func testAFirstGrantsScreen() throws {
        let grant = try record(PaiDeviceKeyTests.grant)
        let binding = PaiChangeFormat.binding(kind: .grant, record: grant)
        XCTAssertEqual(binding.headline, "Pay all open invoices Keep each PDF")
        XCTAssertEqual(binding.quote, "Pay all open invoices\n\nKeep each PDF")
        XCTAssertEqual(binding.lines.map(\.label), ["Site", "Card", "Login", "Spending cap", "For", "Why"])
        XCTAssertEqual(binding.lines[1].value, "RB Personal · Visa 1234 · typed on accounts.example.com (and its payment frames)")
        XCTAssertTrue(binding.lines[3].value.hasPrefix("up to €100.00"))
        XCTAssertEqual(binding.lines[4].value, "2 hours after you approve")
        XCTAssertEqual(PaiChangeFormat.title(kind: .grant, record: grant), "Browser task")
        XCTAssertEqual(PaiGrantFormat.question(grant), "Approve the task on example.com, up to €100.00?")
        XCTAssertEqual(PaiChangeFormat.reason(binding), "Approve: Pay all open invoices Keep each PDF")
    }

    func testAnExtendsScreenSaysWhatItAdds() throws {
        let extend = try record(PaiDeviceKeyTests.extend)
        let binding = PaiChangeFormat.binding(kind: .grant, record: extend)
        XCTAssertEqual(binding.lines.first, PaiBindingLine(label: "Adds", value: "example.net, up to €150.00, for 1 hour, the new task text"))
        XCTAssertTrue(binding.lines.contains(PaiBindingLine(label: "Spent", value: "€17.90 so far")))
        XCTAssertTrue(binding.lines.contains(PaiBindingLine(label: "Replaces", value: "the grant in force")))
        XCTAssertEqual(PaiChangeFormat.title(kind: .grant, record: extend), "Extend browser task")
        XCTAssertEqual(PaiGrantFormat.question(extend), "Extend the task with example.net, up to €150.00, for 1 hour, the new task text?")
        let renew = try record(PaiDeviceKeyTests.extend.replacingOccurrences(of: #""adds":{"cap":15000,"minutes":60,"sites":["example.net"],"task":true,"vault":[]}"#, with: #""adds":{"sites":[],"vault":[]}"#))
        XCTAssertEqual(PaiGrantFormat.question(renew), "Renew the task for 1 hour?")
    }

    func testAnInternationalSiteAndNoCap() throws {
        let json = PaiDeviceKeyTests.grant
            .replacingOccurrences(of: #""sites":["example.com"]"#, with: #""sites":["example.com","xn--pple-43d.com"]"#)
            .replacingOccurrences(of: #""cap":{"amount":10000,"currency":"EUR"}"#, with: #""cap":null"#)
        let lines = PaiChangeFormat.binding(kind: .grant, record: try record(json)).lines
        let site = try XCTUnwrap(lines.first { $0.value.hasPrefix("xn--pple-43d.com") })
        XCTAssertTrue(site.flagged)
        XCTAssertTrue(site.value.contains("mixed scripts"), site.value)
        XCTAssertFalse(lines[0].flagged)
        XCTAssertEqual(lines.first { $0.label == "Spending cap" }?.value, "none: no vault card; a card a site keeps is caught only by the check")
    }

    func testTimeInHisWords() {
        XCTAssertEqual(PaiGrantFormat.minutes(45), "45 minutes")
        XCTAssertEqual(PaiGrantFormat.minutes(60), "1 hour")
        XCTAssertEqual(PaiGrantFormat.minutes(150), "2 h 30 min")
        XCTAssertEqual(PaiGrantFormat.minutes(720), "12 hours")
    }
}

/// Records written as Swift literals, for the cases above.
extension PaiCanonical.Value: @retroactive ExpressibleByStringLiteral, @retroactive ExpressibleByIntegerLiteral, @retroactive ExpressibleByBooleanLiteral,
    @retroactive ExpressibleByArrayLiteral, @retroactive ExpressibleByDictionaryLiteral {
    public init(stringLiteral value: String) { self = .string(value) }
    public init(integerLiteral value: Int64) { self = .int(value) }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(arrayLiteral elements: PaiCanonical.Value...) { self = .array(elements) }
    public init(dictionaryLiteral elements: (String, PaiCanonical.Value)...) { self = .object(Dictionary(uniqueKeysWithValues: elements)) }
}
