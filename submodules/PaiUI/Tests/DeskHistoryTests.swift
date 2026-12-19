import Foundation
import XCTest
@testable import PaiUI

final class DeskHistoryTests: XCTestCase {
    private func message(_ channel: String?, _ at: Double = 0, sender: String = "Alex",
                         direction: String = "in", subject: String = "") -> History.Message {
        History.Message(id: UUID().uuidString, direction: direction, threadTitle: "Team", fromName: sender,
            text: "Hello", subject: subject, channel: channel, thread: nil, topic: nil, link: nil,
            isGroup: true, parts: [], at: at)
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
