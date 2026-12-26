# Mac feature comparison

**Estimated coverage is 89.1% (28.5 out of 32).** CopyPaste supports 28 workflows, partially supports one and omits three.

This is an engineering estimate for local, single-user Mac workflows. It compares CopyPaste with the [Paste Mac guide](https://pasteapp.io/help/paste-on-mac), [keyboard reference](https://pasteapp.io/help/keyboard-shortcuts), [projects](https://pasteapp.io/help/organize-with-pinboards), [search](https://pasteapp.io/help/search-and-filters), [editing](https://pasteapp.io/help/edit-items-before-pasting), [stack](https://pasteapp.io/help/using-paste-stack) and [help index](https://pasteapp.io/help). The installed reference version was 7.2.0.

Each row has equal weight. A supported workflow earns 1, a partial workflow earns 0.5 and a missing workflow earns 0. This measures implementation coverage. It does not imply every workflow has been tested in every destination app. Cross-device sync, collaboration, mobile apps, account management, billing, team deployment and integrations that share clipboard history with AI clients are excluded from the local scope.

| Mac workflow | Credit | What CopyPaste provides |
| --- | ---: | --- |
| Run from menu bar and open at login | 1 | Menu, pause indicator and opt-in login item |
| Open global bottom shelf and dismiss | 1 | ⌘⇧V, Escape, outside click, menu bar |
| Work across displays and Spaces | 1 | Shelf follows the pointer and uses the visible screen frame |
| Compact layout and resizing | 1 | Resize Cards, Compact and List independently by dragging or using the keyboard. Paste Special and the project picker share the list height |
| Record new copies and show newest first | 1 | Timestamped cards, source icons and deduplication |
| Preserve clipboard formats | 1 | Native representations including RTF, HTML, images, PDF, URLs, colors and file groups. 64 MiB capture limit |
| Keep history across restarts and control expiration | 1 | SQLite, age and count limits, an optional storage target for unpinned items, space recovery and selective clearing by time, app, type and size. Items in projects are preserved |
| Pause capture and ignore applications | 1 | Timed and manual pauses, app exclusions and clipboard marker checks across every item |
| Navigate by keyboard and select ranges | 1 | Arrows, first/last, shift and command selection, select all |
| Insert with Return or double-click | 1 | Direct Paste, fallback when access is off and an optional Copy Only mode |
| Copy a selection without insertion | 1 | ⌘C and card menu |
| Plain-text paste | 1 | Shift, card menu and persistent default |
| Numbered quick paste | 1 | ⌘1–9 and shifted variant |
| Paste multiple items together | 1 | Native groups or a plain text draft with custom order, separators, transformations and five-minute recovery |
| Drag out to other apps | 1 | Drag a selection in shelf order. File groups and mixed items keep their separate representations. Text combines into one passage |
| Create, rename, color and remove projects | 1 | Named tabs with eight colors and no configured project limit. Export with optional password protection. Search a project file and copy or import selected items |
| Pin, unpin and move selections | 1 | Pin menu, context menu and drop on a tab. Move a selection from History or another project in one undoable step |
| Reorder cards and projects | 1 | Card drops and tab movement commands |
| Switch between projects | 1 | Searchable project picker, scrollable tabs, ⌘← / ⌘→, a fixed History button and an optional first project for each app |
| Search by content and labels | 1 | Live search, quoted phrases, highlighted passages and links back to saved items |
| Combine type, app, date and project filters | 1 | Project scope, pinned items, source app, type, recent periods and specific dates or date ranges |
| Find and extract text in images | 1 | On-device text search in images and PDFs, selectable results, indexing of older copies and removal of indexed text |
| Preview with Space | 0.5 | Separate or inline preview of text, zoomable images, colors, PDFs and file groups. Open individual files in Quick Look on request. Inspect a link's host, path and query values locally without an embedded browser |
| Create text, rename and edit cards | 1 | Native text editor with RTF support. HTML-only styling can be lost on edit |
| Rotate images | 1 | Rotate a still image at full resolution and undo to restore the original. Crop or cover areas and copy or save a separate PNG |
| Delete and undo | 1 | Undo and redo up to 20 manual changes, including project order. 64 MiB of clipboard data. Clear History cannot be undone |
| Collect a stack and paste sequentially | 1 | Floating queue, ⌘⇧C, ⌘V, double-click and paste all |
| Manage the stack | 1 | Drop new items, split text by line, tab, comma or semicolon, move or remove rows, reverse the order, undo the last edit, pause and resume, or combine a draft |
| Customize keyboard shortcuts | 1 | Record, disable and restore global shortcuts, stack paste keys and shelf commands. The item actions menu has a shortcut on macOS 14.4 and later. Navigation, quick paste and standard editing keys stay fixed |
| Locked projects | 0 | Password protection is available for exported files only |
| Context-aware intelligent suggestions | 0 | No screen capture or context model |
| Share extension | 0 | No system share extension |

## Verification

The automated tests use generated items. They check capture and restore, format preservation, marker handling, persistence, rollback, expiration, 200 projects, selection, stack order, search and local image recognition. The interface checks exercise the native shelf, resize and reset, keyboard navigation, previews, project creation and transfer, Paste Special, quick paste, timed pause and shortcut changes.

The direct paste check sends ⌘V to a test app that reads an isolated pasteboard. It verifies original and edited text, repeated entries in a stack, and cancellation when the screen sleeps. The installed app must have its own permission. The shortcut check verifies registration and dispatch separately. It does not press a system-wide shortcut against the user's existing clipboard manager.

Manual checks still useful on a personal setup include drag-and-drop into the intended destination apps, login behavior, the permission dialogs, full-screen Spaces and physical keyboard shortcuts alongside other utilities.
