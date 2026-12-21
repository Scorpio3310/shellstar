import Foundation

/// Codex's model catalog for a chat on an engine that oMLX's launcher does not set Codex up for. Without one, Codex
/// knows nothing of a local model ("Model metadata for … not found. Defaulting to fallback metadata; this can degrade
/// performance and cause issues"), and offers no reasoning efforts for it. The catalog says each model's window, whether
/// it sees pictures and the efforts it takes (see `ModelProfile`), as oMLX's launcher writes it (`codex_model_catalog`
/// in its `integrations/codex.py`). Codex refuses an entry without its instructions ("missing both `base_instructions` and
/// `model_messages.instructions_template`"), and an empty one would leave the model without them, so each entry has
/// Codex's own, read from the Codex that runs (see `BenchEngine.CodexInstructions`), once for each of its versions.
enum CodexCatalog {
    /// Codex before this reads no catalog of this shape, and does not start with one (oMLX's `_MIN_CODEX_VERSION`).
    static let oldest = (0, 148)
    /// The efforts a catalog entry may name: Codex's `ReasoningEffort`.
    static let efforts = ["none", "minimal", "low", "medium", "high", "xhigh"]

    /// The catalog for every model of the engine, the chat's first.
    static func catalog(_ profiles: [ModelProfile], first model: String, engine: String, instructions: String) -> [String: Any] {
        var listed = profiles.filter { $0.id == model } + profiles.filter { $0.id != model }
        if !listed.contains(where: { $0.id == model }) { listed.insert(ModelProfile(id: model), at: 0) }
        let entries = listed.enumerated().map { priority, profile -> [String: Any] in
            // Codex sends no effort until the person picks one: none is the default.
            let levels = profile.reasons ? profile.efforts.filter { efforts.contains($0) } : []
            var entry: [String: Any] = [
                "slug": profile.id, "display_name": profile.id, "description": "Local model on \(engine).", "visibility": "list",
                "supported_in_api": true, "priority": priority, "base_instructions": instructions, "shell_type": "shell_command",
                "supported_reasoning_levels": levels.map { ["effort": $0, "description": "\($0) reasoning effort"] },
                "support_verbosity": false, "apply_patch_tool_type": NSNull(), "truncation_policy": ["mode": "bytes", "limit": 10_000],
                "experimental_supported_tools": [Any](), "include_apps_usage_instructions": false,
                "input_modalities": profile.sees ? ["text", "image"] : ["text"]]
            if let window = profile.context { entry["context_window"] = window }
            return entry
        }
        return ["models": entries]
    }

    /// The instructions in what Codex sent: its `instructions`, or, as Codex 0.179 sends them, the text of the first
    /// developer message of its input.
    static func instructions(in body: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else { return nil }
        func useful(_ text: String?) -> String? {
            guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return text
        }
        if let text = useful(object["instructions"] as? String) { return text }
        guard let first = (object["input"] as? [[String: Any]])?.first, first["role"] as? String == "developer" else { return nil }
        if let text = first["content"] as? String { return useful(text) }
        let parts = (first["content"] as? [[String: Any]] ?? []).compactMap { $0["type"] as? String == "input_text" ? $0["text"] as? String : nil }
        return useful(parts.joined(separator: "\n"))
    }

    /// "codex-cli 0.179.0" read as (0, 179). Nil when it says no version.
    static func version(_ text: String) -> (Int, Int)? {
        guard let match = text.firstMatch(of: /(\d+)\.(\d+)\.\d+/), let major = Int(match.1), let minor = Int(match.2) else { return nil }
        return (major, minor)
    }

    /// What tells one Codex program from another: its real path, size and time, so that an update reads them again.
    static func identity(_ program: String) -> String? {
        let real = URL(fileURLWithPath: program).resolvingSymlinksInPath().path
        guard let values = try? fm.attributesOfItem(atPath: real), let size = values[.size] as? Int,
              let time = (values[.modificationDate] as? Date)?.timeIntervalSince1970 else { return nil }
        return "\(real)\n\(size)\n\(Int(time))"
    }

    /// Codex's instructions, from the app's folder when this Codex was read before, else read now and kept there. Nil
    /// for a Codex too old for a catalog, or one that could not be read: the chat then starts without a catalog, as before.
    static func instructions(program: String, folder: URL, environment: [String: String]) async -> String? {
        guard let identity = identity(program) else { return nil }
        let file = folder.appendingPathComponent("codex-instructions-\(Recipe.digest(identity)).json")
        if let data = try? Data(contentsOf: file), let kept = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           kept["identity"] as? String == identity {
            return kept["instructions"] as? String
        }
        let said = await BenchProcess.run([program, "--version"], environment: environment, directory: folder.path, patience: .seconds(10))
        guard let version = version(said?.output ?? ""), version >= oldest else { return nil }
        guard let text = await BenchEngine.CodexInstructions(program: program).read(environment: environment) else { return nil }
        if let data = try? JSONSerialization.data(withJSONObject: ["identity": identity, "instructions": text], options: [.sortedKeys]) {
            try? Recipe.write(data, to: file)
        }
        return text
    }
}
