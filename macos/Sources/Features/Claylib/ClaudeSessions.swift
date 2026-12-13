import Darwin
import Foundation

/// Every live Claude Code session on this machine by the tty it runs in. Kept current by
/// watching Claude's session registries and the accounts file, so nothing polls.
@MainActor
final class ClaudeSessions: ObservableObject {
    static let shared = ClaudeSessions()

    @Published private(set) var byTTY: [String: ClaudeTab] = [:]
    @Published private(set) var accounts = ClaudeAccounts()
    /// The label every shell bills to whatever its directory: fish's universal `$claude_account`.
    @Published private(set) var pin: String?
    /// Terminals of the fork's tmux panes, attached to a tab or not: Ghostty's own sessions.
    private(set) var ghosttyPanes: Set<String> = []

    private let home = FileManager.default.homeDirectoryForCurrentUser.path
    private var watcher: FileWatcher?

    private init() {
        loadAccounts()
        loadPin()
        reload()
        watcher = FileWatcher(paths: configDirs.map { $0 + "/sessions" } + [home + "/.config"]) { [weak self] paths in
            self?.changed(paths)
        }
    }

    /// Claude's config dirs: `~/.claude` and each account under `~/.claude-accounts`.
    /// shortcut: an account dir added while Ghostty runs is seen only after a restart.
    private lazy var configDirs: [String] = {
        let root = home + "/.claude-accounts"
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []
        return [home + "/.claude"] + names.sorted().map { root + "/" + $0 }
    }()

    private var accountsFile: String { home + "/.config/claude-accounts.yaml" }

    /// Rereads the registries. Also called when tabs attach to tmux sessions, which changes no file.
    func reload() {
        var tabs: [String: ClaudeTab] = [:]
        for dir in configDirs {
            let sessions = dir + "/sessions"
            let names = (try? FileManager.default.contentsOfDirectory(atPath: sessions)) ?? []
            for name in names.sorted() where name.hasSuffix(".json") {
                // A file left behind by a session that died has no live pid, so no tty.
                guard let data = FileManager.default.contents(atPath: sessions + "/" + name),
                      let session = ClaudeSession(json: data),
                      let tty = Self.tty(of: session.pid),
                      tabs[tty] == nil else { continue }
                tabs[tty] = ClaudeTab(
                    session: session, account: accounts.byDir[dir], configDir: dir,
                    color: Self.transcriptTail(dir: dir, session: session).flatMap(ClaudeTab.agentColor(transcript:)))
            }
        }
        // A tab's terminal is a tmux client; its Claude runs in the client's pane. Both name it.
        for (client, pane) in ClaylibTmux.panesByClient() { tabs[client] = tabs[client] ?? tabs[pane] }
        ghosttyPanes = ClaylibTmux.paneTTYs()
        if tabs != byTTY { byTTY = tabs }
    }

    /// The last 512 KB of a session's transcript, `<config dir>/projects/<cwd, non-alphanumerics
    /// as ->/<id>.jsonl`.
    /// shortcut: a `/color` further back than that is missed; Claude re-appends it often.
    private static func transcriptTail(dir: String, session: ClaudeSession) -> Substring? {
        guard let id = session.id, let cwd = session.cwd else { return nil }
        let folder = String(cwd.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })
        guard let file = FileHandle(forReadingAtPath: "\(dir)/projects/\(folder)/\(id).jsonl") else { return nil }
        defer { try? file.close() }
        let size = (try? file.seekToEnd()) ?? 0
        try? file.seek(toOffset: size > 524_288 ? size - 524_288 : 0)
        return (try? file.readToEnd()).map { Substring(String(decoding: $0, as: UTF8.self)) }
    }

    private func loadAccounts() { accounts = Self.readAccounts(accountsFile, home: home) }

    /// Reads the YAML through `yq`, which claylib already depends on.
    static func readAccounts(_ file: String, home: String) -> ClaudeAccounts {
        let candidates = ["/opt/homebrew/bin/yq", "/usr/local/bin/yq"]
        guard let yq = candidates.first(where: FileManager.default.isExecutableFile(atPath:)) else { return ClaudeAccounts() }
        return ClaudeAccounts(rules: Data(TabRepo.run(yq, ["-o", "json", ".rules", file]).utf8), home: home)
    }

    /// The account a terminal bills to: its Claude session's, else the pinned one, else the one its
    /// directory routes to.
    func account(tty: String?, dir: String?) -> ClaudeAccount? {
        tty.flatMap { byTTY[$0] }?.account
            ?? accounts.all.first { $0.label == pin }
            ?? dir.flatMap(accounts.routed)
    }

    /// Sets (nil erases) the universal `$claude_account`; fish re-routes every shell on the change.
    func setPin(_ label: String?) {
        let set = label.map { "set -U claude_account '\($0)'" } ?? "set -Ue claude_account"
        // Not --no-config: that keeps universal variables in memory only.
        _ = TabRepo.run("/opt/homebrew/bin/fish", ["-c", set])
        loadPin()
    }

    private var fishVariables: String { home + "/.config/fish/fish_variables" }

    private func loadPin() {
        let text = (try? String(contentsOfFile: fishVariables, encoding: .utf8)) ?? ""
        let found = Self.pin(fishVariables: text)
        if found != pin { pin = found }
    }

    nonisolated static func pin(fishVariables text: String) -> String? {
        let prefix = "SETUVAR claude_account:"
        return text.split(separator: "\n").first { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }
    }

    private func changed(_ paths: [String]) {
        if paths.contains(accountsFile) { loadAccounts() }
        // fish replaces the file by renaming a temporary one beside it.
        if paths.contains(where: { $0.hasPrefix(fishVariables) }) { loadPin() }
        if paths.contains(where: { $0.contains("/sessions/") || $0 == accountsFile }) { reload() }
    }

    /// The controlling terminal of a process as `/dev/ttysNNN`; nil when it is gone or has none.
    nonisolated static func tty(of pid: pid_t) -> String? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
              info.e_tdev != UInt32.max,
              let name = devname(dev_t(bitPattern: info.e_tdev), S_IFCHR) else { return nil }
        return "/dev/" + String(cString: name)
    }
}
