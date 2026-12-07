import Foundation

/// Where this run of the app keeps its data. Launching with `-MyTimeProfile <name>` gives the run
/// its own database and preferences, so development and test runs never touch real data.
public struct AppEnvironment {
    public let profile: String?
    public let dataDirectory: URL
    public let defaults: UserDefaults

    public var databaseURL: URL { dataDirectory.appendingPathComponent("mytime.sqlite") }
    public var backupsDirectory: URL { dataDirectory.appendingPathComponent("Backups", isDirectory: true) }

    public init(profile: String?, dataDirectory: URL, defaults: UserDefaults) {
        self.profile = profile
        self.dataDirectory = dataDirectory
        self.defaults = defaults
    }

    public static func live() throws -> AppEnvironment {
        let profile = Self.profileName(from: UserDefaults.standard.string(forKey: "MyTimeProfile"))
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                  appropriateFor: nil, create: true)
        let directory = support.appendingPathComponent(profile.map { "MyTime-\($0)" } ?? "MyTime", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        var defaults = UserDefaults.standard
        if let profile, let suite = UserDefaults(suiteName: "\(Bundle.main.bundleIdentifier ?? "MyTime").\(profile)") {
            defaults = suite
        }
        return AppEnvironment(profile: profile, dataDirectory: directory, defaults: defaults)
    }

    /// Letters, digits, "-" and "_" only, so the name is safe in a folder and a preferences domain.
    static func profileName(from raw: String?) -> String? {
        guard let raw else { return nil }
        let allowed = raw.unicodeScalars.filter {
            CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_"
        }
        let name = String(String.UnicodeScalarView(allowed))
        return name.isEmpty ? nil : name
    }
}
