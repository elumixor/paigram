import XCTest
@testable import PaiUI

/// A run's card reads pai's `meta.run` shape whole (every ask kind, unknown kinds and states tolerated), survives the
/// chat's cache, and answers with the press body the box takes (`POST /runs/:id/press {step, button, text?}`).
@available(iOS 16.0, *)
final class PaiRunTests: XCTestCase {
    private static let row = """
    {"id": 812, "from": "lena", "to": "user", "kind": "notice", "body": "Open the DIP", "createdAt": 1764590000000,
     "meta": {"run": {"id": 41, "owner": "viktor", "goal": "Open the DIP at Fio", "subtitle": "fio.cz", "icon": "globe",
      "state": "waiting", "createdAt": 1764590000000, "steps": [
       {"id": "start", "title": "Your iPhone", "state": "done", "answer": {"text": "Approved", "by": "you"},
        "detail": ["click Sign in", ""], "startedAt": 1764590000000, "endedAt": 1764590008000,
        "buttons": [{"id": "log", "label": "Log", "url": "https://pai.desk.atmagaming.com/log"}]},
       {"id": "grant", "title": "Your iPhone", "state": "needs_you",
        "ask": {"kind": "approve", "hash": "ab12", "change": {"hash": "ab12", "status": "pending", "expires": 1764590300000, "grant": {"taskId": 12},
         "record": {"kind": "op", "agent": "viktor", "connector": "browser", "op": "task", "reason": "Pay it",
          "args": {"grant": "4f1c0d1e-0000-4000-8000-000000000001", "task": "Pay the ČEZ invoice", "sites": ["fio.cz"], "vault": [],
           "cap": {"amount": 12000, "currency": "CZK"}, "spent": 0, "minutes": 120}}}},
        "buttons": [{"id": "edit", "label": "Edit"}]},
       {"id": "attempt.1", "title": "Attempt 1", "state": "running", "message": "Opens the invoice",
        "image": "/browser-tasks/12/attempt.1.png", "live": "/m/browser/ui/?tab=3", "buttons": [{"id": "stop", "label": "Stop"}]},
       {"id": "edit.1", "title": "Edit the task", "state": "needs_you", "ask": {"kind": "input", "question": "The task", "value": "Pay the ČEZ invoice\\nKeep the PDF"},
        "buttons": [{"id": "save", "label": "Save", "primary": true}]},
       {"id": "sms", "title": "SMS code", "state": "needs_you", "message": "Sent to •••334",
        "ask": {"kind": "code", "sentTo": "•••334", "length": 6, "expiresAt": 1764590400000},
        "buttons": [{"id": "resend", "label": "Resend"}, {"id": "send", "label": "Send", "primary": true}]},
       {"id": "bank", "title": "Confirm in the bank app", "state": "needs_you", "ask": {"kind": "confirm_on_phone", "digits": "42", "expiresAt": 1764590500000}},
       {"id": "which", "title": "Which account?", "state": "needs_you", "ask": {"kind": "choice", "question": "Which account?"},
        "buttons": [{"id": "o0", "label": "Personal"}, {"id": "o1", "label": "Business", "icon": "package"}]},
       {"id": "note", "title": "Reference", "state": "needs_you", "ask": {"kind": "input", "question": "What reference?"},
        "buttons": [{"id": "ok", "label": "Send", "primary": true}]},
       {"id": "pw", "title": "sudo", "state": "needs_you", "ask": {"kind": "input", "question": "Password", "secret": true}},
       {"id": "do", "title": "Plug in the key", "state": "needs_you", "ask": {"kind": "instruction", "text": "Plug it in, then Done"},
        "buttons": [{"id": "done", "label": "Done"}]},
       {"id": "look", "title": "Captcha", "state": "needs_you", "ask": {"kind": "live_view", "url": "https://box/live", "text": "Solve it"}},
       {"id": "later", "title": "Future", "state": "blocked", "ask": {"kind": "hologram"}, "progress": 0.5}
      ]}}}
    """

    private func decodeRow() throws -> PaiLogMessage {
        try JSONDecoder().decode(PaiLogMessage.self, from: Data(Self.row.utf8))
    }

    private func decodedRun() throws -> PaiRun {
        try XCTUnwrap(try decodeRow().meta.run)
    }

