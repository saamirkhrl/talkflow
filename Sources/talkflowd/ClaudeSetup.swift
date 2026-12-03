import Foundation

/// One-click setup of talkflow's MCP server in Claude Desktop (its settings file) and Claude Code (its CLI).
/// The merge and the arguments are pure so `--mcptest` checks them on plain data; the file and process work
/// is only reached from the Settings buttons.
enum ClaudeSetup {
    static var desktopFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Claude")
    }
    static var desktopConfigURL: URL { desktopFolder.appendingPathComponent("claude_desktop_config.json") }

    enum MergeError: Error { case unreadable }

    /// Pure, for the self-test. Adds or replaces mcpServers.talkflow and keeps everything else.
    static func mergedDesktopConfig(existing: Data?, command: String) throws -> Data {
        var root: [String: Any] = [:]
        if let existing, !isBlank(existing) {
            guard let object = try? JSONSerialization.jsonObject(with: existing),
                  let dictionary = object as? [String: Any] else { throw MergeError.unreadable }
            root = dictionary
        }
        var servers: [String: Any] = [:]
        if let current = root["mcpServers"] {
            guard let dictionary = current as? [String: Any] else { throw MergeError.unreadable }
            servers = dictionary
        }
        servers["talkflow"] = ["command": command, "args": ["--mcp"]] as [String: Any]
        root["mcpServers"] = servers
        guard let data = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .withoutEscapingSlashes]) else {
            throw MergeError.unreadable
        }
        return data
    }

    private static func isBlank(_ data: Data) -> Bool {
        (String(data: data, encoding: .utf8) ?? "x").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Whether the config already has talkflow with this command. Pure.
    static func desktopHasTalkflow(_ data: Data?, command: String) -> Bool {
        guard let data, let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let servers = object["mcpServers"] as? [String: Any],
              let entry = servers["talkflow"] as? [String: Any] else { return false }
        return entry["command"] as? String == command
    }

    /// Whether Claude Desktop's file on disk already has talkflow with this command.
    static func desktopIsSetUp(command: String) -> Bool {
        desktopHasTalkflow(try? Data(contentsOf: desktopConfigURL), command: command)
    }

    /// Writes it. Returns a message for Settings.
    static func addToDesktop(command: String) -> (ok: Bool, message: String) {
        let fm = FileManager.default
        var isFolder: ObjCBool = false
        guard fm.fileExists(atPath: desktopFolder.path, isDirectory: &isFolder), isFolder.boolValue else {
            return (false, "Claude Desktop isn't installed on this Mac.")
        }
        let url = desktopConfigURL
        var existing: Data?
        if fm.fileExists(atPath: url.path) {
            guard let data = try? Data(contentsOf: url) else {
                return (false, "Couldn't read Claude Desktop's settings file, so it was left alone. Use Set up by hand below.")
            }
            existing = data
        }
        let merged: Data
        do { merged = try mergedDesktopConfig(existing: existing, command: command) } catch {
            return (false, "Couldn't read Claude Desktop's settings file, so it was left alone. Use Set up by hand below.")
        }
        if existing != nil {
            let backup = desktopFolder.appendingPathComponent("claude_desktop_config.json.talkflow-backup")
            try? fm.removeItem(at: backup)
            do { try fm.copyItem(at: url, to: backup) } catch {
                return (false, "Couldn't save Claude Desktop's settings.")
            }
        }
        do { try merged.write(to: url, options: .atomic) } catch {
            return (false, "Couldn't save Claude Desktop's settings.")
        }
        return (true, "Added. Quit and reopen Claude Desktop to use talkflow.")
    }

    /// Claude Code's CLI: the first executable of the usual places. Nil if none.
    static func claudeCLI() -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let candidates = [home.appendingPathComponent(".local/bin/claude").path,
                          home.appendingPathComponent(".claude/local/claude").path,
                          "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }.map { URL(fileURLWithPath: $0) }
    }

    /// Pure: the arguments for `claude`.
    static func claudeCodeArguments(command: String) -> [String] {
        ["mcp", "add", "--scope", "user", "talkflow", "--", command, "--mcp"]
    }

    /// Runs it on a background queue with a 20 s limit; `completion` is called on the main queue.
    static func addToClaudeCode(command: String, completion: @escaping (Bool, String) -> Void) {
        guard let cli = claudeCLI() else {
            DispatchQueue.main.async { completion(false, "Claude Code isn't installed here. Use Set up by hand below.") }
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process()
            process.executableURL = cli
            process.arguments = claudeCodeArguments(command: command)
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            process.standardInput = FileHandle.nullDevice
            // An app opened from Finder gets launchd's bare PATH, with no node on it, and an npm-installed
            // `claude` is a `#!/usr/bin/env node` script: put the usual Homebrew and npm folders first.
            var environment = ProcessInfo.processInfo.environment
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            let extra = ["/opt/homebrew/bin", "/usr/local/bin", "\(home)/.local/bin", cli.deletingLastPathComponent().path]
            environment["PATH"] = (extra + [environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"]).joined(separator: ":")
            process.environment = environment
            let done = DispatchSemaphore(value: 0)
            process.terminationHandler = { _ in done.signal() }
            let result: (Bool, String)
            do { try process.run() } catch {
                DispatchQueue.main.async { completion(false, "Claude Code didn't answer.") }
                return
            }
            // Read on another queue so a full pipe can't stall the process.
            var output = Data()
            let reader = DispatchGroup()
            reader.enter()
            DispatchQueue.global().async {
                output = pipe.fileHandleForReading.readDataToEndOfFile()
                reader.leave()
            }
            if done.wait(timeout: .now() + 20) == .timedOut {
                process.terminate()
                result = (false, "Claude Code didn't answer.")
            } else {
                reader.wait()
                let text = String(decoding: output, as: UTF8.self)
                if process.terminationStatus == 0 {
                    result = (true, "Added to Claude Code.")
                } else if text.range(of: "already exists", options: .caseInsensitive) != nil {
                    result = (true, "talkflow is already in Claude Code.")
                } else {
                    let line = text.split(whereSeparator: \.isNewline)
                        .map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? ""
                    result = (false, "Claude Code said: " + String(line.prefix(160)))
                }
            }
            DispatchQueue.main.async { completion(result.0, result.1) }
        }
    }
}
