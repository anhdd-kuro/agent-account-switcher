import Foundation

enum DesktopApplication {
    static let path = "/Applications/ChatGPT.app"
    static let name = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
    static let resourcesPath = "\(path)/Contents/Resources"
    static let bundleIDs: Set<String> = ["com.openai.codex", "com.openai.chat"]

    static func codexCLIPaths(in resources: String = resourcesPath) -> [String] {
        [
            "\(resources)/codex-cli/bin/codex",
            "\(resources)/codex-cli/CodexCLI.app/Contents/MacOS/codex",
            "\(resources)/codex"
        ]
    }

    static func bundledCodexPath(in resources: String = resourcesPath) -> String? {
        codexCLIPaths(in: resources).first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static func computerUseConfig(_ config: String, servicePath: String, resources: String = resourcesPath) -> String {
        let envHeader = #"(?m)^[ \t]*\[mcp_servers\.node_repl\.env\][ \t]*(?:#[^\r\n]*)?$"#
        let tableHeader = #"(?m)^[ \t]*\["#
        let start = config.range(of: envHeader, options: .regularExpression)
            .map { config.lineRange(for: $0).upperBound } ?? config.startIndex
        let end = config.range(of: tableHeader, options: .regularExpression, range: start..<config.endIndex)?
            .lowerBound ?? config.endIndex
        let env = start..<end
        let knownPaths = codexCLIPaths(in: resources).map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
        let cliPattern = #"(?m)^[ \t]*CODEX_CLI_PATH[ \t]*=[ \t]*"(?:\#(knownPaths))""#
        let servicePattern = #"(?m)^[ \t]*SKY_CUA_SERVICE_PATH[ \t]*=[ \t]*"[^"\r\n]*""#
        let quotedValue = #""[^"\r\n]*""#
        var updated = String(config[env])

        if let cli = updated.range(of: cliPattern, options: .regularExpression),
           let value = updated.range(of: quotedValue, options: .regularExpression, range: cli),
           !FileManager.default.isExecutableFile(atPath: String(updated[value].dropFirst().dropLast())),
           let bundledCodex = bundledCodexPath(in: resources) {
            updated.replaceSubrange(value, with: "\"\(bundledCodex)\"")
        }

        if let service = updated.range(of: servicePattern, options: .regularExpression),
           let value = updated.range(of: quotedValue, options: .regularExpression, range: service) {
            updated.replaceSubrange(value, with: "\"\(servicePath)\"")
        } else if let cli = updated.range(of: cliPattern, options: .regularExpression) {
            let indent = updated[cli].prefix { $0 == " " || $0 == "\t" }
            let line = updated[updated.lineRange(for: cli)]
            let ending = line.last(where: \.isNewline)
                ?? updated[..<cli.lowerBound].last(where: \.isNewline)
                ?? config[..<start].last(where: \.isNewline)
            let newline = ending == "\r\n" ? "\r\n" : "\n"
            updated.insert(contentsOf: "\(indent)SKY_CUA_SERVICE_PATH = \"\(servicePath)\"\(newline)", at: cli.lowerBound)
        }
        return config.replacingCharacters(in: env, with: updated)
    }

    static func matches(bundleID: String?, name: String?) -> Bool {
        bundleIDs.contains(bundleID?.lowercased() ?? "") || ["codex", "chatgpt"].contains(name?.lowercased() ?? "")
    }
}
