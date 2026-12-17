import CryptoKit
import Darwin
import Foundation

struct ClaudeUsageReading: Codable, Equatable {
    struct Quota: Codable, Equatable {
        let remainingPercent: Int
        let resetAt: Date?
    }

    let fiveHour: Quota?
    let weekly: Quota?
    let observedAt: Date
}

enum ClaudeStatusline {
    private static let captureFlag = "--claude-statusline"
    private static let forwardFlag = "--claude-statusline-forward"
    private static let maximumInputBytes = 1024 * 1024
    private static let maximumSettingsBytes = 4 * 1024 * 1024
    private static let maximumAge: TimeInterval = 6 * 60 * 60

    private struct StatuslinePayload: Decodable {
        struct Limits: Decodable {
            struct Window: Decodable {
                let used_percentage: Double
                let resets_at: Double?

                func quota(at now: Date) -> ClaudeUsageReading.Quota? {
                    guard used_percentage.isFinite, (0...100).contains(used_percentage) else { return nil }
                    let reset = resets_at.map(Date.init(timeIntervalSince1970:))
                    guard reset.map({ $0 > now }) != false else { return nil }
                    return .init(remainingPercent: Int((100 - used_percentage).rounded()), resetAt: reset)
                }
            }

            let fiveHour: Window?
            let weekly: Window?

            init(from decoder: Decoder) throws {
                let windows = try decoder.container(keyedBy: CodingKeys.self)
                fiveHour = try? windows.decode(Window.self, forKey: .fiveHour)
                weekly = try? windows.decode(Window.self, forKey: .weekly)
            }

            private enum CodingKeys: String, CodingKey {
                case fiveHour = "five_hour"
                case weekly = "seven_day"
            }
        }

        let rate_limits: Limits?
    }

    static func reading(from data: Data, now: Date) -> ClaudeUsageReading? {
        guard data.count <= maximumInputBytes,
              let limits = (try? JSONDecoder().decode(StatuslinePayload.self, from: data))?.rate_limits else { return nil }
        let fiveHour = limits.fiveHour?.quota(at: now)
        let weekly = limits.weekly?.quota(at: now)
        guard fiveHour != nil || weekly != nil else { return nil }
        return ClaudeUsageReading(fiveHour: fiveHour, weekly: weekly, observedAt: now)
    }

    static func latest(now: Date = Date(), cache: URL? = nil) -> ClaudeUsageReading? {
        guard let data = try? readFile(cache ?? cacheURL(), upTo: 4096),
              let reading = try? JSONDecoder().decode(ClaudeUsageReading.self, from: data),
              (-60...maximumAge).contains(now.timeIntervalSince(reading.observedAt)) else { return nil }
        func current(_ quota: ClaudeUsageReading.Quota?) -> ClaudeUsageReading.Quota? {
            guard let quota, (0...100).contains(quota.remainingPercent),
                  quota.resetAt.map({ $0 > now }) != false else { return nil }
            return quota
        }
        let fiveHour = current(reading.fiveHour)
        let weekly = current(reading.weekly)
        guard fiveHour != nil || weekly != nil else { return nil }
        return ClaudeUsageReading(fiveHour: fiveHour, weekly: weekly, observedAt: reading.observedAt)
    }

    static func runIfRequested(arguments: [String]) -> Bool {
        guard let flag = arguments.first, flag == captureFlag || flag == forwardFlag else { return false }
        do {
            try capture(input: .standardInput, output: .standardOutput, forward: flag == forwardFlag)
        } catch {
            // Claude Code already owns the status line. Leave it quiet if the cache is inaccessible.
        }
        return true
    }

    static func capture(input: FileHandle, output: FileHandle, forward: Bool, cache: URL? = nil, now: Date = Date()) throws {
        let data = try readPrefix(input, count: maximumInputBytes + 1)
        if let reading = reading(from: data, now: now) {
            try? store(reading, at: cache ?? cacheURL())
            if !forward {
                var parts: [String] = []
                if let quota = reading.fiveHour { parts.append("5h: \(quota.remainingPercent)% left") }
                if let quota = reading.weekly { parts.append("7d: \(quota.remainingPercent)% left") }
                try output.write(contentsOf: Data((parts.joined(separator: " · ") + "\n").utf8))
            }
        }
        guard forward else { return }
        try output.write(contentsOf: data)
        // Overlong input is never parsed or stored, but an existing status line still receives it.
        if data.count > maximumInputBytes {
            while let more = try input.read(upToCount: 64 * 1024), !more.isEmpty {
                try output.write(contentsOf: more)
            }
        }
    }