    func testBrowserOnlyShowsPendingDecisionsAndNeverLoadsScreenshotsUntilRequested() throws {
        let run = try decodedRun()
        XCTAssertTrue(run.compactBrowser)
        let visible = run.visibleSteps(expanded: false)
        XCTAssertEqual(visible, run.steps.filter { $0.state == .needsYou })
        XCTAssertTrue(visible.contains { $0.id == "grant" })
        XCTAssertEqual(run.visibleSteps(expanded: true), run.steps)
        XCTAssertNil(run.steps[2].disclosedImage(false))
        XCTAssertEqual(run.steps[2].disclosedImage(true), "/browser-tasks/12/attempt.1.png")

        let task = #"{"id":1,"owner":"a","goal":"Read news","description":"Internal instructions","icon":"globe","state":"done","steps":[{"id":"old","title":"Old approval","state":"needs_you"}]}"#
        let done = try JSONDecoder().decode(PaiRun.self, from: Data(task.utf8))
        XCTAssertEqual(done.goal, "Read news")
        XCTAssertEqual(done.description, "Internal instructions")
        XCTAssertTrue(done.visibleSteps(expanded: false).isEmpty)
        let plain = task.replacingOccurrences(of: "globe", with: "terminal").replacingOccurrences(of: "done", with: "running")
        let normal = try JSONDecoder().decode(PaiRun.self, from: Data(plain.utf8))
        XCTAssertFalse(normal.compactBrowser)
        XCTAssertEqual(normal.visibleSteps(expanded: false).count, 1)
    }

    func testFoldedBrowserPaymentWarningSurvivesLegacyAndCurrentFailures() throws {
        for field in ["message", "paymentWarning"] {
            let json = #"{"id":"retry","title":"Retry","state":"needs_you","\#(field)":"Payment may have gone through. Check before retrying."}"#
            let step = try JSONDecoder().decode(PaiRun.Step.self, from: Data(json.utf8))
            XCTAssertEqual(step.retryWarning, "Payment may have gone through. Check before retrying.")
        }
        XCTAssertNil(try decodedRun().steps[2].retryWarning)
    }

