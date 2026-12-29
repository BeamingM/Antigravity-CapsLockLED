import Foundation

enum HookInstaller {
    struct InstallError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private static let legacyBeginMarker = "# --- BEGIN ANTIGRAVITY CAPSLOCK HOOK ---"
    private static let legacyEndMarker = "# --- END ANTIGRAVITY CAPSLOCK HOOK ---"
    private static let agyHookKey = "capslock-led"

    static func run(remove: Bool = false) throws -> String {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser

        let cleanedZshrc = try cleanupLegacyZshrcHooks(home: home, fm: fm)

        if remove {
            try updateAntigravityHooks(home: home, fm: fm, capsSignal: nil)
            try updateCodexHooks(home: home, fm: fm, capsSignal: nil)
            var message = "Removed CapsLockLED hooks from:\n• ~/.gemini/config/hooks.json (Antigravity)\n• ~/.codex/hooks.json (Codex)"
            if cleanedZshrc {
                message += "\n• ~/.zshrc (legacy shell wrappers)"
            }
            return message
        }

        let capsSignal = try resolveCapsSignal(fm: fm)
        try updateAntigravityHooks(home: home, fm: fm, capsSignal: capsSignal)
        try updateCodexHooks(home: home, fm: fm, capsSignal: capsSignal)

        var message = """
        Native agent hooks installed:
        • Antigravity: ~/.gemini/config/hooks.json
        • Codex: ~/.codex/hooks.json

        • Running / tool use → slow blink
        • Waiting for input / permission → fast blink
        • Turn finished → double flash
        • Session ended → off (idle)
        """
        if cleanedZshrc {
            message += "\n\nLegacy agy/tkm wrappers were also cleaned from ~/.zshrc. Open a new terminal tab so the shell picks up the cleanup."
        }
        message += "\n\nTip: In Codex CLI, run /hooks once if prompted to trust the newly added hooks."
        return message
    }

    private static func resolveCapsSignal(fm: FileManager) throws -> String {
        let bundlePath = Bundle.main.bundlePath
        let unsafeChars = CharacterSet(charactersIn: " \"'$`;&|\n\r")
        if bundlePath.unicodeScalars.contains(where: { unsafeChars.contains($0) }) {
            throw InstallError(message: "CapsLockLED is installed in a folder whose path contains spaces or unsafe shell characters:\n\n\(bundlePath)\n\nMove it to /Applications and try again.")
        }

        let primarySignal = bundlePath + "/Contents/MacOS/caps-signal"
        let fallbackSignal = bundlePath + "/caps-signal"
        if fm.isExecutableFile(atPath: primarySignal) {
            return primarySignal
        } else if fm.isExecutableFile(atPath: fallbackSignal) {
            return fallbackSignal
        } else {
            throw InstallError(message: "Could not find executable caps-signal helper next to CapsLockLED:\n\n\(primarySignal)")
        }
    }

    /// Removes legacy `~/.zshrc` shell wrappers (`agy` / `tkm`) so they don't conflict with native hooks.
    private static func cleanupLegacyZshrcHooks(home: URL, fm: FileManager) throws -> Bool {
        let zshrcURL = home.appendingPathComponent(".zshrc")
        guard fm.fileExists(atPath: zshrcURL.path) else { return false }

        var content = try String(contentsOf: zshrcURL, encoding: .utf8)
        let original = content

        while let startRange = content.range(of: legacyBeginMarker),
              let endRange = content.range(of: legacyEndMarker, options: [], range: startRange.upperBound..<content.endIndex) {
            var lower = startRange.lowerBound
            if lower > content.startIndex && content[content.index(before: lower)] == "\n" {
                lower = content.index(before: lower)
            }
            var upper = endRange.upperBound
            if upper < content.endIndex && content[upper] == "\n" {
                upper = content.index(after: upper)
            }
            content.removeSubrange(lower..<upper)
        }

        if content != original {
            try content.write(to: zshrcURL, atomically: true, encoding: .utf8)
            return true
        }
        return false
    }

