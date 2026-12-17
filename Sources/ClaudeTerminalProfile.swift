import Foundation

enum ClaudeTerminalProfile {
    static var startupFile: URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let configured = ProcessInfo.processInfo.environment["ZDOTDIR"]
        let directory = configured.flatMap { $0.hasPrefix("/") ? URL(fileURLWithPath: $0, isDirectory: true) : nil }
        return (directory ?? home).appendingPathComponent(".zshrc")
    }

    private static let begin = "# >>> AI Account Switcher Claude profile >>>"
    private static let end = "# <<< AI Account Switcher Claude profile <<<"

    /// A preexec hook exports CLAUDE_CONFIG_DIR before each command that mentions claude.
    /// It owns no `claude` function, so wrappers such as cmux's keep working and inherit the profile.
    /// A CLAUDE_CONFIG_DIR the hook did not set is left alone.
    static let block = "\n\(begin)\n" + #"""
    autoload -Uz add-zsh-hook
    function _ai_account_switcher_claude_profile {
        [[ "${3:-$1}" == *claude* ]] || return 0
        local domain=com.mohamedfuad.codexaccountswitcher selected=""
        if [[ "$(/usr/bin/defaults read $domain claudeTerminalProfileEnabled 2>/dev/null)" == 1 ]]; then
            selected=$(/usr/bin/defaults read $domain claudeSelectedDirectory 2>/dev/null)
            [[ "$selected" == /* && "$selected" != "$HOME/.claude" ]] || selected=""
        fi
        if [[ -n "${CLAUDE_CONFIG_DIR-}" && "$CLAUDE_CONFIG_DIR" != "${_AI_ACCOUNT_SWITCHER_CLAUDE_DIR-}" ]]; then
            return 0
        fi
        if [[ -n "$selected" ]]; then
            export CLAUDE_CONFIG_DIR="$selected"
        else
            unset CLAUDE_CONFIG_DIR
        fi
        typeset -g _AI_ACCOUNT_SWITCHER_CLAUDE_DIR="$selected"
    }
    add-zsh-hook preexec _ai_account_switcher_claude_profile
    """# + "\n\(end)\n"

    /// Earlier releases defined a `claude` function, which shell integrations such as cmux replace.
    static let legacyBlocks = ["\n\(begin)\n" + #"""
    if (( ! $+aliases[claude] && ! $+functions[claude] )); then
        function 'claude' {
            local selected
            if [[ -z ${CLAUDE_CONFIG_DIR+x} ]] &&
               [[ "$(/usr/bin/defaults read com.mohamedfuad.codexaccountswitcher claudeTerminalProfileEnabled 2>/dev/null)" == 1 ]]; then
                selected=$(/usr/bin/defaults read com.mohamedfuad.codexaccountswitcher claudeSelectedDirectory 2>/dev/null)
                if [[ "$selected" == /* && "$selected" != "$HOME/.claude" ]]; then
                    CLAUDE_CONFIG_DIR="$selected" command 'claude' "$@"
                    return
                fi
            fi
            command 'claude' "$@"
        }
    fi
    """# + "\n\(end)\n"]

    /// Replaces a link written by an earlier release. Leaves the file alone otherwise.
    static func upgradeLegacyLink(in file: URL = startupFile) throws {
        guard let data = try? Data(contentsOf: file), let text = String(data: data, encoding: .utf8),
              legacyBlocks.contains(where: text.contains) else { return }
        try setLinked(true, in: file)
    }

    static func setLinked(_ linked: Bool, in file: URL = startupFile) throws {
        let manager = FileManager.default
        let attributes: [FileAttributeKey: Any]
        do {
            attributes = try manager.attributesOfItem(atPath: file.path)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            guard linked else { return }
            try Data(block.utf8).write(to: file, options: .withoutOverwriting)
            return
        }
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? NSNumber, size.intValue <= 1024 * 1024,
              let original = String(data: try Data(contentsOf: file), encoding: .utf8) else {
            throw ClaudeError.message("Could not edit this zsh startup file. It must be a regular UTF-8 file.")
        }
        let installed = ([block] + legacyBlocks).lazy.compactMap { original.range(of: $0) }.first
        if installed == nil && (original.contains(begin) || original.contains(end)) {
            throw ClaudeError.message("The Claude section of the zsh startup file was edited.")
        }
        let updated: String
        switch (linked, installed) {
        case (true, nil): updated = original + block
        case (true, let range?): updated = original.replacingCharacters(in: range, with: block)
        case (false, let range?): updated = original.replacingCharacters(in: range, with: "")
        case (false, nil): return
        }
        guard updated != original else { return }
        try Data(updated.utf8).write(to: file, options: .atomic)
    }
}
