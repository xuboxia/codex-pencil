---
name: codex-pencil
description: Set up, open, update or troubleshoot Codex Pencil, a Mac handwriting board for Apple Pencil on an iPad via Sidecar. Use for sending handwritten work to a chosen local Codex chat, switching its destination, or configuring the Mac handoff. Also matches 手写板, 随航手写答题 and 手写发给 Codex.
---

# Codex Pencil

Codex Pencil is a macOS app built locally from this skill. The user writes on an iPad with Sidecar and sends the ink as PNG images to an existing local Codex chat. Answer in the user's language.

## Set up or open

1. Use the directory containing this file as the working directory. On a Mac, run `bash scripts/board.sh open` when the user asks to set up or open the board. It builds `~/Applications/Codex Pencil.app` on first use. For a requested update, quit the board after saving, run `bash scripts/board.sh install`, then open it. The app uses the local desktop sign-in. No separate API key is required.
2. If prerequisites are missing, identify the actual gap. The build needs macOS 14 or newer and Apple's Swift toolchain (`xcode-select --install` if missing). Writing needs a compatible Mac, iPad and Apple Pencil. The Mac must have a signed-in Codex desktop app with the bundled app server and at least one local chat with a message.
3. Let the user select the destination in the board. Search by title, select the matching row and click **Use this chat**. For duplicate titles use the date and ID suffix, or paste a local `codex://threads/…` link or UUID into search. **Open chat** checks the choice. **Switch chat** changes it. The app remembers the selection and keeps separate local drafts. Never guess which conversation to use.
4. Connect the iPad as an extended display with Sidecar and move the window there. With an existing stroke on the page, double-tap a supported Pencil to erase once, then lift to write. Scroll with two fingers or tap ↓ to continue on more paper. **Clear draft** clears all pages for this chat after a second tap. The toolbar expects a Pencil, except for chat controls and **Reset pen**.
5. The user taps **Send** with the Pencil or presses Command-Return to send every nonblank page in this draft together with a review request. Keep the target chat open to receive feedback. Setup and testing should leave real conversations untouched. Do not send trial messages on the user's behalf.

## Troubleshoot

- Run `bash scripts/board.sh doctor` to check listing and exact chat lookup without sending anything. It may build the app if absent. Report the status without exposing private chat names, IDs, or paths.
- If the destination is missing, check the signed-in account and open an unarchived local chat. Send a first question in Codex if needed, then search again. Cloud-only and remote conversations may be unavailable.
- If the pen stops working, lift it away, press Escape or click **Reset pen**. For double-tap check the Pencil model and the Sidecar option on the Mac.
- A queue receipt means the message is queued. If there is a timeout or no reply, open the selected chat and check before retrying. Never silently change destinations or resend. The queue API is experimental and can change with desktop updates.
- Keep the private folder `~/Library/Application Support/Codex Pencil/` out of shared builds and logs. Deleting it removes the selection and all drafts.
