import Cocoa

public final class ApiEnvironment {
    public static var apiId:Int32 {
        return (Bundle.main.object(forInfoDictionaryKey: "PaigramApiId") as? NSNumber)?.int32Value ?? 0
    }
    public static var apiHash:String {
        return Bundle.main.object(forInfoDictionaryKey: "PaigramApiHash") as? String ?? ""
    }

    public static var bundleId: String {
        return "com.elumixor.paigram.mac"
    }
    public static var intentsBundleId: String {
        return teamId + "." + bundleId + ".FocusIntents"
    }
    public static var teamId: String {
        return Bundle.main.object(forInfoDictionaryKey: "PaigramTeam") as? String ?? ""
    }



    public static var containerURL: URL? {
        guard let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let directory = root.appendingPathComponent("Paigram", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            return directory
        } catch {
            return nil
        }
    }

    public static func migrate() {}
    public static var legacyContainerURL: URL? { containerURL }

    public static var group: String {
        return teamId + "." + bundleId
    }

    public static var appData: Data {
        let apiData = evaluateApiData() ?? ""
        let dict:[String: String] = ["bundleId": bundleId, "data": apiData]
        return try! JSONSerialization.data(withJSONObject: dict, options: [])
    }
    public static var language: String {
        return "macos"
    }

    public static var prefixList:[String] {
        return ["debug", "stable", "appstore", "beta"]
    }

    public static var resolvedDeviceName:[String : String]? {
        if let file = Bundle.main.path(forResource: "mac_devices", ofType: "txt") {
            if let string = try? String(contentsOf: .init(fileURLWithPath: file)) {
                let lines = string.components(separatedBy: "\n\n")

                var result:[String : String] = [:]
                for line in lines {
                    let resolved = line.components(separatedBy: "\n")
                    if resolved.count == 2 {
                        result[resolved[1]] = resolved[0]
                    }
                }

                return result
            }
        }
        return nil
    }

    public static var prefix: String {
        var prefix: String = ""
        switch Configuration.value(for: .source) {
        case "DEBUG":
            prefix = "debug"
        case "STABLE":
            prefix = "stable"
        case "APP_STORE":
            prefix = "appstore"
        default:
            prefix = "beta"
        }
        return prefix
    }

    public static var version: String {
        var suffix: String = ""

        suffix = Configuration.value(for: .source) ?? "DEBUG"
        let shortVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] ?? ""
        return "\(shortVersion) \(suffix)"
    }

    public static var premiumProductId: String {
        return "org.telegram.telegramPremium.monthly"
    }
}
