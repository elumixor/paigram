import CryptoKit
import XCTest
@testable import PaiGlance

/// The device key's bytes against pai's vectors (`protocol/device-key.ts`, the record hashes from pai's `canonical`),
/// signed with a software key: in the simulator only CryptoKit's bytes are under test. `testDeviceVector` prints one
/// `PAI_DEVICE_VECTOR {json}` line that pai's cross-verifier test (`src/core/device-assertion.test.ts`) runs through
/// pai, root's `apply`, the holder and the kill switch.
final class PaiDeviceKeyTests: XCTestCase {
    /// A fixed P-256 scalar, so the key's id, fingerprint and COSE are pai's literals.
    private let key = try! P256.Signing.PrivateKey(rawRepresentation: Data(hex: "c9afa9d845ba75166b5c215767b1d6934e50c3db36e89b127b8a622b120f6721"))
    private var spki: Data { key.publicKey.derRepresentation }
    private let publicKey = "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEYP7UuiVanTHJYet0xjVtaMBJuJI7Yfps5mliLmDyn7Z5A_4QCLi8maQa6elWKLxk8vGyDC1-n1F3o8KU1EYimQ"

    private static let unlock = #"{"kind":"op","agent":"root","connector":"pai","op":"unlock","args":{"minutes":15,"machines":["Mac","box"],"by":"v@x.com"},"reason":"Unlock commands for 15 min on Mac and box"}"#
    private static let unlockHash = "2f9f40b9f57639e7cd704f5f69afd56502d9c2c0fe7eb1427f33828599ebb916"
    /// pai's grant vectors (`protocol/device-key.test.ts` GRANT and EXTEND), the records as `opRecord` writes them.
    static let grant = #"{"agent":"viktor","args":{"cap":{"amount":10000,"currency":"EUR"},"grant":"4f1c0d1e-0000-4000-8000-000000000001","minutes":120,"sites":["example.com"],"spent":0,"task":"Pay all open invoices\n\nKeep each PDF","vault":[{"detail":"Visa 1234","item":"c1d2e3f4","kind":"card","name":"RB Personal","on":["https://accounts.example.com"]},{"detail":"viktor@https://accounts.example.com","item":"a1b2c3d4","kind":"login","name":"Example"}]},"connector":"browser","kind":"op","op":"task","reason":"Pay the open invoices"}"#
    static let grantHash = "79c5372563eb73ab19913bf99a939d1f3208654f1bf5dfc1afb752828b9f790e"
    static let extend = #"{"agent":"viktor","args":{"adds":{"cap":15000,"minutes":60,"sites":["example.net"],"task":true,"vault":[]},"cap":{"amount":15000,"currency":"EUR"},"extends":"4f1c0d1e-0000-4000-8000-000000000001","grant":"4f1c0d1e-0000-4000-8000-000000000002","minutes":60,"sites":["example.com","example.net"],"spent":1790,"task":"Zaplaťte všechny faktury","vault":[{"detail":"Visa 1234","item":"c1d2e3f4","kind":"card","name":"RB Personal","on":["https://accounts.example.com"]},{"detail":"viktor@https://accounts.example.com","item":"a1b2c3d4","kind":"login","name":"Example"}]},"connector":"browser","kind":"op","op":"task","reason":"Pay the open invoices"}"#
    static let extendHash = "97fbf7490681318806d26fb40ddc9b8fcadf94bde6049ad7b7304441d3a7cacc"
    static let grantNonce = String(repeating: "N", count: 43)
    private static let root = #"{"kind":"op","agent":"root","connector":"pai-root","op":"apply","args":{"name":"device-pins","sha256":"cdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcd","issued_at":1765800000},"reason":"Pin the paired iPhone keys"}"#
    private static let rootHash = "a15eeb249a0bf002e420ee9ae5e8748886911ce8a6faa5898faa62990a72a3d8"
    private static let datovka = #"{"kind":"op","agent":"lena","connector":"secrets","op":"datovka_send","args":{"box":"abc1234","box_id":"4trab5x","box_name":"Finanční úřad","subject":"Přiznání k DPH 11/2026","files":[{"name":"DPH.xml","sha256":"efefefefefefefefefefefefefefefefefefefefefefefefefefefefefefefef","bytes":1234},{"name":"b.pdf","sha256":"0101010101010101010101010101010101010101010101010101010101010101","bytes":9}],"at":1765800000000},"reason":"File the VAT return"}"#

    private func record(_ json: String) throws -> PaiCanonical.Value {
        try JSONDecoder().decode(PaiCanonical.Value.self, from: Data(json.utf8))
    }

    private func hex(_ data: Data) -> String { PaiChangeCheck.hex(data) }

