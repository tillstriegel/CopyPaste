# CopyPaste guide

A native menu bar clipboard manager for macOS 14 and later. CopyPaste stores new copies on this Mac. No account or server is required.

This guide follows the source code. For the current download, see the [CopyPaste 1.3.0 guide](https://github.com/tillstriegel/CopyPaste/blob/v1.3.0/docs/guide.md).

## Start

1. On an Apple silicon Mac, [download the Mac app](https://maccopypaste.com/#download), unzip it and move CopyPaste to Applications. Open it from there. The app is signed with a Developer ID and notarized by Apple.
2. Copy something new. If macOS asks about clipboard access, allow it for CopyPaste. CopyPaste starts with the first new copy after launch.
3. Put the cursor in a destination app and press **⌘⇧V**. The newest copy appears first. Press **Return** or double-click an item.
4. For direct paste, click **Enable Direct Paste** and approve CopyPaste in System Settings. If access is off, Return and double-click place the item on the clipboard. Press **⌘V** to insert it.

Click the clipboard icon in the menu bar to show the shelf. Right-click it for settings, pause and quit.

To update, right-click the menu bar icon and choose **Check for Updates…**. Automatic checks are optional. You choose when to install an update.

If the shelf says **Clipboard access is off**, click **Open System Settings** on the empty shelf or in **CopyPaste Settings → Privacy**. Under **Privacy & Security → Paste from Other Apps**, allow CopyPaste and copy something new. You can still use saved clips while access is off. Direct Paste uses a separate Accessibility permission.

For optional Direct Paste, follow the first-run tutorial or choose **Enable Direct Paste…** in the shelf or **Settings → General**. **Open System Settings** opens **Privacy & Security → Accessibility**. If CopyPaste is missing, drag its icon from the floating guide into the list, or use **+** to add the packaged app. Turn on the switch and return to setup. If macOS asks you to quit and reopen, the setup resumes. You can skip this at any point and use **⌘V** yourself. To see the tutorial again, right-click the menu bar icon and choose **CopyPaste Tutorial…**.

To paste manually even with Accessibility access, choose **Settings → General → Copy Only** or turn on **Copy Only Mode** in the shelf’s **More options** menu. Return, double-click and **⌘1–9** copy the item without moving it in History. Press **⌘V** in the destination app. **⇧Return** copies plain text and **⌘C** keeps the original formats.

In Copy Only mode, CopyPaste sends no keys to other apps. **⌘⇧C** starts the stack without copying the destination app’s selection. Copy or drop items to collect them. Double-click one item or choose **Copy All**, then press **⌘V** in the destination. The stack paste shortcuts stay off until you return to Direct Paste.

Open **Settings → Shortcuts** to change the default keys in this guide.

If the shortcut to open CopyPaste is unavailable, click the clipboard in the menu bar to open the shelf. Right-click it and choose **Change Unavailable Shortcuts** to see which keys need attention. Choose **Try** beside the suggested shortcut or click the current keys to record your own. A failed attempt leaves your previous shortcut in place.

- **Global** controls the keys for opening the shelf, using the stack and pausing history from other apps. Global pause is off by default. Use a letter or number with ⌘ or ⌃ and at least one other modifier. If a global shortcut is unavailable, CopyPaste retries every three seconds.
- **On the Shelf** changes the keys for views, projects, editing, opening, revealing and pausing. These work only inside CopyPaste. You can also use ⌘ with a single letter. When the search field has focus, press **Tab** to return to the items before editing them.
- **Reference** lists fixed shortcuts for navigation, search, paste and editing a draft.

Click the keys next to an action and press the new combination. Press **Esc** to cancel. Turn a shortcut off to free its keys and keep the combination for later. The menu next to each shortcut restores the default. CopyPaste checks for conflicts before saving.

A paste moves the item to the front of History, even if it was only in a project. With Direct Paste selected, **Return**, double-click and **⌘1–9** do this as soon as CopyPaste prepares the clipboard. This includes the fallback where you press **⌘V** yourself. Explicit **Copy** actions and Copy Only mode leave History unchanged. Pasting several items keeps them in paste order. Projects keep their custom order.

### Choose the text format for an app

Open the shelf from Mail and choose **More options → Text Format in Mail → Keep Formatting**. In a text editor, use the same menu to choose **Plain Text**. CopyPaste uses the destination app, regardless of where you copied the item.

The choice applies to Return, double-click, the number keys, the preview button and Paste Stack. The stack checks the active app for each step. In Copy Only mode, choose the item while the intended destination is active, then press **⌘V** there.

- **⇧Return** always uses plain text. For one formatted paste when plain text is the default, right-click the item and choose **Paste with Formatting**. **⌘C** keeps the original formats.
- **Use Default** removes a choice. Change the general setting in **Settings → General → Use plain text by default**. When you have saved choices, you can also manage them under **Text format by app**.
- App choices stay on this Mac. Ignored apps use the general setting. Changing the format leaves your saved clips intact.

## Find and preview items

Choose **Cards**, **Compact** or **List** in the toolbar. **⌘L** switches between the list and the last card layout. Drag the top handle or press **⌘+** and **⌘−** to resize. Each layout remembers its height. Paste Special and the project picker use the List height. Double-click the handle or press **⌘0** to reset the active layout.

Press **Space** to preview a selected item above the shelf. A tall shelf makes room for the preview and returns to its saved height when you close it with **Space** or **Esc**. The preview follows the selection and closes if a search or project has no results.

With several items selected, press **Space** to see them in paste order. **Plain Text** shows how text clips join. **Items** lists each clip, including files and images. Click the minus button to leave a clip out of the selection. It stays in your library. Press **Esc** to close the preview and keep the selection, or choose **Paste Special** to edit the combined text.

With VoiceOver, use the Actions menu on a card or list item to select, preview, copy, pin or add it to the stack. Activating the item pastes it. Without Direct Paste, activation puts it on the clipboard.

### Compare two versions

Select two text clips. Press **Space** and choose **Compare**, or right-click either selected clip and choose **Compare Text**. The first item on the shelf appears on the left. The numbers follow paste order.

![Two versions of an invitation with a change of entrance highlighted in both panes](screenshots/compare-text.png)

Use the arrows or **⌥↑** and **⌥↓** to step through changes. Both panes scroll to the same change. The copy button above each pane copies that version as plain text. You can also select a passage and press **⌘C**. **Return** still uses both items.

Compare checks plain text, including spaces, line endings and Unicode forms. Formatting differences do not count. The two texts can contain up to 512 KiB in total. Long changes appear as a single passage.

### Search and filter

Type to search. Words can appear in any order across the item, its title, the app name, the type and indexed text. Use straight double quotes to keep a phrase together.

| Type this on the shelf | Find |
| --- | --- |
| `app:Notes "opening day"` | Clips from apps with Notes in their name that match the phrase |
| `type:link app:Safari` | Links from Safari |
| `project:"Book launch" cover` | Matches for cover pinned in projects with Book launch in their name |
| `is:pinned type:image type:pdf` | Pinned images and PDFs, including items removed from History |
| `is:template welcome` | Saved text with fields and the word welcome |

Use `type:text`, `type:rich`, `type:link`, `type:image`, `type:file`, `type:pdf`, `type:color` or `type:other`. Repeat an app, project or type filter to include either value. For example, `app:Mail app:Messages` searches both apps. The open project and menu filters still apply. To find the literal text `app:Mail`, type `"app:Mail"`.

Large searches run in the background. Press **Return**, **⌘1–9** or **⌘⇧C** as soon as you finish typing. CopyPaste uses the results of your latest search. **Tab** moves to the results. **Esc** clears a pending search.

Click the filter button or press **⌘F** in the search field. Combine **Pinned Only**, **Templates Only**, type, application and copy date. Apps with the same name show their identifiers so you can select the right one. Right-click an item and open its app menu to see other copies from that app.

Under **Copied**, **Today** and **Yesterday** select local calendar days. Use **Choose Dates** for a specific day. For a range, check **Through** and set the last date. Both dates are included. **Last 24 hours**, **Last 7 days** and **Last 30 days** move with the clock. All these filters use the copy date, even if you pasted the item again later.

Click the **×** beside a filter or choose the checked option again to remove it. **Clear Filters** keeps your search text. **Clear** in the footer removes the search text too.

In the list, press **↑** and **↓** to browse clips while you type. The preview scrolls to the first match in text. Use **⌥↑** and **⌥↓** or the preview arrows to move between matches in the same clip. The orange highlight marks the current match. For more than 200 matches, CopyPaste finds one at a time. Select part of a text preview and press **⌘C** to copy just that passage. On a narrow display, press **Tab** to leave search, then **Space** to open a separate preview.

CopyPaste shows very long lines in parts. Use the left and right arrows above the text to read each part. Choose **Show Match** to return to the search result. Click in the text, then press **⌘A** and **⌘C** to copy every part. When **Show All** is available, choose it to select a passage across parts.

### Check item details

Choose **Details** in the preview or right-click a clip and choose **Show Details**. Check the source, copy or save time, last paste, projects and size of each saved format. File references count toward the total but the files themselves stay in place. Hover over a size for the exact byte count. Use the arrow keys to compare clips and choose **Preview** to return.

For text, **Details** also shows character, word and line counts. A line break counts as one character. Wrapping a line on screen does not add a line. For text over 256 KiB, new cards and Paste Special show the UTF-8 size while you work.

### Images, files and PDFs

For an image, double-click to zoom in or fit it again. You can also pinch, use the magnifying glasses or scroll around a larger view. Large screenshots load more detail as you zoom. The preview uses up to 4,096 pixels on the longest side and keeps the original for pasting.

Choose **Text** to read and select recognized words. A search that matches these words opens the text automatically. **Copy All Text** leaves the saved image intact. **Extract Text** saves a separate text item.

Use **Rotate Left** or **Rotate Right** to turn a single image by 90 degrees. CopyPaste saves the result as a full-resolution PNG. Extended-range colors are converted to standard range. Press **⌘Z** on the shelf to restore the original. If the image has several frames or is too large to rotate safely, CopyPaste leaves it unchanged.

For files, **Files** lists each name and folder. Choose **Paths** to select part of a path or **Copy All Paths** to copy one path per line. The eye button opens that file in Quick Look. Choose **Files** to return. The saved item still refers to the whole group. Finder, Quick Look and path copying require a local file path for every item. You can still paste the original group if it contains a remote or invalid file reference.

For a copied PDF, select a passage on the page and press **⌘C**. **Extract Text** saves the selectable text in page order as a text item. To search new PDFs automatically, turn on **Settings → Privacy → Index selectable text in new PDFs**. This option is off by default. It reads PDF data copied to the clipboard and leaves file references alone. Locked PDFs and PDFs that prohibit copying are excluded. Scanned pages need a text layer.

Right-click a single item for more copy options. **Copy as RGB** converts a six-digit hex color to CSS. **Copy Image Text** copies text that CopyPaste has already recognized. These actions leave the saved copy intact.

### Web pages and links

If an app supplies only HTML, CopyPaste looks for text in copies up to 256 KiB. It reads the markup locally without loading linked images or running scripts. You can search this text, preview it or paste it without formatting. A normal paste of the original item keeps the HTML. Editing it saves the text without the original web styling.

For HTML lists, each item starts on a new line. For tables, tabs separate the cells and line breaks separate the rows. To paste one cell at a time, right-click the item and choose **Split into Stack → By Tab and Line**. A line break inside a cell stays with that cell.

For a web link, the preview shows the address and its parts. On a short shelf, click **Show Parts**. Copy the host, path, fragment or an individual query value with its copy button. Escapes such as %20 stay encoded. CopyPaste reads the address locally. Only **Open Link** visits the site.

**Copy Clean Link** leaves out the parameters marked **Tracking**, such as UTM campaign tags, gclid and fbclid. Other values stay in the link. Check them before sharing it.

![Link preview showing the destination, ticket details and a tracking parameter](screenshots/link-preview.png)

## Crop a screenshot or cover details

Select a still image and press **⌘E**, or choose **Edit Image** from its menu.

![An exhibition schedule with a crop selection and a black cover over the contact address](screenshots/image-editor.png)

1. Choose **Crop** (**C**) and drag across the area to keep. Drag inside the selection to move it. Drag a corner to resize it.
2. Choose **Cover** (**B**) and drag over each detail you want to hide. Zoom in to check the edges of the black areas.
3. Use **⌘Z** and **⇧⌘Z** to undo and redo changes. **Reset** clears all edits. The preview shows the size and position of the active area in original pixels.
4. Press **Space** or click the eye to review the finished PNG. You can zoom in and check the output dimensions and file size. Press **Space** again to continue editing.

To work from the keyboard, press **A** to add a centered area. Use the arrow keys to move the crop or the last cover. Hold **Shift** to resize it or **Option** to move in ten-pixel steps.

**Copy PNG** (**⌘C**) flattens the result into one image and closes the shelf. It leaves out the original clipboard formats and any text recognized in the original. **Save as New** (**⌘S**) saves a separate PNG in History and the current project. **Esc** cancels the edit. The editor also closes if the original changes or expires.

The original remains in your library, including any sensitive details. Check which item you are sharing. If saving would delete the original under your history limits, use **Copy PNG** or pin the original first.

## Paste Special

Select one or more items and press **⌥Return**. The draft can combine text, links, colors, file paths, recognized image text and indexed PDF text. Rich text becomes plain text. The originals stay in the library.

1. Choose a separator, such as a blank line, tab, or custom string. Use **Reverse** or the arrows next to the source items to change the order.
2. Edit the draft or use **Transform** to change case, trim lines, remove duplicate or blank lines, or make one line. Choose **Stop** or keep typing to cancel a running transform. Once the draft differs from the joined text, **Reset Edits** makes the order and separator available again. **⌘Z** undoes a text change, including a transform or reset.
3. Press **⌘Return** to paste. Without Direct Paste, this copies the draft so you can insert it with **⌘V**. **Copy** keeps the order of History. **Esc** discards the draft and returns to your selection.

Press **⌘F** in the draft to find and replace text. Use **⌘G** or **⇧⌘G** to move between matches. **Aa** turns on case matching. **Replace** changes the selected match and moves to the next. **Replace All** changes the draft in one undoable step. Press **Esc** to close Find before leaving the draft.

Choose **Save Clip** or press **⌘S** to keep the draft as a text item without pasting. It goes to History and the current project, if one is open. If the item already exists, CopyPaste selects it without changing its date or order. Saving does not consume stack entries. If a history limit would delete a source item, the draft stays open so you can copy it instead.

If the library is busy or the disk is full, your draft stays open. Wait for the library or free some space, then press **⌘S** again. You can also choose **Copy** to use the text without saving it.

If you switch apps, hide the shelf or open Settings, CopyPaste keeps one unfinished draft in memory for five minutes. Reopen the shelf and choose **Resume Draft** or press **⌥⇧Return**. The text stays hidden until you resume. You return to the original project, paste order and text selection. Find and Undo start fresh.

Choose **Discard** to forget a hidden draft. CopyPaste asks before you replace the draft, delete its project, or edit or delete one of its original items. Choose **Cancel** to keep the draft. Undo can restore the item, but it can’t recover the draft.

Screen sleep, quitting CopyPaste and clearing all history also discard the draft. Recovery ends if a source item expires from the library or you remove a stack entry used in the draft.

To change the original text instead, select one item and press **⌘E**.

In the saved text editor, **⌘Return** saves your changes. Saving without edits keeps all original formats. Editing rich text saves RTF and plain text. If the original expires while you edit, you can save your changes as a new item or cancel.

### Reuse text with fields

Choose **Templates Only** in the filter menu or type `is:template` to find text clips with fields such as `{{Name}}`. Add `is:pinned` to see only templates saved in a project.

1. Press **⌘N** and save a message such as `Hi {{Name}}, I’ve reserved {{Seats}} seats for {{Day}}.` Pin it to a project to keep it handy.
2. Select the message and choose **Fill In Fields** at the bottom of the shelf, or press **⇧⌘F** while searching. If you already use those keys for another command, that command keeps them. In a Paste Special draft, **⇧⌘F** always fills the fields.
3. Use **Tab** and **Shift-Tab** to move between fields. Enter each value once. A blank field leaves its placeholder in the draft.
4. Press **Return** to apply the values. Review the text and press **⌘Return** to use it. **⌘Z** undoes all the values together.

To add a placeholder in Paste Special, choose **Fields → Insert Field** and type the name. Start the name with a letter or number. It can also contain spaces, periods, hyphens and underscores. Use up to 64 characters inside the braces, 40 distinct names and 10,000 placeholders per draft. Names are case-sensitive.

Filling a draft leaves the original unchanged. A normal paste keeps the braces. Values you enter are plain text, even if they contain braces.

## Work with projects

Click **+** or press **⌘⇧N** to create a project. Choose a name and color. Use the pin on any card, right-click a selection, or drag a card onto a project tab. One item can belong to several projects. There is no configured project limit.

Press **⌘P** or click the folder to find a project by name. Type words in any order. Use **↑** and **↓** to preview each project. Press **Return** to open it or click an item in the preview to go directly to that item. **Esc** returns to the previous search and selection.

To pin the selected items, press **⌘D**, find a project and press **Return**. A checkmark shows what is already there. Only new items go to the end of the project. If there are no matches, **Return** opens the new project dialog with your search as the name.

To move items, press **⇧⌘D** or choose **Move** in the project picker. Check the source at the bottom of the window, select a different project and press **Return**. You can also choose **New Project**. One **⌘Z** undoes the entire move, including creation of a new project.

- Moving from a project removes only that project's pins. The items stay wherever else you saved them. Items already in the destination keep their positions.
- Moving from History takes the selection off the timeline. You can still find the items by searching History. Pasting an item brings it back to the timeline.
- If a search finds an item saved only in a project, open that project before moving it. To keep all its current pins, use **Pin**.

If the library is busy, the picker keeps your selection and search. Press **Return** to try again. A drop or a new project with selected items requires the full selection. If an item expires, select the remaining items and try again.

Right-click a tab to rename, recolor, move or delete it. Drop a card on another card in the same project to move it before that card. Dropping on the project tab moves it to the end.

The **History** button stays beside the filters as you scroll through projects. On a narrow shelf, look for the clock icon. Press **⇧⌘←** while browsing a project to return to the newest item in History.

### Choose the first project for an app

Open the shelf from the app where you want to use a project. Right-click the project tab and choose **Open First In**. Check the app name. The next time you open the shelf from that app, you can paste the first item with **Return** or use **⌘1–9** to choose another.

One project can open first in several apps. Choosing another project for the same app replaces the previous choice. Uncheck an app to start in History again. **⌘Z** undoes a change. History opens if the project is empty or the app is ignored.

These choices stay on this Mac. They are left out of project files. They change which tab opens and leave new copies in History.

### Remove and restore items

In History, **Delete** removes unpinned items immediately. If any selected item is pinned, CopyPaste asks what to do first.

- **Remove from History** keeps pins in their projects. Search still finds those items. Pasting one brings it back to History.
- **Delete Everywhere** also deletes the pinned items from all projects. For items saved only in projects, you can delete them everywhere or cancel.
- Both choices delete the unpinned items in the selection.

In a project, **Delete** removes the selected items from that project. Removing the last project reference to an item outside History deletes it. Clear History keeps project items.

Choose **Undo Delete** or press **⌘Z** on the shelf to restore the deleted items and their project positions. **⇧⌘Z** redoes the change. Undo keeps up to 20 manual changes and 64 MiB of clipboard data for this session.

New copies and automatic cleanup keep unrelated edits available, even when History is full. Undo stops at a change that would affect an expired or recopied item. **Clear History** clears Undo. CopyPaste asks before a permanent deletion if the selection is too large to undo or contains an unreadable item.

### Transfer a project

1. Right-click a project tab and choose **Export Project**. Choose a private location for the file. Leave **Protect with a password** on and enter a long, unique password twice. CopyPaste cannot recover it.
2. On the other Mac, double-click the **.copypasteproject** file in Finder and choose **Review**. You can also use **More options → Import Project** on the shelf. Only open project files you trust. Enter the password if prompted.
3. Check the name and items. All items start selected. Type to search the file. Each search selects all matches. Click a row to select only that item. Hold **⌘** to select separate items or **Shift** to select a range.
4. Choose **Import** to save the selection in a new project. Choose **Copy Only** to put it on the Mac clipboard without saving it to the library. **Cancel** keeps your shelf search and selection. If you opened the file from Finder with the shelf closed, only an import opens the shelf.

Press **↓** to move from search to the first match. In the list, press **⌘A** to select all matches, **⌘F** to search again or **⌘C** to copy the selection and close the window. Copy Only pauses a running stack and leaves its entries in place. Other apps can read the clipboard.

If a copy or import fails, the window keeps your search and selection. Check the message, then choose the same action to try again.

The file includes the project name, color, item order, labels and all original clipboard formats. These can contain information you do not see in the preview. File references keep their original paths. Transfer any referenced files separately. CopyPaste leaves out unrelated history, source app labels, dates, usage and search indexes.

Password protection covers the exported file only. If you turn it off, anyone with the file can read it. CopyPaste skips clipboard changes while the password dialog is open. After import, the items are in the local library, which has no separate encryption.

An import creates independent copies in the original order. If the name is taken, CopyPaste adds a number. The new items stay in the project until you paste them. You can find them from History with a search. CopyPaste uses the image and PDF indexing settings on this Mac. If the library is busy, choose **Retry** to save the selection. Press **⌘Z** to undo the import as one change.

Each project file can contain up to 10,000 items. The whole file, including labels and format information, must fit in 64 MiB. For larger projects, pin smaller groups of items to separate projects and export each one.

## Keyboard

On macOS 14.4 or later, press **⌘K** to open **Item Actions** for the selected clips. Use the arrow keys to browse the menu and press **Return** to choose an action. This also works from Search. Press **Esc** to close the menu. On any supported version of macOS, right-click a clip for the same menu.

| Keys | Action |
| --- | --- |
| ⌘⇧V / Esc | Open or dismiss the shelf. Escape clears search or closes preview first. |
| ⌘L | Switch between the list and cards |
| ⌘K | Show item actions on macOS 14.4 or later |
| ⌘+ / ⌘− / ⌘0 | Enlarge, shrink or reset the shelf |
| ← / → or ↑ / ↓, ⌘↑ / ⌘↓ | Move one item, or jump to the first or last item |
| Shift + arrow, ⌘A | Extend selection or select all results |
| ⌘← / ⌘→ | Switch between History and projects |
| ⇧⌘← | Go straight to History from a project |
| ⌘P / ⌘D | Find a project to open / pin the selection to a project |
| ⇧⌘D | Move the selection from History or the current project to another project |
| Type or ⌘F, Tab | Search, then switch between the field and results |
| ⌥↑ / ⌥↓ | Go to the previous or next match, or step through changes in Compare |
| ⌘G | Reveal a match in history or its project |
| Return / ⇧Return | Paste or paste plain text |
| ⌘Return on the shelf | Add the selection to the stack and select the search text |
| ⌥Return / ⌘Return | Open Paste Special / use the draft |
| ⇧⌘F | Fill in the selected template or an open draft |
| ⌥⇧Return | Resume an interrupted draft within five minutes |
| ⌘S | Save a draft as a reusable clip |
| ⌘1–9 / ⇧⌘1–9 | Paste a numbered result normally or as plain text, even during search |
| ⌘C | Copy selected items or selected preview text |
| Space / ⌘O | Preview, or open a web link or reveal files in Finder |
| ⌘N / ⌘⇧N | Create text or a project |
| ⌘E / ⌘R | Edit text or an image / rename a card |
| Delete / ⌘Z / ⇧⌘Z | Remove, undo or redo |
| ⌘⇧C / ⌃⌥⌘V | Start a stack or add selected cards / paste the stack together |
| ⌘T / ⌘, / ⌘Q | Pause or resume, open settings, quit |

Hold ⌘ while clicking to select individual cards. Shift-click selects a range. Press **Return** to paste or drag any selected card or list row to another app. Both use the order on the shelf. Combined text uses one line break between items. CopyPaste offers each file or mixed item separately. The destination decides which items and formats it accepts. Dragging leaves History and the clipboard unchanged.

Combined pastes and drags have a 64 MiB limit, including formatting. For larger selections, try plain text or paste in smaller groups. Paste Special checks the combined text and separators before it joins them. If a separator is too long, the previous draft stays available.

Some apps copy several items in one action. CopyPaste keeps each text item in order, including RTF formatting where available. If a copy contains both text and an attachment, CopyPaste keeps them together, even with plain-text paste. Paste Special cannot turn a mixed group into a text draft.

If another copy arrives just before or during a paste, CopyPaste stops when it detects the change. Give it a moment to save or skip the new copy, then try again. When two apps write at the same instant, one copy can still replace the other. Check the clipboard before you retry.

If macOS rejects a saved format, CopyPaste stops before replacing the clipboard. For a text item, try **⇧Return** to use just its text. For other items, copy the original again.

If the library is busy or the disk is full, a warning appears in the menu bar. Wait a moment or free some space. Open the shelf and choose **Retry Save** before you copy something else. CopyPaste saves the original copy with its date and source. It leaves the clipboard unchanged and keeps a paused stack paused. Dismissing the warning, pausing History or changing ignored apps cancels the retry.

If you see **Paste order wasn’t saved**, the clipboard write already succeeded. Choose **Save Order** to record the original paste time without pasting again or taking another item from the stack. Do this before the next copy or library change.

## Fill fields in order

Start a stack with **⌘⇧C**. Use it on the shelf to add selected items or in another app to copy the selection with Direct Paste. Copy more items normally or drop text, images or files onto the floating stack. Drops also go into History and follow the same privacy rules as copies. A group of files stays together.

To collect results from different searches, find the first item and press **⌘Return** on the shelf. Type the next search over the selected text and press **⌘Return** again. The number beside the stack icon shows how many items you have. Click the icon to review the stack. You can also right-click a selection and choose **Add to Stack and Search Again**.

For a list or spreadsheet, right-click a single text item on the shelf and choose **Split into Stack**. If the item is already in the stack, right-click its row and choose **Split Item**.

CopyPaste can also read a copy or drop that contains only CSV or tab-separated data in UTF-8 or UTF-16 with a byte order mark. A normal paste of the original item keeps the format supplied by the app.

- **By Line** keeps quotes and tabs inside each line. **By Tab and Line** reads spreadsheet cells from left to right, then continues on the next line. Both keep spaces around values.
- For copied CSV text, choose **By Comma (CSV)** or **By Semicolon**. For example, `"Berg, Sofie", Berlin` gives you two entries, `Berg, Sofie` and `Berlin`. The semicolon option keeps decimal commas. Both remove spaces and tabs around fields and keep spaces inside quotes. If the quotes are incomplete, the stack stays as it was.
- When you split by tab, comma or semicolon, a quoted cell can contain separators and line breaks. Inside a quoted cell, two double quotes give you one double quote.
- Each value becomes a plain text entry. CopyPaste skips blank lines and cells. Split up to 1,000 values at once.
- History keeps the original with its formatting. Editing or deleting the original removes its split entries.

Use the stack to fill a form.

- With Direct Paste and the shortcut available, **⌘V** takes the next item. Double-click any row to take that item first. Without Direct Paste, double-click to copy, then use **⌘V** in the destination.
- If you copy from an ignored app, copy an item marked private or copy while History is paused, **⌘V** uses the clipboard and leaves the queue in place. Choose **Use Stack** to give **⌘V** back to the stack. The next copy added to the queue also restores the shortcut. You can still double-click a row or use a custom stack shortcut.
- To keep **⌘V** for regular paste while a stack is active, change or turn off **Paste next item** in **Settings → Shortcuts**. You can set **Paste entire stack** separately. Both shortcuts are active only when the stack is ready to paste.
- Use the arrows to move an item or reverse the stack. Undo restores the last move, reversal, split, removal or addition from the shelf and keeps later copies. Pasting clears stack undo.
- Choose **Paste All** to use the entries already in the stack. A copy that arrives while you paste stays in the queue. For text, file paths and recognized image text, the pencil opens **Paste Special**. Cancel returns to the stack. Submitting the draft leaves any items added while you edited it.
- If CopyPaste cannot save a new copy, the stack pauses and leaves that copy on the clipboard. Use **⌘V** to paste it normally. Choose **Resume** to continue with the same queue.
- If an item expires, is deleted or loses its split fields after an edit, the stack pauses. CopyPaste keeps the other entries, including the new copy that triggered a history limit. Choose **Resume** and check the order before you paste again.
- **Pause** hides the entries and gives you normal **⌘V**. History still saves new copies. Use **Pause History** to stop capture. If the screen sleeps, you copy from the shelf or CopyPaste loses the paste destination, the stack pauses. Resume it from the floating bar or menu bar.
- The last paste closes the stack. Closing it yourself or quitting CopyPaste discards the queue. The original items stay in your library.

## Data and privacy

Right-click the menu bar icon or open the shelf options. **Pause For** stops capture for 5 minutes, 15 minutes or 1 hour, even across a restart. **Pause History** pauses until you resume. During a timed pause, **Settings → Privacy → Stay Paused** cancels the timer. Resuming skips anything already on the clipboard.

When macOS reports display sleep, system sleep or a switch to another user, CopyPaste closes the shelf and stops capture. It cancels image edits, pending confirmations, project password prompts and shortcut recording. Unsaved changes in Edit Text, Rename Item and the project editor stay open for you to finish.

When you return, CopyPaste skips the current clipboard and keeps the stack paused. Manual pauses and scheduled resume times stay in effect. These notifications do not cover every screen lock. Pause History before handling private data.

To ignore one source, right-click a clip, open the app name and choose **Ignore Future Copies**. Confirm the choice. Existing clips stay available. Manage the list in **Settings → Privacy**.

To find text in earlier copies, open **Settings → Privacy**. Enable images, PDFs or both and choose **Index Older Items**. This checks items without indexed text in History and projects. **Stop** cancels pending work and keeps finished results. **Remove Index** removes the recognized text and clears Undo. It keeps the original images, PDFs and any separate text clips. Turn off the corresponding options to stop automatic indexing of new copies.

Open **Settings → History** to check how many items you have and how much space the library uses.

- By default, CopyPaste keeps History for 30 days with no limit on count or size. Age starts when you copy an item. Pasting changes its position without extending its lifetime. **Maximum items** keeps the first items in History after the age check.
- Set **Unpinned storage target** to 250 MB, 500 MB, 1 GB, 2 GB, 5 GB or 10 GB. After the age and count checks, CopyPaste removes the least recently used unpinned items first. It keeps the most recent unpinned item even if that item exceeds the target. Project items do not count toward the target.
- Review any deletions before you apply a limit. CopyPaste checks the target when it starts, each hour and when it saves a new copy. Changes from edits or removing pins count at the next check. The file on disk also contains project items, database records and reusable space, so it can exceed the target.
- To clear part of your history, combine a time range, app, type and minimum stored size. Choose **Clear History** and review the counts before you confirm. A copy made while you review stays in History.
- **Stored size** includes all copied formats, saved text and labels. For files, it counts the stored references. Choose a minimum of 1, 5, 10 or 25 MB to see the total size of matching copies. The confirmation shows only the size of items that will be deleted. Items kept in projects still use space.
- Items that leave History stay in their projects. Search from History still finds them. Clearing History removes the undo history and leaves your current clipboard alone. The library reuses the space from deleted items for new copies, so the file size can stay the same.
- When there is reusable space, choose **Reclaim Space** to return it to macOS. This keeps the remaining items, projects and Undo history. Clipboard capture pauses during cleanup. Wait for it to finish before copying new items. Older libraries may need extra temporary space the first time.

- The library lives in `~/Library/Application Support/CopyPaste/Library.sqlite`. The folder is private to the account and marked for backup exclusion. The database has no separate encryption. CopyPaste has no telemetry, cloud sync or automatic web previews.
- The packaged app contacts GitHub to check for updates and download them. It checks the signed update feed and archive without sending your clips.
- Run one copy of the app at a time. If another copy changes the library, CopyPaste stops saving over those changes. Quit both copies and reopen one to load the latest history.
- CopyPaste asks macOS to keep its clipboard writes on this Mac and marks them transient. This includes text you copy or cut in search and draft fields. These copies stay out of History and pause a running stack. Other clipboard utilities, system clipboard sharing and destination apps have their own behavior. If you need local-only handling across the whole Mac, check those services separately.
- Opening a link hands it to your browser. The file list uses saved paths. Only choosing Quick Look asks macOS to preview the original file.
- Capture begins with the next clipboard change after launch. CopyPaste skips recognized concealed, transient, auto-generated and remote markers and common password managers. Use **Settings → Privacy** to exclude additional apps. When you remove an app from the list, CopyPaste skips anything still waiting on the clipboard and starts with the next copy.
- CopyPaste checks the clipboard every 200 ms and when an app loses focus. During a switch, it skips the copy if either app is excluded. Apps can omit markers, and rapid changes can still cause missed copies or incorrect source labels. Pause before copying sensitive information.
- Copies over 64 MiB across all offered formats are skipped. Files are references to the originals. Moving or deleting the original can break reuse.
- Image text recognition uses Apple Vision locally and can be disabled for new images.
- Clearing History does not clear another clipboard manager.

## Build and verify

Use Apple command line tools with Swift 6.3 or a compatible Xcode installation. The app bundle includes [Sparkle](updates.md) for updates. The build downloads and verifies the pinned archive on first use. To use a local copy, set `SPARKLE_ARCHIVE` to its path. The unit tests and interface checks run without Sparkle.

```sh
./scripts/build.sh
./scripts/test.sh
./scripts/test.sh -c release
./scripts/smoke.sh
```

The build creates an ad hoc signed bundle for the local architecture. Set `SIGN_IDENTITY` to a local signing identity to sign with it instead. Rebuilding an ad hoc signed app can require renewed permissions.

The tests use isolated pasteboards and temporary libraries. Run them in both debug and release builds to check text editing with and without compiler optimizations.

Run the interface check in an unlocked session. It checks previews last, in a separate process with a fresh library. Leave the mouse and keyboard idle during the check. With Accessibility access it verifies ordinary and edited pastes into a test receiver. Without access it reports that part as skipped. Rendered test windows are in `.build/`.

Use `./scripts/smoke.sh core` to run the checks that include the receiver. To check a smaller group without the receiver, use `keyboard`, `previews`, `editor`, `stack`, `projects` or `settings`. You can combine groups, as in `./scripts/smoke.sh editor keyboard`.

See [Mac feature comparison](../PARITY.md) for scope and differences.
