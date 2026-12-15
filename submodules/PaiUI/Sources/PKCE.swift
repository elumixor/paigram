import CryptoKit
import Foundation
import PaiGlance
import Security

/// PKCE (RFC 7636, S256) for pairing this iPhone: the pair sheet's ticket is bound to this verifier, which only the
/// app that opened the sheet holds.
enum PKCE {
    /// 32 random bytes as base64url: 43 characters, all in the verifier alphabet.
    static func makeVerifier() -> String {
        Base64URL.encode(randomBytes(32))
    }

    static func challenge(for verifier: String) -> String {
        Base64URL.encode(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    static func randomBytes(_ count: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        precondition(status == errSecSuccess, "SecRandomCopyBytes failed: \(status)")
        return Data(bytes)
    }
}
