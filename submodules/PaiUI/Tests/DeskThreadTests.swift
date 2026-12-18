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
}
