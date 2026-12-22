import Foundation

/// The commands that Codex runs, as processes: each in a shell of its own below Codex's program, with the command as that
/// shell's last word.
enum CodexCommands {
    /// Ends a command with everything it started, as a closing terminal does. True when nothing of it runs any more.
    @concurrent static func end(_ command: String, below program: pid_t) async -> Bool {
        let shells = Self.shells(of: command, below: program, in: ProcessTree.table())
        return await ProcessTree.end(ProcessTree.Targets(leaders: shells)).isEmpty
    }

    static func shells(of command: String, below program: pid_t, in table: [ProcessEntry], words: (pid_t) -> [String] = ProcessTree.arguments) -> [ProcessEntry] {
        guard !command.isEmpty else { return [] }
        var below: Set<pid_t> = [program], grew = true
        while grew {
            grew = false
            for entry in table where below.contains(entry.parent) && below.insert(entry.pid).inserted { grew = true }
        }
        return table.filter { entry in
            guard entry.pid != program, below.contains(entry.pid) else { return false }
            let words = words(entry.pid)
            return words.count > 2 && words.last == command && ["-lc", "-c"].contains(words[words.count - 2])
        }
    }
}