    // MARK: Key

    func testIdFingerprintAndCoseArePaisVectors() {
        XCTAssertEqual(spki.count, 91)
        XCTAssertTrue(PaiDeviceKey.isKey(spki: spki))
        XCTAssertEqual(Base64URL.encode(spki), publicKey)
        XCTAssertEqual(PaiDeviceKey.keyId(spki: spki), "Wnp4zKSg9CDZvGK7Zpw8Jw")
        XCTAssertEqual(PaiDeviceKey.keyId(spki: spki).count, 22)
        XCTAssertEqual(PaiDeviceKey.fingerprint(spki: spki), "5a7a 78cc a4a0 f420 d9bc")
        // The holder's COSE is built from the SPKI's last 64 bytes (X‖Y): the layout pai derives it from.
        let cose = Data(hex: "a5010203262001215820") + spki.suffix(64).prefix(32) + Data(hex: "225820") + spki.suffix(32)
        XCTAssertEqual(hex(cose), "a501020326200121582060fed4ba255a9d31c961eb74c6356d68c049b8923b61fa6ce669622e60f29fb62258207903fe1008b8bc99a41ae9e95628bc64f2f1b20c2d7e9f5177a3c294d4462299")
    }

    func testOnlyAP256SpkiIsAKey() {
        XCTAssertFalse(PaiDeviceKey.isKey(spki: spki.dropLast()))
        XCTAssertFalse(PaiDeviceKey.isKey(spki: Data([0x31]) + spki.dropFirst()))
        XCTAssertFalse(PaiDeviceKey.isKey(spki: P384.Signing.PrivateKey().publicKey.derRepresentation))
    }

    // MARK: Assertion bytes

    func testAuthenticatorDataIsRpIdHashFlags05CounterZero() {
        let data = PaiDeviceKey.authenticatorData()
        XCTAssertEqual(data.count, 37)
        XCTAssertEqual(hex(data.prefix(32)), hex(Data(SHA256.hash(data: Data("pai.desk.atmagaming.com".utf8)))))
        XCTAssertEqual(data[32], 0x05)
        XCTAssertEqual(Array(data.suffix(4)), [0, 0, 0, 0])
        XCTAssertEqual(hex(data), "bfc1aa2fb4cf04e031e4ad8cc313cbf6e2a05c25dae4db98b9ed3138ceeca9e10500000000")
    }

