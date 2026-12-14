import XCTest
@testable import PaiUI

/// The group chat's chips (a tap shows one agent, a long press adds or removes it), the Pending chip's count, `@`
/// mentions in the composer, and who a message goes to (`showing`: the chips on and the agents named).
@available(iOS 16.0, *)
@MainActor
final class PaiGroupChatTests: XCTestCase {
    private let filtersKey = "pai.groupFilters"
    private var heldFilters: Any?
    private var heldAgents: [PaiAgent] = []

    override func setUp() async throws {
        heldFilters = UserDefaults.standard.object(forKey: filtersKey)
        heldAgents = PaiChat.agents
    }

    override func tearDown() async throws {
        UserDefaults.standard.set(heldFilters, forKey: filtersKey)
        PaiChat.agents = heldAgents
    }

    private func agent(_ slug: String, _ name: String, person: String? = nil, status: String = "idle") -> PaiAgent {
        var agent = PaiAgent(slug: slug, name: name, kind: "sub", parent: "root", brief: nil, status: status, costUsd: nil, lastActive: nil, openTasks: nil)
        agent.personId = person
        return agent
    }

    private func need(_ agent: String?, ask: Int? = 1) -> PaiNeed {
        PaiNeed(kind: "ask", id: UUID().uuidString, askId: ask, draftId: nil, messageId: nil, session: nil, agent: agent, from: "", question: "", options: [], freeText: nil, priority: nil, link: nil, createdAt: 0, change: nil)
    }

    func testTapShowsThatAgentAloneLongPressAddsAndRemoves() {
        let chat = PaiGroupStore(store: PaiStore(), agents: ["lena"], spot: nil)
        chat.toggle(agent: "viktor")
        XCTAssertEqual(chat.filters, ["lena", "viktor"])
        chat.select(agent: "milan")
        XCTAssertEqual(chat.filters, ["milan"])
        chat.toggle(agent: "milan")
        XCTAssertEqual(chat.filters, [])
    }

    func testMessageGoesToTheChipsOnAndTheAgentsNamed() {
        PaiChat.agents = [agent("viktor", "Viktor", person: "p-viktor"), agent("lena", "Lena", person: "p-lena")]
        let store = PaiStore()
        let chat = PaiGroupStore(store: store, agents: ["lena"], spot: nil)
        chat.send(text: "ask @viktor about it", uploads: [], replyTo: nil)
        let sent = store.outbox.messages.last
        XCTAssertEqual(sent?.showing, ["lena", "viktor"])
        XCTAssertEqual(sent?.text, "ask [Viktor](https://people.desk.atmagaming.com/p/p-viktor) about it")
    }

    func testPendingCountsTheRowsItsViewListsFromTheAgentsShown() {
        let needs = [need("lena"), need("milan"), need(nil), need("lena", ask: nil)]
        XCTAssertEqual(PaiGroupStore.pendingCount(needs, filters: []), 3)
        XCTAssertEqual(PaiGroupStore.pendingCount(needs, filters: ["lena"]), 1)
        XCTAssertEqual(PaiGroupStore.pendingCount(needs, filters: ["root", "milan"]), 2)
    }

    func testAtWordOffersMatchingOpenAgents() {
        let agents = [agent("root", "Ari"), agent("viktor", "Viktor"), agent("vera", "Vera", status: "closed"), agent("lena", "Lena")]
        XCTAssertEqual(PaiMentions.query(in: "hello @vi"), "vi")
        XCTAssertEqual(PaiMentions.query(in: "@"), "")
        XCTAssertNil(PaiMentions.query(in: "mail me@x"))
        XCTAssertNil(PaiMentions.query(in: "@vi done"))
        XCTAssertEqual(PaiMentions.suggestions(for: "v", among: agents).map(\.slug), ["viktor"])
        XCTAssertEqual(PaiMentions.suggestions(for: "en", among: agents).map(\.slug), ["lena"])
        XCTAssertEqual(PaiMentions.complete("ask @vi", with: agents[1]), "ask @Viktor ")
    }

    func testNamedAgentsBecomeTheirPeopleLinks() {
        let agents = [agent("viktor", "Viktor", person: "p1"), agent("milan", "Milan")]
        let resolved = PaiMentions.resolve("@Viktor and @milan, not me@viktor.cz", among: agents)
        XCTAssertEqual(resolved.text, "[Viktor](https://people.desk.atmagaming.com/p/p1) and @milan, not me@viktor.cz")
        XCTAssertEqual(resolved.agents, ["viktor"])
    }
}
