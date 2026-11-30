import XCTest
@testable import PaiUI

/// pai's links open the group chat (`PaiLink`, universal links and taps inside it) with the right chips
/// (`PaiGroupStore.opening`), and render as pills (`PaiPill.matches`), not raw addresses.
@available(iOS 16.0, *)
final class PaiLinkTests: XCTestCase {
    private func link(_ text: String) -> PaiLink? {
        URL(string: text).flatMap(PaiLink.init)
    }

    func testMessageLinkOpensAtTheMessage() {
        XCTAssertEqual(link("https://pai.desk.atmagaming.com/t/79cca741-aa?msg=6563&s=Qx3"), PaiLink(agents: [], message: 6563))
        XCTAssertEqual(link("https://pai.desk.atmagaming.com/?selected=lena;tomas&msg=7"), PaiLink(agents: ["lena", "tomas"], message: 7))
    }

    func testSelectedAgentsLinkShowsThem() {
        XCTAssertEqual(link("https://pai.desk.atmagaming.com/?selected=lena;tomas"), PaiLink(agents: ["lena", "tomas"], message: nil))
    }

    func testOtherAddressesAreNoGroupChatLink() {
        XCTAssertNil(link("https://pai.desk.atmagaming.com/t/79cca741"))
        XCTAssertNil(link("https://pai.desk.atmagaming.com/settings"))
        XCTAssertNil(link("https://keep.desk.atmagaming.com/p/abc123?msg=4"))
        XCTAssertNil(link("https://example.com/?selected=lena"))
    }

    @MainActor
    func testMessageLinkWidensChipsThatMayHideIt() {
        XCTAssertEqual(PaiGroupStore.opening(["lena"], agents: [], message: 5), [])
        XCTAssertEqual(PaiGroupStore.opening(["lena"], agents: ["tomas"], message: 5), [])
        XCTAssertEqual(PaiGroupStore.opening(["lena", "tomas"], agents: ["tomas"], message: 5), ["lena", "tomas"])
    }

    @MainActor
    func testAgentLinkShowsItAndPlainOpenKeepsChips() {
        XCTAssertEqual(PaiGroupStore.opening(["lena"], agents: ["tomas"], message: nil), ["tomas"])
        XCTAssertEqual(PaiGroupStore.opening(["lena"], agents: [], message: nil), ["lena"])
    }

    func testSuiteLinksAreRecords() {
        let text = "Done: https://keep.desk.atmagaming.com/p/3f2a9c1e. See [Tomas's note](https://pai.desk.atmagaming.com/t/79cca741-aa?msg=6563), not https://example.com/p/1."
        let found = PaiPill.matches(text: text)
        XCTAssertEqual(found.map(\.ref.urn), ["keep:page/3f2a9c1e", "pai:thread/79cca741-aa#msg/6563"])
        XCTAssertEqual(found.map(\.label), [nil, "Tomas's note"])
        XCTAssertEqual(found.first.map { (text as NSString).substring(with: $0.range) }, "https://keep.desk.atmagaming.com/p/3f2a9c1e")
    }
}