    func testClientDataJSONIsExactForBothOrigins() {
        let challenge = Data(repeating: 7, count: 32)
        XCTAssertEqual(String(decoding: PaiDeviceKey.clientDataJSON(challenge: challenge), as: UTF8.self),
                       #"{"type":"webauthn.get","challenge":"BwcHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwc","origin":"https://pai.desk.atmagaming.com","crossOrigin":false}"#)
        XCTAssertEqual(String(decoding: PaiDeviceKey.clientDataJSON(challenge: challenge, origin: PaiDeviceKey.killswitchOrigin), as: UTF8.self),
                       #"{"type":"webauthn.get","challenge":"BwcHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwc","origin":"https://killswitch.pai.desk.atmagaming.com","crossOrigin":false}"#)
    }

    func testAssertionVerifiesWithThePublicKey() throws {
        let challenge = Data(repeating: 9, count: 32)
        let assertion = try sign(challenge, origin: PaiDeviceKey.origin)
        XCTAssertEqual(assertion.id, PaiDeviceKey.keyId(spki: spki))
        let authenticatorData = try XCTUnwrap(Base64URL.decode(assertion.authenticatorData))
        let clientData = try XCTUnwrap(Base64URL.decode(assertion.clientDataJSON))
        let signature = try P256.Signing.ECDSASignature(derRepresentation: try XCTUnwrap(Base64URL.decode(assertion.signature)))
        let publicKey = try P256.Signing.PublicKey(derRepresentation: spki)
        XCTAssertTrue(publicKey.isValidSignature(signature, for: authenticatorData + Data(SHA256.hash(data: clientData))))
        XCTAssertFalse(publicKey.isValidSignature(signature, for: PaiDeviceKey.signedBytes(challenge: challenge, origin: PaiDeviceKey.killswitchOrigin)))
        for value in [assertion.id, assertion.clientDataJSON, assertion.authenticatorData, assertion.signature] {
            XCTAssertFalse(value.contains("=") || value.contains("+") || value.contains("/"), value)
        }
        XCTAssertEqual(Set(assertion.json.keys), ["id", "clientDataJSON", "authenticatorData", "signature"])
    }

    // MARK: Canonical JSON

    func testCanonicalMatchesPai() throws {
        let cases: [(json: String, hex: String, sha: String)] = [
            (#"{"b":1,"a":[true,null,"é\n\"\\\u0001\u001f\u007f"],"Z":{"y":-5,"x":" "}}"#,
             "7b225a223a7b2278223a2220222c2279223a2d357d2c2261223a5b747275652c6e756c6c2c22c3a95c6e5c225c5c5c75303030315c75303031667f225d2c2262223a317d",
             "816b30210e558af2c2cce5a875a93c5b598da7bb7f9b614d049a2fd77f3df4b4"),
            // UTF-16 order: U+1F600 (D83D DE00) sorts before U+FF61.
            (#"{"é":1,"e":2,"😀":3,"｡":4,"":0}"#, "7b22223a302c2265223a322c22c3a9223a312c22f09f9880223a332c22efbda1223a347d",
             "9c810adc9a2e817282e91d0faf7dd8eabebda3f306ac7578524c827b0e911784"),
        ]
        for (json, expected, sha) in cases {
            let value = try record(json)
            XCTAssertEqual(hex(PaiCanonical.encode(value)), expected, json)
            XCTAssertEqual(PaiChangeCheck.hashOf(value), sha, json)
        }
        XCTAssertEqual(PaiChangeCheck.hashOf(try record(Self.unlock)), Self.unlockHash)
        XCTAssertEqual(PaiChangeCheck.hashOf(try record(Self.grant)), Self.grantHash)
        XCTAssertEqual(PaiChangeCheck.hashOf(try record(Self.extend)), Self.extendHash)
        XCTAssertEqual(PaiChangeCheck.hashOf(try record(Self.root)), Self.rootHash)
    }

    func testRecordsHoldOnlyWhatCanonicalWrites() {
        for json in [#"{"a":1.5}"#, #"{"a":9007199254740992}"#, #"{"a":-9223372036854775808}"#, #"{"a":"\ud800"}"#] {
            XCTAssertThrowsError(try record(json), json)
        }
        XCTAssertEqual(try record(#"{"a":9007199254740991}"#)["a"], .int(9_007_199_254_740_991))
    }

    // MARK: Kinds and challenges

    func testKindComesFromTheRecord() throws {
        XCTAssertEqual(PaiChangeCheck.signKind(try record(Self.grant)), .grant)
        XCTAssertEqual(PaiChangeCheck.signKind(try record(#"{"kind":"op","connector":"browser","op":"click"}"#)), .card)
        XCTAssertEqual(PaiChangeCheck.signKind(try record(Self.root)), .root)
        XCTAssertEqual(PaiChangeCheck.signKind(try record(Self.datovka)), .datovka)
        XCTAssertEqual(PaiChangeCheck.signKind(try record(Self.unlock)), .card)
        XCTAssertEqual(PaiChangeCheck.signKind(try record(#"{"kind":"op","agent":"a","connector":"github","op":"merge","args":{},"reason":"r"}"#)), .card)
        XCTAssertEqual(PaiChangeCheck.signKind(try record(#"{"kind":"op","connector":"pai-root","op":"apply"}"#)), .root)
        for json in [#"{"v":2,"id":"x"}"#, #"{"kind":"op","connector":1,"op":"x"}"#, #"{"kind":"other","connector":"a","op":"b"}"#, #"{"kind":"datovka_reg"}"#, #""op""#, "[]", "{}", "null"] {
            XCTAssertNil(PaiChangeCheck.signKind(try record(json)), json)
        }
    }

    func testTheWatchAndTheMacSignOnlyCardsAndGrants() throws {
        XCTAssertTrue(PaiChangeCheck.watchSigns(try record(Self.unlock)))
        XCTAssertTrue(PaiChangeCheck.watchSigns(try record(Self.grant)))
        XCTAssertFalse(PaiChangeCheck.watchSigns(try record(Self.root)))
        XCTAssertFalse(PaiChangeCheck.watchSigns(try record(Self.datovka)))
        XCTAssertFalse(PaiChangeCheck.watchSigns(try record("{}")))
        for kind in [PaiSignKind.card, .grant, .datovka, .root] {
            XCTAssertTrue(PaiChangeCheck.keySigns(.iphone, kind))
            XCTAssertEqual(PaiChangeCheck.keySigns(.watch, kind), kind == .card || kind == .grant)
            XCTAssertEqual(PaiChangeCheck.keySigns(.mac, kind), kind == .card || kind == .grant)
        }
    }

    func testBothDevicesCanWaitForAQueuedHolderWithoutExtendingTapValidity() {
        XCTAssertGreaterThan(PaiChangePath.tapTimeout, 130)
        XCTAssertGreaterThan(PaiChangePath.approveTimeout, 100)
        XCTAssertLessThan(PaiChangePath.approveTimeout, 120)
    }

    func testAnApprovalNeedOpensAsItsCard() {
        let hash = String(repeating: "a", count: 64)
        let base: [String: Any] = ["id": "run:7:approve", "question": "Approve the grant", "kind": "card", "createdAt": 1_765_800_000_000.0]
        XCTAssertEqual(PaiGlanceLiveSource.need(base.merging(["change": true, "hash": hash]) { $1 })?.id, "change:\(hash)")
        XCTAssertEqual(PaiGlanceLiveSource.need(base.merging(["change": true, "hash": "zz"]) { $1 })?.id, "run:7:approve")
        XCTAssertEqual(PaiGlanceLiveSource.need(base)?.id, "run:7:approve")
    }

    /// pai's own literals (`src/protocol/device-key.test.ts`), byte for byte.
    func testPaisVectors() throws {
        let paiKey = try XCTUnwrap(Base64URL.decode("MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAE0ZyWo_w2qlusXvwBEmnWB0WxSXb_yTd_vVshLb0IGIWQoK4MD8y02p434YzGMaNu74_DgPpQk5tFSkmZBVK6aA"))
        XCTAssertTrue(PaiDeviceKey.isKey(spki: paiKey))
        XCTAssertEqual(PaiDeviceKey.keyId(spki: paiKey), "aIfx0aqcUNJ6JQmgcdG7ag")
        XCTAssertEqual(PaiDeviceKey.fingerprint(spki: paiKey), "6887 f1d1 aa9c 50d2 7a25")
        let cose = Data(hex: "a5010203262001215820") + paiKey.suffix(64).prefix(32) + Data(hex: "225820") + paiKey.suffix(32)
        XCTAssertEqual(hex(cose), "a5010203262001215820d19c96a3fc36aa5bac5efc011269d60745b14976ffc9377fbd5b212dbd08188522582090a0ae0c0fccb4da9e37e18cc631a36eef8fc380fa50939b454a49990552ba68")
        XCTAssertEqual(String(decoding: PaiDeviceKey.clientDataJSON(challenge: Data(0..<32)), as: UTF8.self),
                       #"{"type":"webauthn.get","challenge":"AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8","origin":"https://pai.desk.atmagaming.com","crossOrigin":false}"#)

        let canonical = PaiCanonical.encode(try record(#"{"b":[1,true,null,"é"],"a":{"\uffff":1,"\ud83d\ude00":2},"A":-3}"#))
        XCTAssertEqual(String(decoding: canonical, as: UTF8.self), "{\"A\":-3,\"a\":{\"\u{1f600}\":2,\"\u{ffff}\":1},\"b\":[1,true,null,\"é\"]}")
        XCTAssertEqual(hex(Data(SHA256.hash(data: canonical))), "0540de1840d1e119bf81f38fc07d50377e3f81eaa1fabcd5219d755390c263f5")

        let hash = String(repeating: "0", count: 63) + "1"
        XCTAssertEqual(hex(PaiChangeCheck.cardChallenge(hash: hash, nonce: "bm9uY2Utb25l")), "dd2670f35ab11f7e3d7f1e6e9fb32f7ddf6c3118faa305dc7e085c5a86c3673b")
        XCTAssertEqual(hex(PaiChangeCheck.proofChallenge(publicKey: "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAE0ZyWo_w2qlusXvwBEmnWB0WxSXb_yTd_vVshLb0IGIWQoK4MD8y02p434YzGMaNu74_DgPpQk5tFSkmZBVK6aA")),
                       "c98b7b0312d4885c3eb4fe7bef6ea30ec16d6724004c8c5fef56863ba5ac567e")
        let datovka = try record(#"{"box":"fo","box_id":"abc1234","subject":"Žádost o výpis","files":[{"name":"žádost.pdf","sha256":"\#(String(repeating: "a", count: 64))","bytes":10}]}"#)
        XCTAssertEqual(hex(try XCTUnwrap(PaiChangeCheck.datovkaChallenge(args: datovka, nonce: String(repeating: "N", count: 43)))), "9161992079e201809c4f81f1b4111072ee5a16b65be09d02a73aab9026d12b17")
        let root = try record(#"{"kind":"op","agent":"root","connector":"pai-root","op":"apply","args":{"name":"device-pins","sha256":"\#(String(repeating: "b", count: 64))","issued_at":1765800000},"reason":"Pin the paired iPhone keys in root, the secrets holder and the kill switch"}"#)
        XCTAssertEqual(PaiChangeCheck.hashOf(try XCTUnwrap(PaiChangeCheck.rootRecord(root, issuedAt: 1_765_800_123))), "48bbda7f2a0295bf9cc85461b2a53e386ba40cb34b2fbf800144d8321cf408e3")
        XCTAssertEqual(root["args"]?["issued_at"], .int(1_765_800_000))
        XCTAssertEqual(hex(try PaiGrant.challenge(record: try record(Self.grant), nonce: Self.grantNonce)), "26a8b37e3e3e71b1037e8d800fb13f18c088fcb897aa5e36b96d448bb7560e1a")
        XCTAssertEqual(hex(try PaiGrant.challenge(record: try record(Self.extend), nonce: Self.grantNonce)), "7cc40b831ac73c6ca459371d7a96ab2a59449a801274c19302f244e96d601a22")
        XCTAssertNil(PaiChangeCheck.datovkaChallenge(args: try record(#"{"box":"fo","box_id":"abc1234","subject":"x","files":[]}"#), nonce: "n"))
    }

    func testEachChallenge() throws {
        let now = Date(timeIntervalSince1970: 1_765_800_100)
        let tap = PaiTap(nonce: "NONCE123", issuedAt: 1_765_800_123, expires: 0)
        XCTAssertEqual(hex(PaiChangeCheck.cardChallenge(hash: Self.unlockHash, nonce: "NONCE123")), "4895b51215cc2f39c828bec84c00674d1700f3606bf1cdc0f5da49f2b4025067")
        XCTAssertEqual(hex(try PaiChangeCheck.challenge(kind: .card, hash: Self.unlockHash, record: try record(Self.unlock), tap: tap, now: now)), "4895b51215cc2f39c828bec84c00674d1700f3606bf1cdc0f5da49f2b4025067")
        let grantTap = PaiTap(nonce: Self.grantNonce, issuedAt: nil, expires: 0)
        XCTAssertEqual(hex(try PaiChangeCheck.challenge(kind: .grant, hash: Self.grantHash, record: try record(Self.grant), tap: grantTap, now: now)),
                       "26a8b37e3e3e71b1037e8d800fb13f18c088fcb897aa5e36b96d448bb7560e1a")
        XCTAssertEqual(hex(try PaiChangeCheck.challenge(kind: .root, hash: Self.rootHash, record: try record(Self.root), tap: tap, now: now)), "d1f038e25e59fac5a96923118b9dc03efd0d7c77fb29121b2f641a377d4cd24b")
        let datovka = try record(Self.datovka)
        XCTAssertEqual(hex(try XCTUnwrap(PaiChangeCheck.datovkaChallenge(args: try XCTUnwrap(datovka["args"]), nonce: "HN1"))), "370490afadd30f6a5637316a764ab918b1b7f6ae2e5c2cba0b6e1e5b6ed2ef7d")
        XCTAssertEqual(hex(PaiChangeCheck.proofChallenge(publicKey: publicKey)), "ae35e3a9e9146233016b984a426aaa105e297409823fb856aa46953e4be725d4")
    }

    func testChallengesRefuseAMissingNonceAndAFarClock() throws {
        let unlock = try record(Self.unlock)
        XCTAssertThrowsError(try PaiChangeCheck.challenge(kind: .card, hash: Self.unlockHash, record: unlock, tap: PaiTap(nonce: nil, issuedAt: nil, expires: 0)))
        XCTAssertThrowsError(try PaiChangeCheck.challenge(kind: .grant, hash: Self.grantHash, record: try record(Self.grant), tap: PaiTap(nonce: "", issuedAt: nil, expires: 0)))
        let root = try record(Self.root)
        let late = Date(timeIntervalSince1970: 1_765_800_123 + 121)
        XCTAssertThrowsError(try PaiChangeCheck.challenge(kind: .root, hash: Self.rootHash, record: root, tap: PaiTap(nonce: nil, issuedAt: 1_765_800_123, expires: 0), now: late)) {
            XCTAssertEqual($0 as? PaiChangeCheck.Failure, .clock)
        }
    }

    func testWatchRejectsAValidButDifferentCardBeforeOfferingActions() throws {
        func response(_ hash: String, record: String) -> Data {
            Data(#"{"hash":"\#(hash)","status":"pending","record":\#(record)}"#.utf8)
        }
        let other = response(Self.unlockHash, record: Self.unlock)
        XCTAssertThrowsError(try PaiGlance.Change.decode(other, requested: Self.grantHash)) {
            XCTAssertEqual($0 as? PaiChangeCheck.Failure, .wrongChange)
        }
        let altered = response(Self.grantHash, record: Self.unlock)
        XCTAssertThrowsError(try PaiGlance.Change.decode(altered, requested: Self.grantHash)) {
            XCTAssertEqual($0 as? PaiChangeCheck.Failure, .forged)
        }
        let valid = try PaiGlance.Change.decode(response(Self.grantHash, record: Self.grant), requested: Self.grantHash)
        XCTAssertTrue(valid.isPending && valid.watchSigns)
    }

    func testCheckRefusesAnotherCardAForgedRecordAndADecidedOne() throws {
        let unlock = try record(Self.unlock)
        XCTAssertEqual(try PaiChangeCheck.check(requested: Self.unlockHash, hash: Self.unlockHash, status: "pending", record: unlock), .card)
        XCTAssertThrowsError(try PaiChangeCheck.check(requested: Self.unlockHash, hash: Self.rootHash, status: "pending", record: unlock)) {
            XCTAssertEqual($0 as? PaiChangeCheck.Failure, .wrongChange)
        }
        XCTAssertThrowsError(try PaiChangeCheck.check(requested: Self.rootHash, hash: Self.rootHash, status: "pending", record: unlock)) {
            XCTAssertEqual($0 as? PaiChangeCheck.Failure, .forged)
        }
        XCTAssertThrowsError(try PaiChangeCheck.check(requested: Self.unlockHash, hash: Self.unlockHash, status: "approved", record: unlock)) {
            XCTAssertEqual($0 as? PaiChangeCheck.Failure, .notPending("approved"))
        }
        XCTAssertThrowsError(try PaiChangeCheck.check(requested: "UPPER", hash: "UPPER", status: "pending", record: unlock))
        XCTAssertEqual(try PaiChangeCheck.check(requested: Self.grantHash, hash: Self.grantHash, status: "pending", record: try record(Self.grant)), .grant)
        let hidden = try record(Self.grant.replacingOccurrences(of: "Pay all", with: "Pay\u{200B} all"))
        let hiddenHash = PaiChangeCheck.hashOf(hidden)
        XCTAssertThrowsError(try PaiChangeCheck.check(requested: hiddenHash, hash: hiddenHash, status: "pending", record: hidden)) {
            XCTAssertEqual($0 as? PaiChangeCheck.Failure, .malformed("the task holds a control or format character other than a newline"))
        }
    }

    // MARK: What the screen shows

    func testBindingEscapesControlBidiAndNewlines() {
        XCTAssertEqual(PaiChangeFormat.escaped("a\nb\u{202E}c\u{2066}d\u{0007}e é"), "a\\nb\\u{202E}c\\u{2066}d\\u{7}e é")
    }

    func testBindingIsBuiltFromTheRecord() throws {
        let unlock = PaiChangeFormat.binding(kind: .card, record: try record(Self.unlock))
        XCTAssertEqual(unlock.headline, "Unlock commands for 15 min on Mac and box")
        XCTAssertEqual(unlock.lines.map(\.value), ["15", "Mac and box"])
        let op = PaiChangeFormat.binding(kind: .card, record: try record(#"{"kind":"op","agent":"a","connector":"github","op":"merge","args":{"pr":12,"repo":"x\n\u202ey"},"reason":"ship"}"#))
        XCTAssertEqual(op.lines.map(\.label), ["Connector", "Op", "pr", "repo", "Why"])
        XCTAssertEqual(op.lines[3].value, "x\\n\\u{202E}y")
        XCTAssertEqual(PaiChangeFormat.reason(op), "Approve: github merge")
        let datovka = PaiChangeFormat.binding(kind: .datovka, record: try record(Self.datovka))
        XCTAssertEqual(datovka.lines.filter { $0.label == "File" }.count, 2)
    }

    func testTitleFollowsTheBoxsCard() throws {
        let confirm = try record(Self.root.replacingOccurrences(of: "Pin the paired iPhone keys", with: #"Confirm new iPhone: add \"Vlad's iPhone\" (1dc8 b376 8a8f 6ddd 5e89)"#))
        XCTAssertEqual(PaiChangeFormat.title(kind: .root, record: confirm), "Confirm new iPhone")
        XCTAssertEqual(PaiChangeFormat.binding(kind: .root, record: confirm).headline, "Confirm new iPhone")
        XCTAssertEqual(PaiChangeFormat.reason(PaiChangeFormat.binding(kind: .root, record: confirm)), "Approve: Confirm new iPhone")
        let long = try record(Self.root.replacingOccurrences(of: "Pin the paired iPhone keys", with: "Pin the paired iPhone keys in root, the secrets holder and the kill switch"))
        let removal = try record(Self.root.replacingOccurrences(of: "Pin the paired iPhone keys", with: #"Remove Old iPhone from approvers: remove \"Old iPhone\" (1dc8)"#))
        XCTAssertEqual(PaiChangeFormat.title(kind: .root, record: removal), "Remove Old iPhone from approvers")
        XCTAssertEqual(PaiChangeFormat.title(kind: .root, record: long), "Confirm devices")
        let watch = try record(Self.root.replacingOccurrences(of: "Pin the paired iPhone keys", with: #"Confirm new Apple Watch: add \"Apple Watch\" (1dc8 b376 8a8f 6ddd 5e89)"#))
        XCTAssertEqual(PaiChangeFormat.title(kind: .root, record: watch), "Confirm new Apple Watch")
        XCTAssertEqual(PaiChangeFormat.title(kind: .card, record: try record(Self.unlock)), "Unlock commands for 15 min on Mac and box")
        let script = try record(Self.root.replacingOccurrences(of: "device-pins", with: "root-batch-28"))
        XCTAssertNil(PaiChangeFormat.title(kind: .root, record: script))
        XCTAssertEqual(PaiChangeFormat.binding(kind: .root, record: script).headline, "Run “root-batch-28” as root on the box")
        XCTAssertNil(PaiChangeFormat.title(kind: .datovka, record: try record(Self.datovka)))
    }

    func testRefusalsNeverSendHimToARescueRun() {
        for code in [PaiSignCode.noKey, .notPinned, .holder, .lapsed, .forged, .badAssertion, .alreadyPaired, .staleSignIn, .ticketGone, .nothingPinned] {
            let words = code.words(box: "")
            XCTAssertFalse(words.localizedCaseInsensitiveContains("rescue"), words)
            XCTAssertFalse(words.localizedCaseInsensitiveContains("pin"), words)
        }
    }

    // MARK: The pin script

    private func pinScript(_ lines: [String]) -> Data {
        Data((["#!/bin/bash", PaiPins.blockStart] + lines + [PaiPins.blockEnd, ")", "echo done", ""]).joined(separator: "\n").utf8)
    }

    func testPinBlockSplitsFromItsTemplate() throws {
        let line = "\(PaiDeviceKey.keyId(spki: spki)) iphone \(spki.base64EncodedString()) 1765800000000"
        let split = try XCTUnwrap(PaiPins.split(pinScript([line])))
        XCTAssertEqual(split.keys, [PaiPins.Key(id: PaiDeviceKey.keyId(spki: spki), kind: .iphone, spki: spki, createdAt: 1_765_800_000_000)])
        XCTAssertEqual(split.template, pinScript([]))
        let watch = try XCTUnwrap(PaiPins.split(pinScript([line.replacingOccurrences(of: " iphone ", with: " watch ")])))
        XCTAssertEqual(watch.keys.map(\.kind), [.watch])
        XCTAssertNil(PaiPins.split(pinScript([line.replacingOccurrences(of: " iphone ", with: " ipad ")])), "an unknown kind")
        XCTAssertNil(PaiPins.split(pinScript(["AAAA iphone \(spki.base64EncodedString()) 1"])), "an id that is not its key's")
        XCTAssertNil(PaiPins.split(pinScript([line + " extra"])))
        XCTAssertNil(PaiPins.split(Data((String(decoding: pinScript([line]), as: UTF8.self) + PaiPins.blockStart + "\n").utf8)), "two blocks")
        XCTAssertNil(PaiPins.keys(in: pinScript([line])), "not pai's template")
    }

    func testPaisPinScriptPinsItsKey() throws {
        let script = Data(paiPinsSample.utf8)
        XCTAssertEqual(try XCTUnwrap(PaiPins.keys(in: script)), [PaiPins.Key(id: PaiDeviceKey.keyId(spki: spki), kind: .iphone, spki: spki, createdAt: 1_765_800_000_000)])
        XCTAssertNil(PaiPins.keys(in: Data(paiPinsSample.replacingOccurrences(of: " iphone ", with: " watch ").utf8)), "no iPhone key")
        let other = P256.Signing.PrivateKey().publicKey.derRepresentation
        let swapped = paiPinsSample.replacingOccurrences(of: spki.base64EncodedString(), with: other.base64EncodedString())
        XCTAssertNil(PaiPins.keys(in: Data(swapped.utf8)), "a key line whose id is not its key's")
        XCTAssertNil(PaiPins.keys(in: Data(paiPinsSample.replacingOccurrences(of: "set -", with: "set +").utf8)), "a changed template")
    }
}

// MARK: - The vector pai's cross-verifier runs

extension PaiDeviceKeyTests {
    private func sign(_ challenge: Data, origin: String) throws -> PaiAssertion {
        PaiAssertion(spki: spki, challenge: challenge, origin: origin, signature: try key.signature(for: PaiDeviceKey.signedBytes(challenge: challenge, origin: origin)).derRepresentation)
    }

    private func vectorCase(_ kind: String, challenge: Data, origin: String = PaiDeviceKey.origin, inputs: [String: Any]) throws -> [String: Any] {
        inputs.merging(["kind": kind, "challenge": hex(challenge), "origin": origin, "assertion": try sign(challenge, origin: origin).json]) { $1 }
    }

    private func json(_ value: PaiCanonical.Value) throws -> Any {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
    }

    func testDeviceVector() throws {
        let tap = PaiTap(nonce: "NONCE123", issuedAt: Int64(Date().timeIntervalSince1970), expires: 0)
        let unlock = try record(Self.unlock), root = try record(Self.root), grant = try record(Self.grant), datovka = try record(Self.datovka)
        let cases = [
            try vectorCase("card", challenge: try PaiChangeCheck.challenge(kind: .card, hash: Self.unlockHash, record: unlock, tap: tap), inputs: ["record": try json(unlock), "hash": Self.unlockHash, "nonce": "NONCE123"]),
            try vectorCase("root", challenge: try PaiChangeCheck.challenge(kind: .root, hash: Self.rootHash, record: root, tap: tap), inputs: ["record": try json(root), "hash": Self.rootHash, "issuedAt": tap.issuedAt!]),
            try vectorCase("datovka", challenge: try PaiChangeCheck.challenge(kind: .datovka, hash: PaiChangeCheck.hashOf(datovka), record: datovka, tap: tap), inputs: ["record": try json(datovka), "nonce": "NONCE123"]),
            try vectorCase("grant", challenge: try PaiChangeCheck.challenge(kind: .grant, hash: Self.grantHash, record: grant, tap: PaiTap(nonce: Self.grantNonce, issuedAt: nil, expires: 0)),
                           inputs: ["record": try json(grant), "hash": Self.grantHash, "nonce": Self.grantNonce]),
            try vectorCase("killswitch", challenge: Data(repeating: 7, count: 32), origin: PaiDeviceKey.killswitchOrigin, inputs: [:]),
            try vectorCase("proof", challenge: PaiChangeCheck.proofChallenge(publicKey: publicKey), inputs: [:]),
        ]
        let vector: [String: Any] = ["publicKey": publicKey, "id": PaiDeviceKey.keyId(spki: spki), "fingerprint": PaiDeviceKey.fingerprint(spki: spki), "cases": cases]
        let data = try JSONSerialization.data(withJSONObject: vector, options: [.sortedKeys, .withoutEscapingSlashes])
        print("PAI_DEVICE_VECTOR \(String(decoding: data, as: UTF8.self))")
        // The line is longer than stdout's buffer: flushed now, its tail is not left to exit, after XCTest's own lines.
        fflush(stdout)
    }
}

private extension Data {
    init(hex: String) {
        self.init(stride(from: 0, to: hex.count, by: 2).map { offset in
            let start = hex.index(hex.startIndex, offsetBy: offset)
            return UInt8(hex[start..<hex.index(start, offsetBy: 2)], radix: 16)!
        })
    }
}

extension PaiDeviceKeyTests {
    /// Neither an arbitrarily slow challenge nor unlocking first may determine the other operation's start.
    func testFaceIDStartsBeforeSlowChallengeAndBothMustComplete() async throws {
        let began = expectation(description: "Face ID started")
        let requested = expectation(description: "Server tap started")
        let task = Task {
            try await PaiDeviceKeyStore.authorize(challenge: {
                requested.fulfill()
                await self.fulfillment(of: [began], timeout: 1)
                return Data([0x42])
            }, authenticate: {
                began.fulfill()
                await self.fulfillment(of: [requested], timeout: 1)
            })
        }
        let challenge = try await task.value
        XCTAssertEqual(challenge, Data([0x42]))
    }

    func testRefusedAndCancelledApprovalsCannotSign() async {
        enum Refusal: Error { case auth, server }
        do {
            _ = try await PaiDeviceKeyStore.authorize(challenge: { Data([1]) }, authenticate: { throw Refusal.auth })
            XCTFail("Face ID refused")
        } catch Refusal.auth {} catch { XCTFail("Expected user refusal") }
        do {
            _ = try await PaiDeviceKeyStore.authorize(challenge: { throw Refusal.server }, authenticate: {})
            XCTFail("The challenge was refused")
        } catch Refusal.server {} catch { XCTFail("Expected server refusal") }
        let task = Task {
            try await PaiDeviceKeyStore.authorize(challenge: { Data([1]) }, authenticate: {
                withUnsafeCurrentTask { $0?.cancel() }
            })
        }
        do {
            _ = try await task.value
            XCTFail("A dismissed card must not sign")
        } catch is CancellationError {} catch { XCTFail("Expected cancellation") }
    }
}
