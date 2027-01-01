# CopyPaste

A local clipboard manager for macOS 14 and later. Press **⌘⇧V** to open your history at the bottom of the screen. Type to search, then press **Return** or double-click to paste.

[Download 1.3.0 for Apple silicon (ZIP, 3.6 MB)](https://github.com/tillstriegel/CopyPaste/releases/download/v1.3.0/CopyPaste-1.3.0-arm64.zip) · [Installation](#get-started) · [1.3.0 guide and shortcuts](https://github.com/tillstriegel/CopyPaste/blob/v1.3.0/docs/guide.md)

![Clipboard history with project tabs and cards for text, links and colors](docs/screenshots/history.png)

Pin clips to projects, search inside screenshots, and use **⌘1–9** to paste a numbered result. Press **⇧Return** for plain text.

## Find the right clip

Press **⌘L** to switch to a list with a live preview. Type a few words or a phrase in quotes. Try `app:Notes "opening day"` to find that phrase in copies from Notes, or `is:pinned type:link` to see links saved in projects.

Use **↑** and **↓** to read matches while you type. Drag the top handle to see more at once. Cards, Compact and List each remember their height.

![List view with an opening day schedule in the preview](docs/screenshots/list.png)

Select several clips and press **Space** to review them in paste order. With two text clips, choose **Compare** to see what changed side by side. Use **⌥↑** and **⌥↓** to step through changes.

Use **⌘P** to find a project by name and preview its contents. Press **⌘D** to pin the selection or **⇧⌘D** to move it from History or the current project. A single **⌘Z** restores the original positions.

For quick access to replies in Mail, open the shelf from Mail, right-click your replies project and choose **Open First In → Mail**. Press **⇧⌘←** to return to History. You can choose a different project for each app.

To move a project to another Mac, right-click its tab and choose **Export Project**. Password protection is on by default. On the other Mac, double-click the project file in Finder or choose **More options → Import Project**. Search the file and select the items you want. Choose **Import** to save them in a new project or **Copy Only** to use them without saving them to the library.

Double-click a screenshot in the preview to zoom in. Press **⌘E** to crop it or cover details with solid black. **Copy PNG** puts only the edited image on the clipboard. **Save as New** keeps a separate copy in the library.

Select a passage in an image transcript or a PDF and press **⌘C** to copy just that text. For file groups, use the eye button to open one file in Quick Look.

## Edit once before pasting

Select one or more items and press **⌥Return** for Paste Special. Reorder the clips, choose a separator, and edit the result. Press **⌘Return** to use it, **⌘S** to save a reusable clip or **Esc** to cancel.

For a reusable reply, save text such as `Hi {{Name}}, your order is ready at {{Place}}.` Search for `is:template`, select the reply and press **⇧⌘F** to fill in the fields. Enter each value once, review the draft, then copy or paste it. The original keeps its placeholders.

If you switch apps while editing, reopen the shelf and choose **Resume Draft** within five minutes.

![Paste Special combining three clips into one invitation](docs/screenshots/paste-special.png)

## Paste in order

Select several cards and press **⌘⇧C** to start a stack. To collect items from different searches, press **⌘Return** on each result and type your next search.

For a copied list, spreadsheet row or CSV text, right-click the card and choose **Split into Stack**. You can split by line, tab, comma or semicolon.

Copy or drop more items, then use **⌘V** with Direct Paste to fill one field at a time. Pause the stack to use the clipboard normally. The pencil opens the whole stack in Paste Special.

![A floating stack of three clips in paste order](docs/screenshots/stack.png)

## Get started

The Mac app is signed with a Developer ID and notarized by Apple. See the [release notes and checksum](https://github.com/tillstriegel/CopyPaste/releases/tag/v1.3.0) or [build from source](docs/guide.md#build-and-verify).

Unzip the download, move CopyPaste to Applications and open it. Try a sample clip in the setup tutorial, or skip it and open the shelf with **⌘⇧V**. For optional Direct Paste, choose **Enable Direct Paste**, open System Settings and drag the CopyPaste app from the guide into the Accessibility list (or add it with **+**). Turn on its switch there. Without Accessibility, press **⌘V** after choosing a card. Allow clipboard access separately if macOS asks when you copy something.

Prefer to paste yourself? Select **Copy Only** in **Settings → General**. Return, double-click and the number shortcuts copy the item and leave History in order. Press **⌘V** in the destination app.

To keep formatting in Mail and use plain text in another app, open the shelf in each app. Under **More options**, choose **Text Format in** followed by the app name. Choose **Use Default** to follow the general setting again.

In **Settings → Shortcuts**, customize global keys and commands on the shelf. To keep **⌘V** for regular paste, give **Paste next item** different keys or turn it off. You can also enable a global shortcut to pause and resume capture. Right-click the menu bar icon for a timed pause.

History stays on your Mac in a local database without separate encryption. Unpinned copies expire after 30 days by default. In **Settings → History**, set an item limit or a storage target for unpinned copies. You can also clear copies by time, app, type and stored size. Project items stay in their projects. Use **Reclaim Space** to return unused storage to macOS.

[Guide for source builds](docs/guide.md) · [Compact view](docs/screenshots/compact.png)

## Updates

Right-click the menu bar icon and choose **Check for Updates…**. You can opt into automatic checks. You choose when to install an update.

CopyPaste checks a signed feed on GitHub and verifies the downloaded update. Your clips stay on your Mac. See [the maintainer release procedure](docs/updates.md).
