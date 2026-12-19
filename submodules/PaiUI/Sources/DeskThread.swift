import Foundation

/// Rebuild the destination from a thread key. A push cannot select a different origin or page.
public enum DeskThread {
    public static let home = URL(string: "https://messages.desk.atmagaming.com/")!

    public static func url(_ input: URL) -> URL? {
        guard input.scheme == "https", input.host?.lowercased() == home.host,
              input.user == nil, input.password == nil, input.port == nil,
              input.path.isEmpty || input.path == "/",
              let key = URLComponents(url: input, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "t" })?.value,
              !key.isEmpty, key.count <= 500 else { return nil }
        return destination(key)
    }

    /// A person can have several services. A notification selects the one that generated it.
    static func source(_ url: URL, key: String) -> String {
        if key.hasPrefix("telegram:") { return "telegram" }
        guard key.hasPrefix("person:"), let source = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "source" })?.value,
              source.range(of: "^[a-z0-9-]{1,40}$", options: .regularExpression) != nil else { return "" }
        return source
    }

    public static func destination(_ key: String) -> URL {
        var result = URLComponents(url: home, resolvingAgainstBaseURL: false)!
        result.queryItems = [URLQueryItem(name: "t", value: key)]
        result.percentEncodedQuery = result.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return result.url ?? home
    }
}
