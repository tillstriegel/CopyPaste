# CopyPaste

A local clipboard manager for macOS 14 and later. Press **⌘⇧V** to open your history at the bottom of the screen. Type to search, then press **Return** or double-click to paste.

![Clipboard history with project tabs and cards for text, links and colors](docs/screenshots/history.png)

Pin clips to as many projects as you like. Search inside screenshots, paste plain text with **⇧Return**, or use **⌘1–9** to paste a numbered card.

## Paste in order

Select several cards and press **⌘⇧C** to start a stack. Each **⌘V** pastes the next item.

![A floating stack of three clips in paste order](docs/screenshots/stack.png)

## Get started

[Download CopyPaste for Apple silicon](https://github.com/tillstriegel/CopyPaste/releases/latest) or build from source with `./scripts/build.sh`. The downloadable app is ad hoc signed and isn’t notarized by Apple.

Move CopyPaste to Applications and open it. Allow clipboard access when prompted. Choose **Enable Direct Paste** to grant Accessibility access. Without it, press **⌘V** after choosing a card.

History stays on your Mac in a local database without separate encryption. Unpinned copies expire after 30 days by default.

[Guide and shortcuts](docs/guide.md) · [Compact view](docs/screenshots/compact.png)
