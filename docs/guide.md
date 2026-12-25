# CopyPaste guide

A native menu bar clipboard manager for macOS 14 and later. CopyPaste stores new copies on this Mac. No account or server is required.

## Start

1. Open CopyPaste.app. For a permanent installation, move the app to Applications before approving permissions.
2. Copy something new. If macOS asks about clipboard access, allow it for CopyPaste. Existing Paste history is separate.
3. Put the cursor in a destination app and press **⌘⇧V**. The newest copy is on the left. Press **Return** or double-click a card.
4. For direct paste, click **Enable Direct Paste** and approve CopyPaste in System Settings. If access is off, Return and double-click place the item on the clipboard. Press **⌘V** to insert it.

Click the clipboard icon in the menu bar to show the shelf. Right-click it for settings, pause and quit. If two utilities use the same shortcut, quit the other one or change its shortcut. CopyPaste retries every three seconds. Settings also offers ⌥⌘V.

Pasting moves the item to the front of History, even if it was only in a project. Pasting several items keeps them in paste order. Copy leaves History unchanged, and projects keep their custom order.

## Work with projects

Click **+** or press **⌘⇧N** to create a project. Choose a name and color. Use the pin on any card, right-click a selection, or drag a card onto a project tab. One item can belong to several projects. There is no configured project limit.

Right-click a tab to rename, recolor, move or delete it. Drop a card on another card in the same project to move it before that card. Dropping on the project tab moves it to the end.

**Delete** in a project removes the selected items from that project. In History it deletes the items everywhere. Removing the last project reference to an expired item deletes it. Clear History keeps project items. Undo restores the last manual change until another change or capture, except for Clear History and changes with more than 64 MiB of undo data.

## Keyboard

| Keys | Action |
| --- | --- |
| ⌘⇧V / Esc | Open or dismiss the shelf. Escape clears search or closes preview first. |
| ← / →, ⌘↑ / ⌘↓ | Move one card, or jump to the first or last card |
| ⇧← / ⇧→, ⌘A | Extend selection or select all results |
| ⌘← / ⌘→ | Switch between History and projects |
| Type or ⌘F, Tab | Search, then switch between the field and results |
| ⌘G | Reveal a match in history or its project |
| Return / ⇧Return | Paste or paste plain text |
| ⌘1–9 / ⇧⌘1–9 | Paste a numbered card with or without formatting |
| ⌘C | Copy selected items without inserting |
| Space / ⌘O | Preview, or open a web link or reveal files in Finder |
| ⌘N / ⌘⇧N | Create text or a project |
| ⌘E / ⌘R | Edit text or rename a card |
| Delete / ⌘Z | Remove or undo |
| ⌘⇧C / ⌃⌥⌘V | Start a stack or add selected cards / paste the stack together |
| ⌘T / ⌘, / ⌘Q | Pause or resume, open settings, quit |

Hold ⌘ while clicking to select individual cards. Shift-click selects a range. Combined text uses one line break between items. For multiple files or mixed formats the destination decides which pasteboard items it accepts.

**Stack** lets you fill several fields in order. Start a stack with ⌘⇧C, then copy additional items normally. With direct paste enabled, ⌘V takes the next item while the stack is active. Double-click a row to take it out of order. Use the arrows to reorder, or close the stack to discard the queue. Stack entries are temporary.

## Data and privacy

- The library lives in `~/Library/Application Support/CopyPaste/Library.sqlite`. The folder is private to the account and marked for backup exclusion. The database has no separate encryption. No telemetry, cloud sync, network requests or automatic web previews.
- CopyPaste requests current-host-only clipboard writes and marks them transient. Other clipboard utilities, system clipboard sharing and destination apps have their own behavior. If you need local-only handling across the whole Mac, check those services separately. Opening a link explicitly hands it to your browser.
- Capture begins with the next clipboard change after launch. Recognized concealed, transient, auto-generated and remote markers and common password managers are skipped. Apps can omit markers. Use **Settings → Privacy** to exclude additional apps or pause before copying sensitive information. Source attribution can be inaccurate if you switch apps immediately.
- The general clipboard is checked every 200 ms. Rapid changes between checks can be missed. Copies over 64 MiB across all offered formats are skipped. Files are references to the originals. Moving or deleting the original can break reuse.
- Unpinned history expires after 30 days by default. Settings offers one day through forever. Search from History also includes saved project items. Image text recognition uses Apple Vision locally and can be disabled for new images.
- Clearing history does not clear the system clipboard, another clipboard manager or project contents.

## Build and verify

Use Apple command line tools with Swift 6.3 or a compatible Xcode installation. No third-party dependencies are needed.

```sh
./scripts/build.sh
./scripts/test.sh
./scripts/smoke.sh
```

The build creates an ad hoc signed bundle for the local architecture. Set `SIGN_IDENTITY` to a local signing identity to sign with it instead. Rebuilding an ad hoc signed app can require renewed permissions.

The tests use named, isolated pasteboards and temporary libraries. The interface check briefly shows generated cards and a test receiver. Leave the mouse and keyboard idle during it. With Accessibility access it verifies cross-process paste. Without access it reports that part as skipped. Rendered test windows are in `.build/`.

See [Mac feature comparison](../PARITY.md) for scope and differences.
