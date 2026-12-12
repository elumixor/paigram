import XCTest
@testable import PaiUI

/// The three things pai web got on 1 Dec: the line under his message saying where it was sent (`destination`), "How was
/// it classified" (`GET /messages/:id/routing`), and `@` offering threads beside agents.
@available(iOS 16.0, *)
@MainActor
final class PaiThreadsParityTests: XCTestCase {
    private func agent(_ slug: String, _ name: String, person: String? = nil, status: String = "idle", projects: [PaiAgent.Project]? = nil) -> PaiAgent {
        var agent = PaiAgent(slug: slug, name: name, kind: "sub", parent: "root", brief: nil, status: status, costUsd: nil, lastActive: nil, openTasks: nil)
        agent.personId = person
        agent.projects = projects
        return agent
    }

    private func row(_ json: String) throws -> PaiLogMessage {
        try JSONDecoder().decode(PaiLogMessage.self, from: Data(json.utf8))
    }

    // MARK: Destination line

    /// The shape the box draws on his row (pai `message-destination.test.ts`: authors and threads as they are now).
    func testDestinationDecodesTheBoxShape() throws {
        let his = try row("""
        {"id":7,"from":"user","to":"group","kind":"chat","body":"did the DIP open?","meta":{"reached":{"act":["viktor"],"know":["lena"]},"projects":["11111111-1111-4111-8111-111111111111"]},"createdAt":1,
         "author":{"kind":"user","id":"user","name":"You","avatar":null},
         "destination":{"agents":[{"kind":"agent","id":"viktor","name":"Viktor","avatar":null}],"threads":[{"id":"11111111-1111-4111-8111-111111111111","title":"Fio DIP"}]}}
        """)
        XCTAssertEqual(his.destination?.agents.map(\.id), ["viktor"])
        XCTAssertEqual(his.destination?.agents.first?.name, "Viktor")
        XCTAssertNil(his.destination?.agents.first?.avatar)
        XCTAssertEqual(his.destination?.threads.map(\.title), ["Fio DIP"])
        XCTAssertEqual(PaiDestinationLine.label(his.destination!), "Sent to Viktor, in #Fio DIP")
    }

