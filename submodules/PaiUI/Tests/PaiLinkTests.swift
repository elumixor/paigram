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
        XCTAssertEqual(link("https://pai.desk.atmagaming.com/t/79cca741-aa?msg=6563&s=Qx3"), PaiLink(agents: [], spot: .message(6563)))
        XCTAssertEqual(link("https://pai.desk.atmagaming.com/?selected=lena;tomas&msg=7"), PaiLink(agents: ["lena", "tomas"], spot: .message(7)))
    }

    func testSelectedAgentsLinkShowsThem() {
        XCTAssertEqual(link("https://pai.desk.atmagaming.com/?selected=lena;tomas"), PaiLink(agents: ["lena", "tomas"], spot: nil))
    }

    func testCardLinkOpensAtTheCard() {
        XCTAssertEqual(link("https://pai.desk.atmagaming.com/ask/674"), PaiLink(agents: [], spot: .ask(674)))
        XCTAssertEqual(link("https://pai.desk.atmagaming.com/draft/18/"), PaiLink(agents: [], spot: .draft(18)))
        XCTAssertNil(link("https://pai.desk.atmagaming.com/ask/latest"))
    }

    func testAgentChatLinkShowsThatAgent() {
        XCTAssertEqual(link("https://pai.desk.atmagaming.com/a/tomas"), PaiLink(agents: ["tomas"], spot: nil))
        XCTAssertEqual(link("https://pai.desk.atmagaming.com/a/nora-3f9a01c2"), PaiLink(agents: ["nora"], spot: nil))
        XCTAssertEqual(link("https://pai.desk.atmagaming.com/a/code-review"), PaiLink(agents: ["code-review"], spot: nil))
    }

    func testCardSpotFindsTheRowThatDrawsTheCard() {
        let card = PaiLogMessage(id: 1, from: "tomas", to: "user", kind: "ask", body: "", meta: meta(ask: 674), createdAt: 0)
        let answer = PaiLogMessage(id: 2, from: "user", to: "tomas", kind: "answer", body: "", meta: meta(ask: 674), createdAt: 0)
        XCTAssertTrue(PaiLink.Spot.ask(674).matches(card))
        XCTAssertFalse(PaiLink.Spot.ask(674).matches(answer))
        XCTAssertFalse(PaiLink.Spot.ask(675).matches(card))
        XCTAssertTrue(PaiLink.Spot.message(2).matches(answer))
        XCTAssertTrue(PaiLink.Spot.draft(18).matches(PaiLogMessage(id: 3, from: "tomas", to: "user", kind: "chat", body: "", meta: meta(draft: 18), createdAt: 0)))
    }

    private func meta(ask: Int? = nil, draft: Int? = nil) -> PaiLogMessage.Meta {
        var meta = PaiLogMessage.Meta()
        meta.askId = ask
        meta.draftId = draft
        return meta
    }

    func testOtherAddressesAreNoGroupChatLink() {
        XCTAssertNil(link("https://pai.desk.atmagaming.com/t/79cca741"))
        XCTAssertNil(link("https://pai.desk.atmagaming.com/settings"))
        XCTAssertNil(link("https://keep.desk.atmagaming.com/p/abc123?msg=4"))
        XCTAssertNil(link("https://example.com/?selected=lena"))
    }

    @MainActor
    func testMessageLinkWidensChipsThatMayHideIt() {
        XCTAssertEqual(PaiGroupStore.opening(["lena"], agents: [], spot: .message(5)), [])
        XCTAssertEqual(PaiGroupStore.opening(["lena"], agents: ["tomas"], spot: .message(5)), [])
        XCTAssertEqual(PaiGroupStore.opening(["lena", "tomas"], agents: ["tomas"], spot: .ask(5)), ["lena", "tomas"])
    }

    @MainActor
    func testAgentLinkShowsItAndPlainOpenKeepsChips() {
        XCTAssertEqual(PaiGroupStore.opening(["lena"], agents: ["tomas"], spot: nil), ["tomas"])
        XCTAssertEqual(PaiGroupStore.opening(["lena"], agents: [], spot: nil), ["lena"])
    }

    func testSuiteLinksAreRecords() {
        let text = "Done: https://keep.desk.atmagaming.com/p/3f2a9c1e. See [Tomas's note](https://pai.desk.atmagaming.com/t/79cca741-aa?msg=6563), not https://example.com/p/1."
        let found = PaiPill.matches(text: text)
        XCTAssertEqual(found.map(\.ref.urn), ["keep:page/3f2a9c1e", "pai:thread/79cca741-aa#msg/6563"])
        XCTAssertEqual(found.map(\.label), [nil, "Tomas's note"])
        XCTAssertEqual(found.first.map { (text as NSString).substring(with: $0.range) }, "https://keep.desk.atmagaming.com/p/3f2a9c1e")
    }
}
