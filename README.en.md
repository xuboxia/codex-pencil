# Codex Pencil

[中文](README.md) · [Download the skill](https://github.com/xuboxia/codex-pencil/releases/latest/download/codex-pencil.zip) · [Swift source](skills/codex-pencil/assets/Sources)

I got tired of taking screenshots of my probability homework. I wanted to keep the Pencil in my hand and send my work back to the Codex chat that gave me the problem.

Codex Pencil is a Mac app you move onto an iPad using [Sidecar](https://support.apple.com/en-us/102597). Write on the iPad and tap Send to put your handwritten pages into the conversation you chose. The included skill builds the app locally.

## Install

You'll need macOS 14 or later, a Mac and iPad that support Sidecar, a compatible Apple Pencil, and either the signed-in Codex desktop app or Claude Code running locally. The first build needs Apple's Swift command line tools. If missing, run `xcode-select --install` on the Mac. You don't need a separate API key.

## Receive a draft in Claude Code

1. [Download the ZIP](https://github.com/xuboxia/codex-pencil/releases/latest/download/codex-pencil.zip). Place the extracted folder at `~/.claude/skills/codex-pencil/` with `SKILL.md` directly inside. If you already have the board, save your work, quit and run `bash scripts/board.sh install` from the updated skill folder.
2. In the [local Claude Code session](https://code.claude.com/docs/en/skills) with your question, type `/codex-pencil`. Allow the local build and receiver if prompted. Look for the last eight characters of the session ID.
3. In the board, select Claude Code, match the suffix and click Use this chat. If the board was already open, click Switch chat first. Extend your display to the iPad, move the window over and tap Send when you finish writing.
4. Each invocation waits up to eight minutes for one draft. Collected means the local receiver has the PNGs. Allow Claude Code to read them to get feedback. Run `/codex-pencil` again for another draft or after a timeout. You can keep writing while disconnected.

<img src="docs/chat-picker.png" alt="Two synthetic Claude Code receivers identified by their last eight characters." width="525">

Only sessions waiting for handwriting appear. Claude Code can run this skill without Codex installed. Claude in a browser cannot run the Mac receiver.

## Receive a draft in Codex

Paste this in Codex on your Mac.

```text
Use $skill-installer to install https://github.com/xuboxia/codex-pencil/tree/main/skills/codex-pencil and follow SKILL.md to build and open the app locally. Let me choose a chat. Do not send a test message.
```

If prompted, restart Codex and ask `$codex-pencil open the board`. For a manual install, unzip the release and put the folder containing `SKILL.md` at `~/.codex/skills/codex-pencil/`.

### Choose a Codex chat

1. Send a question in a local conversation in Codex. Empty threads might not appear yet.
2. Search by title and choose **Use this chat**. Check the date and ID suffix if titles match. Search also accepts a local `codex://threads/…` link or the full thread ID.
3. Use **Open chat** to verify. The app remembers your choice. **Switch chat** restores a separate local draft for each conversation. Selecting a chat sends nothing.
4. Extend your Mac display to the iPad, move the window there, write, then tap **Send** with the Pencil or press Command-Return. Keep the chat open to see the response.

The interface follows the system language (English or Chinese). The Codex tab shows local, unarchived conversations available to your current account. Remote chats and ChatGPT on the web are outside its scope.

## Using the board

- **Erase once.** With ink on the page, double-tap the Pencil barrel. Erase in one continuous stroke, then lift to go back to writing. Enable double-tap in Sidecar settings on supported hardware. For multiple strokes, select **Eraser** and switch back to **Pen** when done.
- **More space.** Scroll with two fingers or tap ↓. **Clear draft** asks for a second tap before removing all pages for this chat.
- **Send.** Every nonblank page goes together, including anything offscreen. If you revise the draft and send again, the whole updated draft goes out. Queued means Codex acknowledged the submission. Check the conversation before retrying a timeout.
- **Pen stopped responding?** Lift it away from the iPad and try again or press Esc. The drawing surface and send button expect a Pencil. Use the Mac mouse for chat controls or **Reset pen**.

## Local data and compatibility

Claude Code receives temporary PNGs under `~/Library/Application Support/Codex Pencil/Claude Code/`. The skill asks Claude to remove each successful transfer after reading it. If you interrupt the command or decline access, copies may remain there. Cleanup leaves the editable draft intact. Codex and Claude Code have separate drafts. The chosen service handles submitted pages under its own data settings.

The tests use isolated local processes for delivery, session matching, multiple pages and disconnections. No live model requests are sent.

Codex Pencil uses the desktop app's bundled [app-server](https://developers.openai.com/codex/app-server/) to list chats, verify your selection, and enqueue PNG images with a short request for feedback. There is no separate relay service. The selected ID and individual drafts live in `~/Library/Application Support/Codex Pencil/`. Use separate macOS accounts on shared computers.

The queue API is experimental. Desktop updates can break compatibility. Development checks used Apple Silicon, macOS 27, Swift 6.3.2 and bundled CLI 0.177.4. Checks include local builds, the picker, separate drafts, PNG rendering and an isolated queue receipt. Physical Sidecar and Pencil behavior depends on hardware.

This is an independent tool, distributed as source with a local build script and ad hoc signing. The package contains no preconfigured chats or sign-in information.

## From a source checkout

```bash
git clone https://github.com/xuboxia/codex-pencil.git
cd codex-pencil
bash skills/codex-pencil/scripts/board.sh open
```

The first launch builds `~/Applications/Codex Pencil.app`. After updating the source, quit the app and run `bash skills/codex-pencil/scripts/board.sh install` to rebuild it. The build script downloads no dependencies.

- `bash skills/codex-pencil/scripts/board.sh check` checks the Swift code and app manifest.
- `bash skills/codex-pencil/scripts/board.sh doctor` builds if needed, then checks listing and exact chat lookup without sending a message.
- `bash tests/run.sh` uses temporary files and a mock local peer. It does not access real conversations.

To uninstall, quit and remove the app and skill folder. Keep the local data folder if you want your drafts.