    /// A group: every face; sent to everyone (no field, or nothing in it): nothing drawn.
    func testDestinationGroupAndEveryone() throws {
        let group = try row("""
        {"id":8,"from":"user","to":"group","kind":"chat","body":"x","meta":{},"createdAt":1,
         "destination":{"agents":[{"kind":"agent","id":"viktor","name":"Viktor","avatar":"/avatars/viktor.png"},{"kind":"agent","id":"lena","name":"Lena","avatar":null}],"threads":[]}}
        """)
        XCTAssertEqual(group.destination?.agents.map(\.id), ["viktor", "lena"])
        XCTAssertEqual(PaiDestinationLine.who(group.destination!.agents[0]).avatar, PaiAvatars.address("/avatars/viktor.png"))
        XCTAssertNil(try row(#"{"id":9,"from":"user","to":"group","kind":"chat","body":"hello all","meta":{},"createdAt":1}"#).destination)
        XCTAssertNil(try row(#"{"id":10,"from":"user","to":"group","kind":"chat","body":"x","meta":{},"createdAt":1,"destination":{"agents":[],"threads":[]}}"#).destination)
        // A malformed destination drops the line, never the row.
        XCTAssertNil(try row(#"{"id":11,"from":"user","to":"group","kind":"chat","body":"x","meta":{},"createdAt":1,"destination":"viktor"}"#).destination)
    }

    // MARK: How was it classified

    private let traceJSON = """
    {"messageId":7,"at":1764626400000,"purpose":"route","model":"decider-v3",
     "input":{"message":"did the DIP open?","written_to":"group","recent":[{"from":"user"}]},
     "prompt":{"who:viktor":{"type":"choice","instructions":"Does Viktor act?","criteria":{"act":"works on it","know":"keeps it in mind","none":"not for it"}},
               "who:lena":{"type":"choice","instructions":"Does Lena act?","criteria":{"act":"a","know":"b","none":"c"}},
               "project:viktor":{"type":"choice","instructions":"Which thread?","criteria":{"p0":"Fio DIP","none":"none of them"}}},
     "output":{"who:viktor":{"type":"choice","choice":"act","confidence":0.91,"probabilities":{"act":0.91,"know":0.06,"none":0.03,"extra":0.0}},
               "who:lena":{"type":"choice","choice":"none","confidence":0.8,"probabilities":{"act":0.1,"know":0.1,"none":0.8}},
               "project:viktor":{"type":"choice","choice":"p0","confidence":0.7,"probabilities":{"p0":0.7,"none":0.3}}},
     "decision":{"outcome":"acts: viktor","act":["viktor"],"know":[],"threads":["Fio DIP"]},
     "cut":[]}
    """

    func testTraceQuestionsDecisiveFirstWithTheirProbabilities() throws {
        let trace = try JSONDecoder().decode(PaiRoutingTrace.self, from: Data(traceJSON.utf8))
        let names = ["viktor": "Viktor", "lena": "Lena"]
        let questions = try XCTUnwrap(trace.questions { names[$0] ?? $0 })
        XCTAssertEqual(questions.map(\.key), ["project:viktor", "who:viktor", "who:lena"])
        XCTAssertEqual(questions.map(\.title), ["Which of Viktor's threads?", "Viktor: act, know or none?", "Lena: act, know or none?"])
        // A numbered option is named by its words; an option only the output has is listed too.
        XCTAssertEqual(questions[0].pickedName, "Fio DIP")
        XCTAssertEqual(questions[1].options.map(\.option), ["act", "know", "none", "extra"])
        XCTAssertEqual(questions[1].options.first?.p, 0.91)
        XCTAssertFalse(questions[2].decisive)
        XCTAssertEqual(trace.finalDecision?.act, ["viktor"])
        XCTAssertEqual(trace.finalDecision?.threads, ["Fio DIP"])
        XCTAssertEqual(trace.saw?.first(where: { $0.key == "written to" })?.value, "group")
        XCTAssertTrue(PaiRoutingTrace.pretty(trace.output).contains("\"confidence\" : 0.91"))
    }

    /// A part cut at the size cap is its text: shown as it is, not as questions.
    func testCutPromptIsShownAsText() throws {
        let cut = try JSONDecoder().decode(PaiRoutingTrace.self, from: Data(#"{"messageId":7,"at":1,"purpose":"route","model":"m","input":"{\"message\":\"x","prompt":"{\"who:viktor","output":{},"decision":{},"cut":["input","prompt"]}"#.utf8))
        XCTAssertNil(cut.questions { $0 })
        XCTAssertNil(cut.saw)
        XCTAssertTrue(cut.isCut("prompt"))
        XCTAssertEqual(PaiRoutingTrace.pretty(cut.prompt), "{\"who:viktor")
    }

    func testClassifiedLoadsTheTraceOrSaysThereIsNone() async throws {
        let trace = try JSONDecoder().decode(PaiRoutingTrace.self, from: Data(traceJSON.utf8))
        var asked: [Int] = []
        let found = PaiClassifiedModel(messageId: 7) { asked.append($0); return trace }
        await found.fetch()
        XCTAssertEqual(asked, [7])
        XCTAssertEqual(found.state, .loaded(trace))

        // The box's 404 (`json({ error }, 404)`) comes through the client as its reason.
        let reason = "No classification was kept for this message: it was routed by code alone, or sent before traces were kept."
        let missing = PaiClassifiedModel(messageId: 8) { _ in throw PaiClientError(message: reason) }
        await missing.fetch()
        XCTAssertEqual(missing.state, .missing(reason))

        let silent = PaiClassifiedModel(messageId: 9) { _ in throw PaiClientError(message: "") }
        await silent.fetch()
        XCTAssertEqual(silent.state, .missing(PaiClassifiedModel.noTrace))
    }

    // MARK: @ threads

    private var team: [PaiAgent] {
        [
            agent("viktor", "Viktor", person: "p-viktor", projects: [.init(id: "11111111-1111-4111-8111-111111111111", title: "Fio DIP"), .init(id: "22222222-2222-4222-8222-222222222222", title: "Old thing", active: false)]),
            agent("lena", "Lena", person: "p-lena", projects: [.init(id: "33333333-3333-4333-8333-333333333333", title: "Lena taxes")]),
            agent("vera", "Vera", status: "closed", projects: [.init(id: "44444444-4444-4444-8444-444444444444", title: "Closed agent's")]),
        ]
    }

    func testAgentProjectsDecodeAndOnlyActiveAreListed() throws {
        let json = #"[{"slug":"viktor","name":"Viktor","kind":"sub","projects":[{"id":"a1","url":"u","title":"Fio DIP","status":"doing","open":true,"active":true},{"id":"a2","title":"Done","active":false},{"title":"no id","active":true},{"id":"a3","title":7}]}]"#
        let agents = try JSONDecoder().decode([PaiAgent].self, from: Data(json.utf8))
        XCTAssertEqual(PaiMentions.threads(among: agents).map(\.id), ["a1"])
    }

    func testAtOffersThreadsBesideAgents() {
        XCTAssertEqual(PaiMentions.items(for: "", among: team).map(\.id), ["agent:viktor", "agent:lena", "project:11111111-1111-4111-8111-111111111111", "project:33333333-3333-4333-8333-333333333333"])
        XCTAssertEqual(PaiMentions.items(for: "fio", among: team).map(\.id), ["project:11111111-1111-4111-8111-111111111111"])
        // A thread is found by its agent's name too, after the agent itself.
        XCTAssertEqual(PaiMentions.items(for: "vik", among: team).map(\.id), ["agent:viktor", "project:11111111-1111-4111-8111-111111111111"])
        let fio = PaiMentions.items(for: "fio", among: team)[0]
        XCTAssertEqual(PaiMentions.complete("did the @fi", with: fio), "did the @Fio DIP ")
    }

    /// Picking a thread routes the message into it: its Keep page link in his words (pai `scope-projects.mentioned`).
    func testPickedThreadIsSentAsItsKeepLink() {
        let resolved = PaiMentions.resolve("did the @Fio DIP open? ask @Lena about @Lena taxes", among: team)
        XCTAssertEqual(resolved.text, "did the [#Fio DIP](https://keep.desk.atmagaming.com/p/11111111-1111-4111-8111-111111111111) open? ask [Lena](https://people.desk.atmagaming.com/p/p-lena) about [#Lena taxes](https://keep.desk.atmagaming.com/p/33333333-3333-4333-8333-333333333333)")
        XCTAssertEqual(resolved.agents, ["lena"])
    }

    func testSendingAThreadMentionPostsItsLink() {
        let held = PaiChat.agents
        defer { PaiChat.agents = held }
        PaiChat.agents = team
        let store = PaiStore()
        let chat = PaiGroupStore(store: store, agents: [], spot: nil)
        chat.send(text: "@Fio DIP status?", uploads: [], replyTo: nil)
        XCTAssertEqual(store.outbox.messages.last?.text, "[#Fio DIP](https://keep.desk.atmagaming.com/p/11111111-1111-4111-8111-111111111111) status?")
    }
}
