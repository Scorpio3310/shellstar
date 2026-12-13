# Changelog

## 0.1

- Earlier chats: the main window shows the three newest chats of the selected folder, and **Resume…** (R) opens a searchable list of up to 50 with the model, branch and size of each. Choosing one resumes exactly that chat.
- A warning marks a chat that is larger than the selected model's context window.
- **Claude Code Picker** in the chat list opens Claude Code's own picker, which is what R did before.
- The Terminal menu accepts a session to resume when the app starts it.
- Requires macOS 27. The version is now defined once, in `Info.plist`.
- `Tests/demo.sh` opens the app with example data for screenshots.

## Before 0.1

Private previews: the native quick window, per-folder models, the model browser with context limits, appearance settings and the shared state with the Terminal menu.
