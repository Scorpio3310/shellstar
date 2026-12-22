import Foundation

/// Quiet: each harness's own switches against telemetry, update checks and catalogue downloads, as environment
/// variables, and for Codex as settings on its command line. No file of a harness's own is written or changed: what
/// only a harness's settings file can switch off is left on, and `gaps` says what that is. See the per-harness
/// measurements in the research: `harnesses.md` §3 and §4.
enum NetworkQuiet {
    /// The harness's words for Quiet, one a line, as they go after "--", for the launcher script.
    static let wordsVariable = "SHELLSTAR_QUIET_WORDS"
    /// Each harness's variables, by oMLX's name for it.
    static let values: [String: [String: String]] = [
        // Updates, telemetry, error reports, release notes and feature flags; and the plugin marketplace's clone from GitHub.
        "claude": ["CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC": "1", "CLAUDE_CODE_DISABLE_OFFICIAL_MARKETPLACE_AUTOINSTALL": "1"],
        // The models.opencode.ai catalogue, its own update and the language servers' downloads.
        "opencode": ["OPENCODE_DISABLE_MODELS_FETCH": "1", "OPENCODE_DISABLE_AUTOUPDATE": "1", "OPENCODE_DISABLE_LSP_DOWNLOAD": "1"],
        "openclaw": ["OPENCLAW_NO_AUTO_UPDATE": "1", "OPENCLAW_DISABLE_BONJOUR": "1", "DO_NOT_TRACK": "1"],
        // The version check, the remote catalogue, package checks and the fd and rg downloads.
        "pi": ["PI_OFFLINE": "1"],
        // Its issue reports. Its update check is off in every chat already (see `Recipe.ompConfig`).
        "omp": ["PI_AUTO_QA": "0"],
        "vibe": ["VIBE_DISABLE_EXTERNAL_MONITORING": "1", "VIBE_ENABLE_UPDATE_CHECKS": "false"],
        "copilot": ["COPILOT_OFFLINE": "true", "COPILOT_AUTO_UPDATE": "false"],
        "qwen": ["QWEN_CODE_MODELS_DEV_REFRESH": "off"],
        "goose": ["GOOSE_TELEMETRY_OFF": "1"],
        // The default plugins' git clone.
        "hermes": ["HERMES_DISABLE_LAZY_INSTALLS": "1"],
    ]
    /// Codex has no such variables, but takes the same settings on its command line, where the app gives it its hooks.
    static let words: [String: [String]] = [
        "codex": ["-c", "analytics.enabled=false", "-c", #"otel.metrics_exporter="none""#, "-c", "check_for_update_on_startup=false",
                  "-c", "feedback.enabled=false"],
    ]
    /// What each harness still does with Quiet on, where only its own settings file could stop it, or nothing can.
    static let gaps: [String: String] = [
        "claude": "Claude Code's WebFetch still asks api.anthropic.com about each site.",
        "codex": "Codex still checks GitHub.",
        "opencode": "OpenCode still installs its plugin package from npm the first time it starts.",
        "omp": "Oh My Pi still fetches its catalogue, asks other providers for their models, and sends web searches to Parallel.",
        "qwen": "Qwen Code still sends usage statistics and checks for updates.",
        "goose": "Goose still fetches models.dev.",
        "hermes": "Hermes Agent still checks GitHub for updates, and its web tools send pages and searches to Exa and Parallel.",
    ]
    /// The variables that only a chat with Quiet gets, and never from the app's own environment: a chat without Quiet
    /// would otherwise be quiet without saying so. `DO_NOT_TRACK` is the person's own, for every program, and stays.
    static var foreign: Set<String> {
        Set(values.values.flatMap(\.keys)).subtracting(["DO_NOT_TRACK"]).union([wordsVariable, NetworkBlock.profileVariable, NetworkBlock.setsVariable])
    }
}

extension NetworkHub {
    /// What Quiet leaves on for each harness, by oMLX's name for it, in words the Network menu can show:
    /// "Codex still checks GitHub."
    static var quietGaps: [String: String] { NetworkQuiet.gaps }
}
