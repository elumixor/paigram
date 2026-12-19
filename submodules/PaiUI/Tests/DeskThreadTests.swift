import Foundation
import XCTest
@testable import PaiUI

final class DeskThreadTests: XCTestCase {
    func testPreservesLiteralPlusAndReservedCharacters() throws {
        for key in ["a+b@work", "telegram::42", "команда & ?/#"] {
            let url = DeskThread.destination(key)
            XCTAssertFalse(url.absoluteString.contains("+"))
            XCTAssertEqual(DeskThread.url(url), url)
            XCTAssertEqual(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value, key)
        }
    }

    func testOnlyAcceptsMessagesThreads() {
        for value in ["http://messages.desk.atmagaming.com/?t=42", "https://messages.desk.atmagaming.com.evil.example/?t=x", "https://messages.desk.atmagaming.com/?t=", "https://messages.desk.atmagaming.com/other?t=x"] {
            XCTAssertNil(URL(string: value).flatMap(DeskThread.url))
        }
        let url = URL(string: "https://messages.desk.atmagaming.com/?t=telegram%3A%3A42&next=other")!
        XCTAssertEqual(DeskThread.url(url), DeskThread.destination("telegram::42"))
    }

    func testNativePeerNamespaceAndReplyTarget() {
        func target(_ group: Bool, _ link: String? = nil, topic: String? = nil, thread: String = "42") -> DeskTelegramTarget {
            DeskTelegramTarget(thread: thread, isGroup: group, topic: topic, link: link, id: "telegram::42:9", owner: "@owner")
        }
        let dm = target(false, "https://t.me/Someone")
        XCTAssertEqual(dm.kind, .user)
        XCTAssertEqual(dm.username, "Someone")
        XCTAssertEqual(dm.messageNumber, 9)
        XCTAssertEqual(target(true).kind, .group)
        XCTAssertEqual(target(true, "https://t.me/somechannel/9").kind, .channel)
        let forum = target(true, "https://t.me/c/42/9", topic: "7")
        XCTAssertEqual(forum.kind, .channel)
        XCTAssertEqual(forum.topicNumber, 7)
        XCTAssertNil(forum.username)
        XCTAssertNil(target(true, "https://t.me/c/43/9").kind)
        XCTAssertNil(target(true, "https://example.com/c/42/9").kind)
        XCTAssertNil(target(false, topic: "7").kind)
        XCTAssertNil(target(true, topic: "4294967296").kind)
        XCTAssertNil(target(false, thread: "43").messageNumber)
        for value in ["0", "042", "-10042", "person:7", "1099511627776"] {
            XCTAssertNil(target(false, thread: value).kind)
        }
        XCTAssertTrue(dm.matchesAccount(number: 7, username: "Owner", accountCount: 2))
        XCTAssertFalse(dm.matchesAccount(number: 7, username: "Other", accountCount: 1))
        let disconnected = DeskTelegramTarget(thread: "42", isGroup: false, topic: nil, link: nil, id: "telegram::42:9", owner: "")
        XCTAssertFalse(disconnected.matchesAccount(number: 7, username: nil, accountCount: 1))
        let legacy = DeskTelegramTarget(thread: "42", isGroup: false, topic: nil, link: nil, id: "telegram::42:9", owner: nil)
        XCTAssertTrue(legacy.matchesAccount(number: 7, username: nil, accountCount: 1))
        XCTAssertFalse(legacy.matchesAccount(number: 7, username: nil, accountCount: 2))
    }

    func testMixedPersonPushKeepsService() {
        let url = URL(string: "https://messages.desk.atmagaming.com/?t=person%3A7&source=email")!
        XCTAssertEqual(DeskThread.source(url, key: "person:7"), "email")
        XCTAssertEqual(DeskThread.source(url, key: "telegram:42"), "telegram")
        XCTAssertEqual(DeskThread.source(url, key: "whatsapp:42"), "")
    }
}
