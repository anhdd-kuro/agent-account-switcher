import Foundation

/// Finds the CLI config folders that hold additional Codex, Claude Code, and Antigravity sign-ins.
enum ConfigFolders {
    enum Provider: String, CaseIterable {
        case codex
        case claude
        case antigravity

        var defaultName: String { self == .antigravity ? ".gemini" : ".\(rawValue)" }
        var displayName: String { self == .antigravity ? "Antigravity" : rawValue.capitalized }
    }

    static let suffixes = ["work", "personal", "01", "02"]

    static func expand(_ input: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL? {
        let path = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard path.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        if path == "~" || path.hasPrefix("~/") {
            return home.appendingPathComponent(String(path.dropFirst(2)), isDirectory: true).standardizedFileURL
        }
        return path.hasPrefix("/") ? URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL : nil
    }

    /// `~/.codex-work`, `~/.codex_personal`, `~/.claude-01` and so on.
    static func discovered(_ provider: Provider, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        suffixes.flatMap { suffix in
            ["-", "_"].map { home.appendingPathComponent(provider.defaultName + $0 + suffix, isDirectory: true).standardizedFileURL }
        }.filter(isDirectory)
    }

    static func all(_ provider: Provider, manual: [URL], excluding: [URL] = [],
                    home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        var seen = Set(excluding.map(identity))
        return (discovered(provider, home: home) + manual).filter { isDirectory($0) && seen.insert(identity($0)).inserted }
    }

    static func isDirectory(_ url: URL) -> Bool {
        var directory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &directory) && directory.boolValue
    }

    static func identity(_ url: URL) -> String { url.resolvingSymlinksInPath().standardizedFileURL.path }
}