    func testMigratedCallsDoNotLeaveMessagesOrDayMarkers() throws {
        let migrated = Self.row.replacingOccurrences(of: #""meta": {"run""#, with: #""meta": {"callStored": "telegram::call:123", "run""#)
        let row = try JSONDecoder().decode(PaiLogMessage.self, from: Data(migrated.utf8))
        XCTAssertTrue(PaiGroupItems.build(rows: [row], pending: [], busy: [], newSince: nil).isEmpty)
        XCTAssertFalse(PaiGroupItems.build(rows: [try decodeRow()], pending: [], busy: [], newSince: nil).isEmpty)
    }

    func testReviewAttachmentUsesTheShortTitle() throws {
        let json = #"{"file":"1234567890abcdef.html","name":"report.html","size":83444,"title":"Daily review · 29 Dec"}"#
        let report = try JSONDecoder().decode(PaiArtifact.self, from: Data(json.utf8))
        XCTAssertEqual(report.attachmentLabel, "Daily review · 29 Dec")
    }

    func testRunDecodesWithEveryAskKind() throws {
        let run = try decodedRun()
        XCTAssertEqual(run.id, 41)
        XCTAssertEqual(run.owner, "viktor")
        XCTAssertEqual(run.state, .waiting)
        XCTAssertEqual(run.steps.map(\.id), ["start", "grant", "attempt.1", "edit.1", "sms", "bank", "which", "note", "pw", "do", "look", "later"])

        let start = run.steps[0]
        XCTAssertEqual(start.state, .done)
        XCTAssertEqual(start.answer, try JSONDecoder().decode(PaiRun.Answer.self, from: Data(#"{"text":"Approved","by":"you"}"#.utf8)))
        XCTAssertEqual(start.detail, ["click Sign in", ""])
        XCTAssertEqual(start.buttons.first?.url, "https://pai.desk.atmagaming.com/log")
        XCTAssertNil(start.waiting)

        guard case let .approve(hash, change) = run.steps[1].ask else { return XCTFail("approve") }
        XCTAssertEqual(hash, "ab12")
        XCTAssertTrue(change.isPending)
        XCTAssertTrue(change.isGrant)
        XCTAssertEqual(change.grant?.taskId, 12)
        XCTAssertEqual(change.question(headline: run.steps[1].title), "Approve the task on fio.cz, up to 120.00 CZK?")
        XCTAssertEqual(run.steps[1].buttons.map(\.id), ["edit"])

        let attempt = run.steps[2]
        XCTAssertNil(attempt.ask)
        XCTAssertEqual(attempt.image, "/browser-tasks/12/attempt.1.png")
        XCTAssertEqual(attempt.live, "/m/browser/ui/?tab=3")
        XCTAssertEqual(run.steps[3].ask, .input(question: "The task", secret: false, value: "Pay the ČEZ invoice\nKeep the PDF"))

        XCTAssertEqual(run.steps[4].ask, .code(sentTo: "•••334", length: 6, expiresAt: 1764590400000, wrong: false))
        XCTAssertEqual(run.steps[5].ask, .confirmOnPhone(digits: "42", expiresAt: 1764590500000))
        XCTAssertEqual(run.steps[6].ask, .choice(question: "Which account?"))
        XCTAssertEqual(run.steps[6].buttons.map(\.label), ["Personal", "Business"])
        XCTAssertEqual(run.steps[7].ask, .input(question: "What reference?", secret: false, value: nil))
        XCTAssertEqual(run.steps[8].ask, .input(question: "Password", secret: true, value: nil))
        XCTAssertEqual(run.steps[9].ask, .instruction(text: "Plug it in, then Done"))
        XCTAssertEqual(run.steps[10].ask, .liveView(url: "https://box/live", text: "Solve it"))
    }

    func testAChangeWithNoGrantAsksAsBefore() throws {
        let root = #"{"hash": "cd34", "status": "pending", "op": {"connector": "pai-root", "op": "apply", "args": {"name": "fix"}}, "record": {"kind": "op", "connector": "pai-root", "op": "apply"}}"#
        let change = try JSONDecoder().decode(PaiChange.self, from: Data(root.utf8))
        XCTAssertFalse(change.isGrant)
        XCTAssertEqual(change.question(headline: "Root"), "Run “fix” as root on the box?")
    }

    func testUnknownStateAndAskKindAreTolerated() throws {
        let later = try decodedRun().steps[11]
        XCTAssertEqual(later.state, .pending)
        XCTAssertNil(later.ask)
        XCTAssertEqual(later.progress, 0.5)
        // A run from before the approve kind (a build's old cache) reads as a step with no ask.
        let old = #"{"id": "passkey", "title": "Your passkey", "state": "needs_you", "ask": {"kind": "passkey", "hash": "ab12", "change": {"hash": "ab12", "status": "pending"}}}"#
        XCTAssertNil(try JSONDecoder().decode(PaiRun.Step.self, from: Data(old.utf8)).ask)
    }

    func testRunWaitsOnYouUntilItEnds() throws {
        XCTAssertTrue(try decodedRun().waitsOnYou)
        let ended = Self.row.replacingOccurrences(of: #""state": "waiting""#, with: #""state": "cancelled""#)
        let row = try JSONDecoder().decode(PaiLogMessage.self, from: Data(ended.utf8))
        XCTAssertEqual(row.meta.run?.state, .cancelled)
        XCTAssertEqual(row.meta.run?.waitsOnYou, false)
    }

    func testRunRowIsNoPlainWords() throws {
        XCTAssertFalse(PaiGroupItems.isWords(try decodeRow()))
    }

    func testRunSurvivesTheCache() throws {
        let row = try decodeRow()
        let cached = try JSONDecoder().decode(PaiLogMessage.self, from: try JSONEncoder().encode(row))
        XCTAssertEqual(cached.meta.run, row.meta.run)
    }

    func testPressBodyCarriesStepButtonAndTypedText() {
        XCTAssertEqual(PaiRun.pressBody(step: "sms", button: "send", text: "123456"), ["step": "sms", "button": "send", "text": "123456"])
        XCTAssertEqual(PaiRun.pressBody(step: "which", button: "o1", text: nil), ["step": "which", "button": "o1"])
        XCTAssertEqual(PaiRun.pressBody(step: "note", button: "ok", text: "  "), ["step": "note", "button": "ok"])
    }

    func testTypedAnswerGoesWithThePrimaryButton() throws {
        let run = try decodedRun()
        XCTAssertEqual(run.steps[4].submit?.id, "send")
        XCTAssertEqual(run.steps[6].submit?.id, "o0")
        XCTAssertEqual(run.steps[3].submit?.id, "save")
        XCTAssertNil(run.steps[0].submit)
    }

    func testNeedIdMatchesTheBox() {
        XCTAssertEqual(PaiRun.needId(run: 41, step: "sms"), "run:41:sms")
    }

    func testIconsMapToSymbols() {
        XCTAssertEqual(PaiRun.symbol("globe"), "globe")
        XCTAssertEqual(PaiRun.symbol("package"), "shippingbox")
        XCTAssertNil(PaiRun.symbol("not-an-icon"))
    }
}
