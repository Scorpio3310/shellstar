import Foundation

extension AcpHistory {
    /// Copilot CLI's conversation: `events.jsonl` in its folder of `session-state` (`CopilotStore.root`), one event a
    /// line (Copilot CLI 1.0). The person's messages, the assistant's with its reasoning, each tool's start and end, and
    /// "abort" where the person stopped a turn. What Copilot adds to a prompt of its own accord follows it, after a
    /// reminder's tag, and is left out, as its list leaves it out.
    /// `agent`: only what one of its subagents was told, said and did, by Copilot's id of it.
    static func copilot(_ session: String, in root: URL, agent: String? = nil, lives: Bool = false) -> [ChatEvent]? {
        guard UUID(uuidString: session) != nil,
              let read = ChatHistory.lines(of: root.appendingPathComponent(session, isDirectory: true).appendingPathComponent("events.jsonl"))
        else { return nil }
        var built = Builder("copilot", agent: agent != nil, lives: lives)
        let agents = CopilotCrew.past(read.lines.map { Data($0.utf8) })
        for line in read.lines {
            guard let record = object(line), let type = record["type"] as? String, let data = record["data"] as? [String: Any] else { continue }
            // What a subagent is told, says and runs is in the same file, by its id. It is no turn of the chat's: the call that started
            // it has its report.
            guard record["agentId"] as? String == agent else { continue }
            // When each part of the conversation was: Copilot's own records of the session, as its shutdown when the
            // app quits or the chat moves to its terminal, would make the last turn run up to then.
            defer { if Self.copilotSaid(type) { built.at(record["timestamp"] as? String) } }
            switch type {
            case "user.message":
                guard var typed = data["content"] as? String else { continue }
                for mark in ["<system_reminder>", "<reminder>"] { if let cut = typed.range(of: mark) { typed = String(typed[..<cut.lowerBound]) } }
                built.prompt(typed)
            case "assistant.message":
                if let model = data["model"] as? String, !model.isEmpty { built.model = model }
                built.thinking(data["reasoningText"] as? String)
                built.text(data["content"] as? String)
            case "tool.execution_start":
                guard let id = data["toolCallId"] as? String, let name = data["toolName"] as? String else { continue }
                built.call(id, name: name, input: data["arguments"])
            case "tool.execution_complete":
                guard let id = data["toolCallId"] as? String else { continue }
                let result = data["result"] as? [String: Any], failure = data["error"] as? [String: Any]
                let output = (result?["content"] as? String ?? failure?["message"] as? String).map(copilotOutput)
                // The answer about one in the background says only that it began.
                if CopilotCrew.background(output) != nil {
                    let agent = agents[id] ?? CopilotCrew.Past()
                    if case .failed(let why) = agent.kind { built.result(id, output: why, failed: true) } else { built.result(id, output: agent.says, failed: false) }
                    if agent.kind == .stopped || agent.kind == .started { built.became(id, agent.kind == .stopped ? .cancelled : .ranOn) }
                    continue
                }
                built.result(id, output: output, failed: data["success"] as? Bool == false)
            case "abort":
                built.stopped()
            default:
                break
            }
        }
        return built.end()
    }

    /// Whether an event of Copilot's is the conversation's: the person's messages, the assistant's turns and messages,
    /// the tools and their permissions, and a stop.
    static func copilotSaid(_ type: String) -> Bool {
        ["user.", "assistant.", "tool.", "permission."].contains(where: type.hasPrefix) || type == "abort"
    }

    /// A command's output without the line Copilot puts after it for the model, `<shellId: 0 completed with exit code 0>`.
    static func copilotOutput(_ text: String) -> String {
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        if let last = lines.last, last.hasPrefix("<shellId:"), last.hasSuffix(">") { lines.removeLast() }
        return lines.joined(separator: "\n")
    }
}
