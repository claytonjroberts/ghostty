import Testing
@testable import Ghostty

struct HostStatusTests {
    private let hosts = [("mothership", "clayton@100.83.245.90")]

    @Test func foregroundSshToALinkedComputerIsItsName() {
        let ps = "Ss   -fish\nS+   ssh -o BatchMode=yes -p 22 clayton@100.83.245.90 -t tmux attach"
        #expect(HostStatus.name(ps: ps, hosts: hosts) == "Mothership")
    }

    @Test func sshByTheLinkedNameIsThatComputer() {
        let ps = "S+   ssh -t mothership /opt/homebrew/bin/tmux -L ghostty attach -t =github-actions-runner"
        #expect(HostStatus.name(ps: ps, hosts: hosts) == "Mothership")
    }

    @Test func foregroundMoshToALinkedComputerIsItsName() {
        // How a teleported session's tab attaches (claylib-claude-tmux).
        let ps = """
            S+   bash -c until mosh '--ssh=ssh -o ServerAliveInterval=10' 'clayton@100.83.245.90' -- tmux attach; do sleep 3; done
            S+   /opt/homebrew/Cellar/mosh/1.4.0_45/bin/mosh-client -# --ssh=ssh -o ServerAliveInterval=10 --server=/opt/homebrew/bin/mosh-server clayton@100.83.245.90 -- tmux -L ghostty attach -t =claude-7f58dbd4 | 100.83.245.90 60003
            """
        #expect(HostStatus.name(ps: ps, hosts: hosts) == "Mothership")
    }

    @Test func aTabOnAnotherComputerIsNamedByItsTitle() {
        // The branch is this Mac's directory's; mosh forwards the Claude session's name, marked.
        #expect(HostStatus.tabName(title: "[mosh] fix-login", branch: "main", host: "Mothership") == "fix-login")
        #expect(HostStatus.tabName(title: "fix-login", branch: "main", host: "Mothership") == "fix-login")
    }

    @Test func aTabOnThisMacIsNamedByItsBranchThenItsTitle() {
        #expect(HostStatus.tabName(title: "~ - fish", branch: "main", host: HostStatus.local) == "main")
        #expect(HostStatus.tabName(title: "~ - fish", branch: "main", host: nil) == "main")
        #expect(HostStatus.tabName(title: "~ - fish", branch: nil, host: nil) == "~ - fish")
    }

    @Test func otherHostsShowTheirHostName() {
        #expect(HostStatus.name(ps: "S+   /usr/bin/ssh -i key kaileynas", hosts: hosts) == "kaileynas")
    }

    @Test func aMoveReportsWhatClaylibClaudeTmuxSaid() {
        #expect(HostStatus.failure(status: 0, stderr: "") == nil)
        #expect(HostStatus.failure(status: 1, stderr: "move-session: no Claude in %3") == "move-session: no Claude in %3")
        #expect(HostStatus.failure(status: 3, stderr: "claude --resume abc")?.hasSuffix("\n\nclaude --resume abc") == true)
    }

    @Test func sshUnderAForegroundClaudeIsThisMac() {
        // A teleport's checks ssh to the target while claude still runs here.
        let ps = "Ss   -fish\nS+   /Users/clayton/.local/bin/claude --resume abc\nS+   ssh mothership git -C ~/repos/claylib pull"
        #expect(HostStatus.name(ps: ps, hosts: hosts) == nil)
    }

    @Test func noForegroundSshIsThisMac() {
        #expect(HostStatus.name(ps: "Ss+  -fish\nS    ssh clayton@100.83.245.90", hosts: hosts) == nil)
    }
}
