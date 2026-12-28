# Security

Shellstar starts programs that run commands on your Mac, so a fault in it can do harm. If you found one, please say so.

## Report a fault

**Please don't describe it in a public issue.** Use **Report a vulnerability** under **Security and quality** on this repository's page. GitHub asks you to sign in, and the report goes only to whoever maintains Shellstar. If that button isn't there, open an issue that says only that you found something, without what it is, and you hear where to send the rest.

What helps:

- The versions of Shellstar, macOS, the harness and the engine.
- What you did, what happened and what should have happened, in as few steps as you can.
- Whether **Block Internet** or **Keep to This Folder** was on, and how freely the chat worked, such as Ask First.

Use a made-up project. Leave out keys, conversations and code that isn't yours to share.

Shellstar is made by one person, so an answer can take some days, and a fix longer. When it is out, the release notes say what was wrong.

## Which versions are looked after

The newest release. The app updates itself, and **Shellstar › Check for Updates…** asks at once. Older versions get no fixes of their own. On the Beta channel it is the newest beta.

## What counts

Whatever breaks something that the app or its [guide](docs/guide.md) says of itself. For example:

- A chat kept to its folder changes a file outside it, or reads your keys or another project, in a way the guide doesn't name.
- A command runs although the chat asks first and nobody allowed it.
- The agent's browser opens a site that it should have asked about, or a chat drives another chat's browser.
- A web page, or another account on the same Mac, gets into the app or its chats.
- The key of a custom endpoint goes to another address, or into a file or a log of the app's.
- The app installs an update that isn't signed by the same developer and notarized by Apple.

## Block Internet

With Block Internet on, a chat's harness and what it starts reach only this Mac and the model on it, and what you let through yourself: single sites, or your local network. From 1.0.4 on the model's server gets only the model's own requests from such a chat, so it searches and fetches nothing on the web for it. OpenClaw can't be held this way and doesn't start with Block Internet on.

The [guide](docs/guide.md#block-internet) lists what stays open, such as a proxy or a tunnel that already runs on your Mac, or a server of your own that fetches pages for whoever asks.

The Network page can miss a program that goes past the chat's proxy and lives only for a moment. It lists a web search by the model's server without its size.

If something gets out that isn't in the guide's list, that counts.

## What is known and stays open

[What it does not promise](docs/guide.md#keep-to-this-folder), under Keep to This Folder, and [Network](docs/guide.md#network) in the guide list the limits of both. They use macOS's own sandbox and are no virtual machine. If one of these lists leaves something out or makes it sound smaller than it is, that is worth a report.

These aren't faults of Shellstar:

- **A command does what you allowed it to.** Without Keep to This Folder it can read and change what you can.
- **A model gets something wrong,** or follows an instruction in a page or a file it read. A way for it to get past a limit does count.
- **A program outside the app's chats, in your own account, reads your files.** macOS doesn't keep it from the app's files either.
- **A fault in a harness, an engine or a model by itself.** Its makers want to know. If Shellstar makes it worse, it counts here too.

## Check a download

The disk image and the app in it are signed with a Developer ID and notarized by Apple. GitHub shows each file's SHA-256 beside it on the [Releases](https://github.com/Scorpio3310/shellstar/releases) page. To compare it, and to ask macOS about the signature:

```bash
shasum -a 256 ~/Downloads/Shellstar-<version>.dmg
spctl --assess --type open --context context:primary-signature --verbose ~/Downloads/Shellstar-<version>.dmg
```

[How a release is signed](docs/how-it-works.md#how-a-release-is-signed) and [how the app updates itself](docs/how-it-works.md#how-the-app-updates-itself) have the details.