    private static func updateAntigravityHooks(home: URL, fm: FileManager, capsSignal: String?) throws {
        let configDir = home.appendingPathComponent(".gemini/config", isDirectory: true)
        let hooksURL = configDir.appendingPathComponent("hooks.json")

        var root = try readJSONObject(from: hooksURL, fm: fm)

        if let capsSignal = capsSignal {
            try fm.createDirectory(at: configDir, withIntermediateDirectories: true)
            root[agyHookKey] = [
                "PreInvocation": [
                    [
                        "type": "command",
                        "command": "\(capsSignal) active --json",
                        "timeout": 5
                    ]
                ],
                "PreToolUse": [
                    [
                        "matcher": "ask_question",
                        "hooks": [
                            [
                                "type": "command",
                                "command": "\(capsSignal) waiting --json",
                                "timeout": 5
                            ]
                        ]
                    ]
                ],
                "PostToolUse": [
                    [
                        "matcher": "ask_question",
                        "hooks": [
                            [
                                "type": "command",
                                "command": "\(capsSignal) active --json",
                                "timeout": 5
                            ]
                        ]
                    ]
                ],
                "Stop": [
                    [
                        "type": "command",
                        "command": "\(capsSignal) done --json",
                        "timeout": 5
                    ]
                ]
            ]
            try writeJSONObject(root, to: hooksURL)
        } else {
            root.removeValue(forKey: agyHookKey)
            if fm.fileExists(atPath: hooksURL.path) {
                if root.isEmpty {
                    try fm.removeItem(at: hooksURL)
                } else {
                    try writeJSONObject(root, to: hooksURL)
                }
            }
        }
    }

    private static func updateCodexHooks(home: URL, fm: FileManager, capsSignal: String?) throws {
        let codexDir = home.appendingPathComponent(".codex", isDirectory: true)
        let hooksURL = codexDir.appendingPathComponent("hooks.json")

        var root = try readJSONObject(from: hooksURL, fm: fm)
        var hooksMap = (root["hooks"] as? [String: Any]) ?? [:]

        // Strip any prior caps-signal entries across all events for clean idempotency.
        for (event, rawValue) in hooksMap {
            guard let groups = rawValue as? [[String: Any]] else { continue }
            let filtered = groups.filter { !groupContainsCapsSignal($0) }
            if filtered.isEmpty {
                hooksMap.removeValue(forKey: event)
            } else {
                hooksMap[event] = filtered
            }
        }

        if let capsSignal = capsSignal {
            try fm.createDirectory(at: codexDir, withIntermediateDirectories: true)

            let additions: [(event: String, entry: [String: Any])] = [
                ("UserPromptSubmit", [
                    "hooks": [
                        ["type": "command", "command": "\(capsSignal) active --json"]
                    ]
                ]),
                ("PermissionRequest", [
                    "hooks": [
                        ["type": "command", "command": "\(capsSignal) waiting --json"]
                    ]
                ]),
                ("PreToolUse", [
                    "matcher": "",
                    "hooks": [
                        ["type": "command", "command": "\(capsSignal) active --json"]
                    ]
                ]),
                ("Stop", [
                    "hooks": [
                        ["type": "command", "command": "\(capsSignal) done --json"]
                    ]
                ]),
                ("SessionEnd", [
                    "hooks": [
                        ["type": "command", "command": "\(capsSignal) idle --json"]
                    ]
                ])
            ]

            for (event, entry) in additions {
                var list = (hooksMap[event] as? [[String: Any]]) ?? []
                list.append(entry)
                hooksMap[event] = list
            }

            root["hooks"] = hooksMap
            try writeJSONObject(root, to: hooksURL)
        } else {
            if hooksMap.isEmpty {
                root.removeValue(forKey: "hooks")
            } else {
                root["hooks"] = hooksMap
            }
            if fm.fileExists(atPath: hooksURL.path) {
                if root.isEmpty {
                    try fm.removeItem(at: hooksURL)
                } else {
                    try writeJSONObject(root, to: hooksURL)
                }
            }
        }
    }

    private static func groupContainsCapsSignal(_ group: [String: Any]) -> Bool {
        if let command = group["command"] as? String, command.contains("caps-signal") {
            return true
        }
        guard let innerHooks = group["hooks"] as? [[String: Any]] else { return false }
        return innerHooks.contains { hook in
            guard let command = hook["command"] as? String else { return false }
            return command.contains("caps-signal")
        }
    }

    private static func readJSONObject(from url: URL, fm: FileManager) throws -> [String: Any] {
        guard fm.fileExists(atPath: url.path) else { return [:] }
        let data = try Data(contentsOf: url)
        guard !data.isEmpty else { return [:] }
        guard let object = try JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] else {
            throw InstallError(message: "Existing hooks file is not a valid JSON object:\n\n\(url.path)")
        }
        return object
    }

    private static func writeJSONObject(_ object: [String: Any], to url: URL) throws {
        var data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        data.append(0x0A) // trailing newline
        try data.write(to: url, options: .atomic)
    }
}
