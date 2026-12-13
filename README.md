# Claude × oMLX launcher

A small native macOS app that starts [Claude Code](https://claude.com/claude-code) against the local models served by [oMLX](https://github.com/jundot/omlx). Pick a project folder, pick a model, press Return. Claude Code opens in Terminal, in that folder, talking to your own Mac instead of the cloud.

![The quick window with a project, its model and its recent chats](docs/images/quick-window.png)

## What it does

- Lists the folders you work in, pinned ones first, and remembers a model for each.
- Shows the context window Claude Code will get and whether the model is loaded.
- Starts a new chat, continues the last one, or resumes any earlier chat in that folder.
- Offers the same launcher as a keyboard-driven Terminal menu, if you prefer that.

It is a launcher. oMLX runs the models and Claude Code does the work. This app only connects the two.

## Requirements

- An Apple silicon Mac with macOS 27.
- [oMLX](https://github.com/jundot/omlx) installed in Applications, with at least one model that has a context window of 48K or more.
- Claude Code available as `claude` in the Terminal login shell.
- To build: Xcode 27 or its Command Line Tools.

## Build and install

There is no download. Build it on the Mac that will run it:

```bash
git clone https://github.com/Scorpio3310/claude-omlx-launcher.git
cd claude-omlx-launcher
./build-app.sh
```

The app lands in `build/Claude-oMLX-<version>.app`. Open it from there or drag it to Applications. An app you build yourself opens without a Gatekeeper prompt. It is signed for local use only and has not been notarized, so a copy sent to another Mac is blocked until its owner allows it in **System Settings › Privacy & Security › Open Anyway**.

## Using it

Choose a folder with **Open Folder…**, or drop one on the window or on the app icon. Press **Return** and pick a model the first time. The launcher remembers that model for the folder.

| Action | Quick window | Terminal menu |
| --- | --- | --- |
| New chat | Return | Return |
| Continue the last chat | C | C |
| Resume an earlier chat | R, or click a chat | R |
| Change the model for the folder | M | M |
| Choose a folder | N or ⌘O | N |
| Pin or unpin | F | F |
| Show in Finder | O | O |
| Filter | ⌘F or / | B, then type |
| Settings | ⌘, | , |
| Switch to the other interface once | Terminal button in the toolbar | G |
| More commands | Right-click a project | ? |

### New chat, Continue and Resume

Claude Code keeps every conversation as a transcript on your Mac, grouped by the folder it was started in. The three buttons map to what Claude Code does with them:

- **New Chat** starts an empty conversation. Earlier ones stay where they are.
- **Continue** reopens the most recent conversation in the folder, with its full history.
- **Resume…** lists the earlier conversations in the folder so that you can go back to any of them.

![The chat list with a title, model, branch and size for each chat](docs/images/resume-chat.png)

The three newest chats also appear under **Recent Chats** in the main window. Each row shows the chat's name, or its first prompt when it has no name. The list adds the model that answered last, the git branch and the size of the conversation. A warning marks a chat that is larger than the selected model's context window, because Claude Code has to compact it before it can go on.

Things to know:

- The list covers chats started from a terminal in the selected folder. **Claude Code Picker** opens Claude Code's own list, which can also reach other folders.
- A chat keeps its history when you resume it with a different model.
- Claude Code deletes transcripts after 30 days by default. Change `cleanupPeriodDays` in Claude Code's settings to keep them longer.
- Do not resume the same chat in two windows at once. Both would write to one transcript.

## What stays on your Mac

- The app talks to oMLX on a loopback address only, refuses redirects, and reads the health and model-status endpoints. It does not start, install or configure oMLX.
- To list chats it reads the transcripts under `~/.claude/projects` (or `CLAUDE_CONFIG_DIR`). It shows titles and sizes, writes nothing there, and sends nothing anywhere.
- Its own state is in `~/.config/omlx-claude-launcher`: recent and pinned folders, the model per folder and the chosen interface. Removing a folder from the list leaves the folder itself alone.
- The context window is the smallest one among the selected model and the Opus, Sonnet and Haiku models configured in oMLX, because Claude Code applies one limit to the whole session. An unloaded model may get a smaller window once it loads, so the number is an estimate until then.
- The Terminal menu reads `~/.config/omlx-claude-launcher/config`, which is a shell file. Only use a config you wrote or trust.
- What Claude Code, its tools and your project scripts connect to is up to them.

## Development

The app is plain Swift (SwiftUI and AppKit) compiled with `swiftc`. There is no Xcode project and no package dependency. The Terminal menu is one bash script, `Claude-oMLX.command`, that also works on its own.

```bash
./Tests/run.sh
```

builds the app, checks the signature, and tests model limits, storage, chat discovery, keyboard handling and the Terminal flow against a stub for oMLX. Add `--render` to draw the views off screen as images in `build/`. The tests use throwaway data. They do not run a model and do not read your conversations.

```bash
./Tests/demo.sh
```

opens the built app with example projects, chats and a pretend oMLX server. The screenshots above come from it.

Layout:

| Path | Contents |
| --- | --- |
| `Sources/` | The app: window, model catalog, chat discovery, storage |
| `Claude-oMLX.command` | The Terminal menu, and the script that starts Claude Code |
| `Tests/` | Checks, the off-screen renderer and the demo |
| `AppIcon.icon`, `Assets/` | The icon, editable and compiled |
| `docs/how-it-works.md` | What `omlx launch claude` does and how the context window is chosen |

The version lives in `Info.plist`. `Claude-oMLX.command` repeats it, and the build stops if the two differ.

## License

MIT. See [LICENSE](LICENSE). The licence covers this project's code, not the Claude Code logo used in the app icon, which belongs to Anthropic.

## Not affiliated

This is an independent project. It is not made, endorsed or supported by Anthropic or by the oMLX project. Claude and Claude Code are trademarks of Anthropic.