    private static let wrapperMarker = "# AI Account Switcher Claude usage\n"
    private static let forwardingSuffix = "\n)"

    private struct ManagedCommand {
        let helper: String
        let original: String?
    }

    static func isConnected(executable: String, settings: URL? = nil) -> Bool {
        guard let data = try? readFile(settings ?? settingsURL(), upTo: maximumSettingsBytes),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let statusLine = json["statusLine"] as? [String: Any],
              statusLine["type"] as? String == "command",
              let command = statusLine["command"] as? String,
              let managed = managedCommand(command) else { return false }
        return command == wrap(executable: executable, original: managed.original)
    }

    static func connect(executable: String, settings: URL? = nil) throws {
        try editSettings(settings ?? settingsURL(), backup: true) { json in
            var statusLine: [String: Any] = ["type": "command"]
            var current: String?
            if let existing = json["statusLine"] {
                guard let options = existing as? [String: Any],
                      options["type"] as? String == "command",
                      let command = options["command"] as? String, !command.isEmpty else {
                    throw ClaudeError.message("The current Claude Code status line is not a command.")
                }
                statusLine = options
                current = command
            }

            let original = unwrap(current)
            let updated = wrap(executable: executable, original: original)
            guard current != updated else { return false }
            statusLine["command"] = updated
            json["statusLine"] = statusLine
            return true
        }
    }

    static func disconnect(executable: String, settings: URL? = nil) throws {
        try editSettings(settings ?? settingsURL(), backup: false) { json in
            guard var statusLine = json["statusLine"] as? [String: Any],
                  statusLine["type"] as? String == "command",
                  let command = statusLine["command"] as? String,
                  managedCommand(command) != nil else { return false }
            if let original = unwrap(command) {
                statusLine["command"] = original
                json["statusLine"] = statusLine
            } else {
                statusLine.removeValue(forKey: "type")
                statusLine.removeValue(forKey: "command")
                json["statusLine"] = statusLine.isEmpty ? nil : statusLine
            }
            return true
        }
    }

    private static func wrap(executable: String, original: String?) -> String {
        let helper = shellQuote(executable)
        let execute = "if [ -x \(helper) ]; then \(helper)"
        if let original {
            return wrapperMarker + "\(execute) \(forwardFlag); else /bin/cat; fi | (\n\(original)\(forwardingSuffix)"
        }
        return wrapperMarker + "\(execute) \(captureFlag); fi"
    }

    private static func unwrap(_ command: String?) -> String? {
        var original = command
        while let current = original, let managed = managedCommand(current) {
            original = managed.original
        }
        return original
    }

    private static func managedCommand(_ command: String) -> ManagedCommand? {
        if command.hasPrefix(wrapperMarker) {
            let body = command.dropFirst(wrapperMarker.count)
            let checkPrefix = "if [ -x "
            let checkSuffix = " ]; then "
            guard body.hasPrefix(checkPrefix),
                  let endOfCheck = body.range(of: checkSuffix) else { return nil }
            let helper = String(body.dropFirst(checkPrefix.count)[..<endOfCheck.lowerBound])
            let execute = body[endOfCheck.upperBound...]
            guard isHelperPath(helper) else { return nil }
            if execute == "\(helper) \(captureFlag); fi" {
                return ManagedCommand(helper: helper, original: nil)
            }
            let prefix = "\(helper) \(forwardFlag); else /bin/cat; fi | (\n"
            guard execute.hasPrefix(prefix), execute.hasSuffix(forwardingSuffix) else { return nil }
            return ManagedCommand(helper: helper, original: String(execute.dropFirst(prefix.count).dropLast(forwardingSuffix.count)))
        }

        // Recognize the previous generated form, including wrappers that name a moved app.
        let directSuffix = " \(captureFlag)"
        if command.hasSuffix(directSuffix) {
            let helper = String(command.dropLast(directSuffix.count))
            guard isHelperPath(helper) else { return nil }
            return ManagedCommand(helper: helper, original: nil)
        }
        let previousPipe = " \(forwardFlag) | (\n"
        guard command.hasSuffix(forwardingSuffix), let pipe = command.range(of: previousPipe) else { return nil }
        let helper = String(command[..<pipe.lowerBound])
        guard isHelperPath(helper) else { return nil }
        return ManagedCommand(helper: helper, original: String(command[pipe.upperBound...].dropLast(forwardingSuffix.count)))
    }

