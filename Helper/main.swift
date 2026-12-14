import Foundation

// `shellstar-browser`, the helper a chat's harness runs to reach the browser pane beside the chat. With `--mcp`
// it is a stdio MCP server; otherwise one command, such as `shellstar-browser snapshot`. See BROWSER-SPEC.md.

// A reader that has gone answers EPIPE, which ends the helper quietly, instead of a signal that kills it.
signal(SIGPIPE, SIG_IGN)
exit(CLI.run(Array(CommandLine.arguments.dropFirst()), environment: ProcessInfo.processInfo.environment))
