import Foundation
import XCTest
@testable import PaiUI

final class DeskHistoryTests: XCTestCase {
    private func message(_ channel: String?, _ at: Double = 0, sender: String = "Alex",
                         direction: String = "in", subject: String = "", isGroup: Bool? = true) -> History.Message {
        History.Message(id: UUID().uuidString, direction: direction, threadTitle: "Team", fromName: sender,
            text: "Hello", subject: subject, channel: channel, thread: nil, topic: nil, link: nil,
            isGroup: isGroup, parts: [], at: at)
    }

    func testEmailReadingOrder() throws {
        let data = Data(#"{"id":"1","direction":"in","threadTitle":"Team","fromName":"A","text":"Original","subject":"","channel":"email","parts":[],"at":0,"digest":{"summary":"**Today**","actions":[{"label":"Open","url":"https://example.org"}]},"excerpt":"Extract"}"#.utf8)
        var row = try JSONDecoder().decode(History.Message.self, from: data)
        XCTAssertEqual(row.reading, "**Today**")
        XCTAssertEqual(row.digest?.actions?.first?.label, "Open")
        row.summary = "Manual"
        XCTAssertEqual(row.reading, "Manual")
        row.summary = " "
        row.digest = nil
        XCTAssertEqual(row.reading, "Extract")
        XCTAssertEqual(row.text, "Original")
        var chat = message("whatsapp")
        chat.summary = "Old"
        XCTAssertNil(chat.reading)
    }

    func testLinkOnlyPart() throws {
        let data = Data(#"{"kind":"link","url":"https://example.org/article","name":"Read"}"#.utf8)
        let part = try JSONDecoder().decode(History.Message.Part.self, from: data)
        XCTAssertEqual(part.name, "Read")
        XCTAssertEqual(part.url, "https://example.org/article")
    }

    func testMessageMarkupPreservesDestinations() {
        guard #available(iOS 16.0, *) else { return }
        let value = DeskMarkup.render("**[https://label.org](https://site.org/a_(b))**\n<u>Now</u> https://example.org/path. [bad](javascript:alert(1))")
        XCTAssertEqual(String(value.characters), "https://label.org\nNow https://example.org/path. bad")
        XCTAssertEqual(value.runs.compactMap { $0.link?.absoluteString }, ["https://site.org/a_(b)", "https://example.org/path"])
        XCTAssertTrue(value.runs.contains { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true })
        XCTAssertTrue(value.runs.contains { $0.underlineStyle != nil })
    }

    func testMixedPersonHistoryStaysOnSelectedService() {
        let whatsapp = message("whatsapp")
        let legacy = message(nil)
        let mail = message("email")
        let history = History(messages: [whatsapp, mail, legacy, message("telegram")], telegram: nil)
        XCTAssertEqual(history.scoped(to: "whatsapp").messages.map(\.id), [whatsapp.id, legacy.id])
        XCTAssertEqual(history.scoped(to: "email").messages.map(\.id), [mail.id, legacy.id])
        XCTAssertEqual(history.scoped(to: "").messages.map(\.id), [whatsapp.id, mail.id, legacy.id])
    }

    func testSnapshotsStayWithinTheWorkspaceServiceAndThread() {
        let snapshots = DeskSnapshots()
        let whatsapp = DeskConversation(key: "person:42", service: "whatsapp", title: "Alex")
        let mail = DeskConversation(key: whatsapp.key, service: "email", title: whatsapp.title)
        let other = DeskConversation(key: "person:43", service: whatsapp.service, title: whatsapp.title)
        let row = message("whatsapp")
        snapshots[whatsapp] = History(messages: [row], telegram: nil)
        XCTAssertEqual(snapshots[whatsapp]?.messages.first?.id, row.id)
        XCTAssertNil(snapshots[mail])
        XCTAssertNil(snapshots[other])
        XCTAssertNil(DeskSnapshots()[whatsapp])
        snapshots[whatsapp] = History(messages: [], telegram: nil)
        XCTAssertEqual(snapshots[whatsapp]?.messages.count, 0)
    }

    func testGroupAuthorSurvivesLegacyHistoryWithoutGroupFlag() {
        XCTAssertEqual(message("whatsapp").groupSender(title: "Team"), "Alex")
        XCTAssertEqual(message(nil, isGroup: nil).groupSender(title: "Team"), "Alex")
        XCTAssertNil(message("whatsapp", direction: "out").groupSender(title: "Team"))
        XCTAssertNil(message("whatsapp", isGroup: false).groupSender(title: "Alex Smith"))
        XCTAssertNil(message(nil, isGroup: nil).groupSender(title: "Alex"))
    }

    @MainActor
    func testAgentTextPreservesRichContent() {
        guard #available(iOS 16.0, *) else { return }
        XCTAssertTrue(PaiTextMessage.isPlain("Sounds good 👍"))
        for rich in ["**Done**", "First\nSecond", "keep:page/123456", "[task](https://example.com)", "- check"] {
            XCTAssertFalse(PaiTextMessage.isPlain(rich), rich)
        }
    }

    @MainActor
    func testDateHeadersUseLocalNoonWithoutChangingMessageTime() {
        guard #available(iOS 16.0, *) else { return }
        let calendar = Calendar.current
        let date = calendar.startOfDay(for: Date())
        let header = PaiChatItem.ItemView.timestamp(for: date, dayHeader: true)
        let noon = Date(timeIntervalSince1970: TimeInterval(header))
        XCTAssertEqual(calendar.component(.hour, from: noon), 12)
        XCTAssertTrue(calendar.isDate(noon, inSameDayAs: date))
        XCTAssertEqual(PaiChatItem.ItemView.timestamp(for: date, dayHeader: false), Int32(date.timeIntervalSince1970))
    }

    func testRunsRespectDirectionSenderDateAndSubject() {
        let noon = Calendar.current.startOfDay(for: Date()).addingTimeInterval(12 * 3600).timeIntervalSince1970 * 1000
        let first = message("viber", noon)
        XCTAssertTrue(first.joins(message("viber", noon + 299999)))
        XCTAssertFalse(first.joins(message("viber", noon + 300000)))
        XCTAssertFalse(first.joins(message("viber", noon, direction: "out")))
        XCTAssertFalse(first.joins(message("viber", noon, sender: "Pat")))
        XCTAssertFalse(first.joins(message("viber", noon, subject: "Reminder")))
        XCTAssertFalse(first.joins(message("whatsapp", noon)))
        XCTAssertFalse(first.joins(nil))
        let midnight = first.day.timeIntervalSince1970 * 1000
        XCTAssertFalse(message("viber", midnight).joins(message("viber", midnight - 1)))
    }
}