    private static func isHelperPath(_ value: String) -> Bool {
        guard value.first == "'", value.last == "'" else { return false }
        let path = String(value.dropFirst().dropLast()).replacingOccurrences(of: "'\\''", with: "'")
        return path.hasPrefix("/") && path.hasSuffix("/CodexAccountSwitcher") && shellQuote(path) == value
    }

    private static func editSettings(
        _ requested: URL, backup: Bool, update: (inout [String: Any]) throws -> Bool
    ) throws {
        let fileManager = FileManager.default
        if (try? fileManager.destinationOfSymbolicLink(atPath: requested.path)) != nil,
           !fileManager.fileExists(atPath: requested.path) {
            throw ClaudeError.message("The Claude Code settings link has no target.")
        }
        let settings = requested.resolvingSymlinksInPath()
        var json: [String: Any] = [:]
        var source: Data?
        var permissions: mode_t = 0o600
        if fileManager.fileExists(atPath: settings.path) {
            let data = try readFile(settings, upTo: maximumSettingsBytes)
            guard let original = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw ClaudeError.message("Claude Code settings must be a JSON object.")
            }
            let attributes = try fileManager.attributesOfItem(atPath: settings.path)
            if let storedMode = attributes[.posixPermissions] as? NSNumber {
                permissions = mode_t(truncatingIfNeeded: storedMode.intValue)
            }
            source = data
            json = original
        }
        guard try update(&json) else { return }

        var result = try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        result.append(10)
        let directory = settings.deletingLastPathComponent()
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let temporary = directory.appendingPathComponent(".switcher-settings-" + UUID().uuidString)
        defer { try? fileManager.removeItem(at: temporary) }
        let descriptor = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else {
            throw ClaudeError.message("Could not prepare Claude Code settings.")
        }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        try file.write(contentsOf: result)
        guard fchmod(descriptor, permissions) == 0 else {
            throw ClaudeError.message("Could not preserve Claude Code settings permissions.")
        }
        try file.close()
        guard requested.resolvingSymlinksInPath() == settings else {
            throw ClaudeError.message("Claude Code settings changed. Try connecting again.")
        }
        if let source {
            guard try readFile(settings, upTo: maximumSettingsBytes) == source else {
                throw ClaudeError.message("Claude Code settings changed. Try connecting again.")
            }
            if backup { try backUp(source, settings: settings) }
        } else if fileManager.fileExists(atPath: settings.path) {
            throw ClaudeError.message("Claude Code settings changed. Try connecting again.")
        }
        guard rename(temporary.path, settings.path) == 0 else {
            throw ClaudeError.message("Could not update Claude Code settings.")
        }
    }

    private static func backUp(_ source: Data, settings: URL) throws {
        let backup = settings.appendingPathExtension("ai-account-switcher-backup")
        let descriptor = open(backup.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        if descriptor < 0, errno == EEXIST { return }
        guard descriptor >= 0 else {
            throw ClaudeError.message("Could not back up Claude Code settings.")
        }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        do {
            try file.write(contentsOf: source)
            try file.close()
        } catch {
            try? FileManager.default.removeItem(at: backup)
            throw error
        }
    }

    static func settingsURL(in directory: URL = configurationDirectory()) -> URL {
        directory.appendingPathComponent("settings.json")
    }

    static func configurationDirectory() -> URL {
        if let path = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"], !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude", isDirectory: true)
    }

    static func cacheURL(in directory: URL = configurationDirectory()) -> URL {
        let scope = SHA256.hash(data: Data(directory.standardizedFileURL.path.utf8))
        let filename = scope.map { String(format: "%02x", $0) }.joined() + ".json"
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/AI Account Switcher/claude-usage", isDirectory: true)
            .appendingPathComponent(filename)
    }

    private static func store(_ reading: ClaudeUsageReading, at url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(reading).write(to: url, options: .atomic)
    }

    private static func readFile(_ url: URL, upTo limit: Int) throws -> Data {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let data = try readPrefix(file, count: limit + 1)
        guard data.count <= limit else {
            throw ClaudeError.message("Claude Code data exceeds the supported size.")
        }
        return data
    }

    private static func readPrefix(_ file: FileHandle, count: Int) throws -> Data {
        var data = Data()
        while data.count < count, let chunk = try file.read(upToCount: count - data.count), !chunk.isEmpty {
            data.append(chunk)
        }
        return data
    }

    private static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
