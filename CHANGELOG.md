# Changelog

## 0.2

- **Load** and **Unload** in Model Status, with the memory a model uses or needs against the limit set in oMLX, and a time estimate while it loads. Unloading asks first when oMLX is answering a request.
- Tokens per second for a model, from oMLX's own usage history of the last seven days.
- The git branch and the number of uncommitted changes under the folder path.
- **Open in Editor** (E) for Cursor, Visual Studio Code, Zed, Nova, Sublime Text or Windsurf, or the app named by `EDITOR_APP`.
- A full menu bar with shortcuts for every command. Settings is a window of its own (⌘,), and the window title is the project's name.
- The launcher tells an oMLX that does not answer apart from one that is not running, and names the model setting that is too small when it blocks a launch.
- One window per set of settings: opening the app again brings the first window forward.
- A damaged file of saved models no longer stops the launcher. It starts empty and keeps the file for you.
- Changes made in the Terminal menu appear in the window when you come back to it.
- Terminal menu: relative folders resolve from where you ran it, a session of a few seconds that failed no longer joins the recent list, the config file is checked before it is read, and the menu survives a small window, Ctrl+Z and Ctrl+\.
- Built with Swift 6 for macOS 27. The app icon is compiled from `AppIcon.icon` at build time, which needs Xcode.
- MIT licence.

## 0.1

- Earlier chats: the main window shows the three newest chats of the selected folder, and **Resume…** (R) opens a searchable list of up to 50 with the model, branch and size of each. Choosing one resumes exactly that chat.
- A warning marks a chat that is larger than the selected model's context window.
- **Claude Code Picker** in the chat list opens Claude Code's own picker, which is what R did before.
- The Terminal menu accepts a session to resume when the app starts it.
- Requires macOS 27. The version is now defined once, in `Info.plist`.
- `Tests/demo.sh` opens the app with example data for screenshots.

## Before 0.1

Private previews: the native quick window, per-folder models, the model browser with context limits, appearance settings and the shared state with the Terminal menu.
