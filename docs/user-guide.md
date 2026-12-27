# PiFrame user guide

This guide describes what the PiFrame app does, feature by feature. To install, update or remove PiFrame, see the [install guide](install.md); if something does not work, see the [troubleshooting guide](troubleshooting.md). Terms such as session, steer or side conversation are defined in the [glossary](../GLOSSARY.md).

---

## 1. Sessions

### Sessions sidebar

Each session card shows what its agent is doing. A spinner means the agent is working, even after you switch to another session. Only the session open on screen has a coloured border. The dot on the left is a notification dot: it stays dark until the agent writes something you have not seen, then lights up until you open that session. A repository row and the **Pinned** header light their dot too when one of their sessions has news. Unread sessions are remembered across restarts in `~/.piframe/unread_sessions.json`. A thicker outlined cursor appears on a card or repository only while you move through the list with the keyboard; a click never leaves one.

When sessions or repositories have equivalent names (ignoring case and spaces), PiFrame adds the parent folders needed to tell the paths apart. For example, two folders `v1/PiFrame` and `v2/PiFrame` are shown as **v1 / PiFrame** and **v2 / PiFrame**; if the parents match too, further ancestors are added. The distinction stays visible in the list, in pinned sessions, in Quick Launch, in the chat title, in the `/resume` picker and in notifications. Saved names and rename fields do not change; sessions in the same folder can still share a name.

Drag the divider on the right edge of the **Sessions** pane to make it wider or narrower. This works both in the sidebar on wide screens and in the panel opened with **Open sessions**. The width is saved with the layout in `~/.piframe/layout.json`, stays the same when you collapse and reopen the sidebar, and is clamped to the available space. In the browser the layout is saved in the browser's own storage instead.

Below 900 px (the single-pane layout) the sessions list is not a panel but a full page behind the chat, as in iOS Mail. Tapping a session slides its chat in from the right; **Open sessions** slides back to the list. The chat, **File** and the third pane (Git Changes, the browser or Review) follow the chat in the same row: tapping one in the tabs above the chat slides there, and tapping another while it moves turns the slide round at once. Each page keeps its scroll position, selection and unsaved text. PiFrame opens on the chat of the session you had open last, or on the sessions list when none was open or that session is gone.

In the home-screen app you can also swipe, like a native iOS app: a swipe from the left edge of the screen goes one page back (from the chat to the sessions list, from **File** to the chat), and a swipe from the right edge goes one page forward. The page follows your finger. Let go past half the screen, or flick, and the move completes; let go earlier and it springs back. Swipes start only within a finger's width of the edge, so scrolling code blocks and diffs sideways still works. A swipe that starts while you type closes the keyboard only when the move completes, and your draft stays. Swipes are off while a dialog, a menu or the context panel is open; the context panel closes when you drag it toward the right edge. In a Safari tab, where Safari uses the screen edges, use the tabs and **Open sessions** instead.

### Welcome screen and new session

When no session is open, the welcome screen is a place to pick work back up.

- **Resume work**: on the left, the description, **New session** (primary button) and **Browse sessions**. On the right, up to 8 recent sessions grouped by repository, as selectable rows. With a physical keyboard, ↑/↓ move and Enter opens the session. On phones and tablets (without a physical keyboard) the "Ctrl / Cmd + K" hint does not appear. Below 960 px of width the sessions move below the buttons; below 640 px the title is smaller.
- **First launch**: on the first start, the title, description and buttons appear in sequence (300 ms each, staggered by 100 ms, with a slight rise). With **Reduce animations** only a fade appears. The flag is saved in `~/.piframe/app_first_run.json` (key `introPlayed`), separate from `first_run.json`, which is about installing Pi; later launches do not repeat the animation.
- **New session**: opens a 480 px dialog with the "Folder path…" field (prefilled with the active session's folder, if any), a button to pick a folder from the computer and up to 5 recent folders to select with a click. The path is checked 300 ms after the last edit:
  - "Folder not found": the path does not exist and **Create** stays disabled;
  - "Git repository detected · <branch>": the folder is a Git repository, and the branch is read from `HEAD` (on a detached HEAD only "Git repository detected" appears);
  - "Folder found": an existing folder that is not a Git repository.
  Enter creates the session when the path is valid, Esc closes the dialog. The welcome button stays still until you press **Create**.
- In the browser the path cannot be checked on the computer: the field accepts any non-empty path and shows the reminder about the local path. On the computer the check uses the app's file system: if the app and the daemon run on different machines, the result is about the app's machine.

### Long histories

At launch PiFrame shows **Starting daemon…** while connecting, then **Loading sessions…** until the first list arrives. Pinned sessions stay visible without opening their saved histories. PiFrame watches live pinned sessions for activity, including those outside the current page.

While a conversation loads, PiFrame shows its title and a few faint placeholder messages, never an empty chat; with reduced motion they hold still. A conversation you already opened since PiFrame started shows its messages at once. If loading fails, select **Retry**. The Sessions pane keeps the last list visible while reconnecting and refreshes it when the daemon is back.

When you open a session, PiFrame shows the latest 20 messages, including the intermediate steps that belong with them. Only your messages and final agent replies count toward the page size.

As you scroll up, PiFrame fetches the next 20 messages before you reach the top. You can also select **Load earlier messages**. Older messages appear above the one you’re reading, even if you keep scrolling while they load. The button shows how many older messages remain.

At the first or last message, the chat stretches slightly as you keep scrolling with the mouse wheel and springs back when you pause. This effect is disabled when reduced motion is on.

If you stop a run before the agent replies, any partial output and intermediate steps stay with your message. You can scroll back to the start of the session.


---

## 2. Chat pane and composer

### Pi slash commands and command chips

Type `/` in the composer to see Pi's built-in commands as well as those provided by extensions, prompts and skills. `/login` and `/logout` show the provider picker and use the Pi authentication flow; key and token fields are masked. The provider's sign-in page opens in your browser. Until the sign-in ends, the composer also shows the page's address, with buttons to open it again or copy it; a provider that uses a device code shows the code, with a button that copies it and opens the page. PiFrame never stores these addresses and codes or sends them to other devices. Credentials stay in Pi's store, and these prompts are available only in the local app, not from remote clients. Other Pi terminal commands that are not available over RPC show a notice and are not sent to the model.

A command is never plain text:
- `/visualize` asks Pi for a view; see [Choosing when Pi draws views](#choosing-when-pi-draws-views).
- Pick a command from the `/` menu with a click, or with the `↑`/`↓` arrows and `Enter` or `Tab`. The command becomes a separate **command chip** at the start of the composer, with its name, its source (`Pi`, `extension`, `prompt`, `skill`) and an entry animation.
- Only the arguments stay in the text field. The hint shows which arguments the command takes.
- If you type `/name` followed by a space, the command becomes a chip at once. If you send a hand-typed `/name`, the first `Enter` turns it into a chip and the second runs it.
- `Enter` runs the command: while it runs, the chip shows a progress indicator.
- Pi and extension commands (for example `/reload` or `/caveman full`) do not create chat messages. Prompts and skills become a normal user message instead. In the transcript, that message shows the same command chip, with its source, followed by your text, never the expanded prompt or skill.
- `Backspace` in an empty field, or the `×` on the chip, removes the command. Without arguments, `/name` goes back into the field as editable text.
- Text that contains a `/` without a chip (for example `why does /reload fail?`) is sent as a normal message.

### Send with Enter

In **Settings → Appearance → Composer** there is a **Send with Enter** option (off by default):
- **Off (default)**: `Ctrl+Enter` (or `Cmd+Enter` on macOS) sends the message or applies the steer; `Enter` inserts a new line in the composer.
- **On**: `Enter` (or the numeric keypad `Enter`) without modifiers sends the message (or applies the steer while the agent is answering); `Ctrl+Enter` / `Cmd+Enter` still sends; `Shift+Enter` inserts a new line.
- While an IME composition is active (for example CJK input), `Enter` confirms the text without sending, in both modes.
- The preference is saved locally in `~/.piframe/composer_settings.json`.

### Composer during a run

**Status row.** While Pi answers, a 28 px row appears above the input field with the indicator *The agent is answering…*, the elapsed time and the **Stop** button. The row appears and disappears without moving the message being scrolled. With reduced motion the indicator is a static icon.

**Keys during a run.**
- `Esc` stops the run.
- With **Send with Enter** on, `Enter` sends a steer (it redirects the agent without stopping it); `Shift+Enter` inserts a new line.
- With **Send with Enter** off, `Ctrl+Enter` (or `Cmd+Enter`) sends the steer; `Enter` inserts a new line.
- To send a message after the current run, use **Follow-up: queue** to queue it as a follow-up.

**Review button.** When Pi changes files, the composer shows **Review changes (n)** with the number of changed files. Pressing it opens the review of the session's changes; pressing it again closes it. Without changes the button is hidden; it appears as soon as Pi changes a file.

**Empty chat.** A session without messages shows the name of the working folder, the Git branch (if any) and three hints: `/` for commands, `@` to attach a file, `Ctrl/Cmd+K` for the command palette. The input field takes focus as soon as it appears, so you can type at once.

### Step groups

PiFrame shows the intermediate steps the agent takes during a turn (thinking blocks, tool calls and intermediate text) in a compact step group, and keeps the final answer prominent:

- **Step grouping modes**:
  - **Full**: an ultra-compact chat. All intermediate steps, thinking blocks and non-final answers of the agent are grouped into one collapsed, expandable block: the chat shows only the user prompt, an indicator with the number of steps and the time taken, and the agent's final answer. While running, only the title of the last active step is shown, with a loading indicator and a cross-fade between one step and the next.
  - **With thinking (default)**: groups turns that contain thinking blocks (both in history and while streaming).
  - **Always**: groups every turn that has at least one intermediate step (thinking, a tool call or intermediate text).
  - **Off**: no grouping; every message, tool call and thinking block appears on its own in the normal chat flow.
- **Auto-collapse (on by default)**:
  - When a turn ends or a session opens, the step group collapses, showing a short header with the number of tools used, the elapsed time and an excerpt of the thinking.
  - Clicking the header, or pressing Enter/Space when it has focus, expands or collapses the group with a smooth animation.
  - The grouping mode and auto-collapse preference are saved locally and remembered across sessions.
- **Compact step list**: an expanded group takes at most half the window height. If there are more steps, the list scrolls inside it (while running, it follows the last step if you are already at the bottom). At the bottom, **Show all steps (N)** expands the list to full height. When the group is collapsed (by hand or at the end of the turn) and opened again, the compact list comes back.
- **Turn state**: a turn that reaches its final answer shows *Completed N steps*, with a warning icon if a step failed. *Stopped with errors* appears only if the turn itself ended in an error; *Stopped after N steps* if the user stopped it. The final answer always stays outside the group.
- **A message that could not be sent** stays in the chat with the reason, also when the daemon restarted meanwhile. The button beside it sends it again; a double-click puts it back in the composer.
- **Working header**: while a group is running, its header text has a slow shimmer and a three-dot progress indicator. With **Reduce animations** the shimmer stops and the text is drawn in the theme's primary text color.

### Interactive details

In a main session, try asking Pi to show a worker queue with tabs for flow and retry policy.
A model that supports tools can use `ui_render` to show a titled view in your theme. Its text alternative
summarizes the view even with details hidden. Use chat search to find the title or alternative.

Generated surfaces can combine rows, grids and cards with formatted text, code, badges and labeled images.
Layouts reflow in narrow panes. Click or tap tabs and accordion headers to explore, or use Tab to reach a
control and Enter or Space to activate it. The selected tab and open sections stay in place as you resize
the pane or switch themes. Exploring them keeps your choices local to the view.

Ask Pi to compare results in a dashboard to get statistics, progress and an interactive table.
Select a column heading to sort, type in **Filter rows** to match values and check rows to keep track of them.
Selections stay with their original rows as you sort or filter. Table totals, when present, summarize the
matching rows across all pages. Statistics and progress show the overall values Pi supplied. Scroll across
wide tables to reach more columns. Missing values appear as a dash. These controls work locally in PiFrame.

Ask Pi to plot data to get line, bar, area, pie, donut and scatter charts, with bars and areas side by side
or stacked. Point at a chart, tap it or focus it and use the arrow keys (Home and End jump to the ends) to
read its values. Click, tap or press Enter to select a category, slice or point. To select a range,
Shift-click or Shift with the arrow keys, or touch and hold its other end. Press Escape or
**Clear selection** to drop it. Choose a legend entry to hide or show that series. Series differ by marker,
dash or fill pattern as well as colour. **Show values** lists every value as text, which screen readers
also get. All of this stays in PiFrame and sends nothing to Pi.

Ask Pi to propose a change and it can lay it out for review: a file tree, diffs, links to files and a checklist of
follow-up work. Open and close folders and hunks, and select files or hunks while you read; these selections stay in
PiFrame and change nothing. Long hunks show their first 200 lines with **Show more lines**, and PiFrame says when Pi
sent only part of a diff. The open button beside a file reference shows that file in the **Files** pane, or tells you
why it cannot, for example when it does not exist. Ticked checklist items are sent with a form button, like other
form fields.

Ask Pi to explain a process, a system or a history and it can draw a flowchart, a Mermaid diagram or a timeline,
each with a written summary. A diagram first shows all of itself. Use **Zoom in**, **Zoom out** and **Fit**, hold
`Ctrl` (`Cmd` on macOS) while turning the wheel, or pinch; once zoomed, drag to move around it. The plain wheel always
scrolls the chat, and so does a drag while the diagram is shown whole. Click or tap a node to read its details, group and
connections. With the diagram focused, the arrow keys move between nodes, Shift with the arrows pans, `+`, `-` and `0`
zoom and fit, and `Esc` clears the selection. **Show list** writes out every node and connection, which screen readers
also get. A circle is drawn as a pill and a diamond as a pointed box. Your zoom and selection are the same in the
expanded view, and none of this is sent to Pi.

PiFrame draws Mermaid itself and understands `flowchart` and `graph` diagrams only (`TD`, `TB`, `BT`, `LR` or `RL`):
nodes written `id`, `id[box]`, `id(rounded)`, `id((circle))` or `id{diamond}`, the links `-->`, `---`, `-.->` and `==>`
with an optional label (`|label|` or `-- label -->`), flat `subgraph` blocks and `%%` comments. Sequence and other
diagram types, links and clicks, styling, `init` directives, HTML such as `<br/>` and other syntax are not drawn:
you see why, the summary and the source, which you can select and copy. Diagrams are limited to 60 nodes, 120
connections and 8 groups.

Ask Pi for an editable rollout plan to try a generated form. Forms can include text fields, checkboxes,
switches, choices, sliders, and date and time pickers. Use Tab to move between controls or edit them by
touch. A form can offer buttons to check its fields or reset the draft to its starting values. PiFrame
marks invalid fields and keeps each form's edits local while the view stays open. Editing, checking
and resetting a form leave the chat and model unchanged.

A form can also offer a button that sends your choices to Pi. PiFrame first checks the fields, then shows
its own confirmation with the complete message: the request the view wrote, quoted as such, your values by
label and a last line with the same values as data. Nothing is sent until you choose there. **Send** sends it
as your next prompt; while Pi is working the choices are **Queue follow-up** (the default), **Steer now** and
**Cancel**. Cancelling or a failed send keeps your edits. The message appears in the chat and in Pi's history
like anything you type, and sending it grants no permission: tools ask for approval as usual. A device in
view mode cannot send, and a read-only session disables the button.

Every device on the session shows **Sent to Pi** under a form that has been sent, also after a reconnect or a
restart. If that version of the form was already sent, from here or from another device, the confirmation says so
before you choose, and **Send anyway** sends it again as a new request. A device that has not caught up yet is not
allowed to send silently: PiFrame asks again with what it now knows, and your edits stay. If a send gets no answer,
sending the same values again cannot deliver them twice. Should PiFrame's background service stop in the middle
of a send, it says that the message may or may not have reached Pi and leaves the choice to you.

When Pi has published a newer version of a form, sending from the older one offers two choices. **Use latest
revision** fills the newer form with your values and names any that did not fit. **Send older values** sends them
as a new request whose message says they are from an older version. When the newer version has no form, or only
its summary can be shown, the second choice is the only one. Edits you have not sent stay on your device: they are
never sent to the daemon or shown on another device.

PiFrame uses your existing Pi installation and provider. The model can request examples with `ui_examples`.
The tools are unavailable to subagents, workflows and side conversations. An unsupported view stays in
the tool timeline, and Pi can still respond in ordinary text.

Validated components can appear as Pi writes them. A short preparation status stays visible while Pi finishes
the view. The views appear beside the paragraphs they explain and any other completed views follow the answer
in creation order. If you stop the run, unfinished views disappear and completed views stay in the conversation.

Reopening a session restores saved views alongside their original answers, including when you load older
messages. The daemon keeps a copy of successful views and can recover them from Pi history. Reopening a
view sends nothing to Pi. Local choices such as a selected tab reset when you close or reload PiFrame. A saved view
that this version of PiFrame cannot draw, for example one made by a newer version, shows its title and saved summary
in its place. If a definition is missing altogether, expand the tool step to read its text alternative. Deleting the
session removes its saved views.

A forked or duplicated session keeps the views of the conversation up to the point you forked it, each at the version
it had there. Updating a view in either session changes only that session, and deleting the original leaves the fork's
views in place.

Ask Pi to refresh or refine a view and it can change the one you already have, using `ui_update`. The new
answer shows the new version, and each earlier answer keeps the version it explained, marked **Newer version
later in this chat**. An update Pi makes while it is still answering changes that answer's view in place.
Unsent edits carry into the new version where the field still accepts them; other fields start from the new
values. A view changes only when you ask or while Pi is working, never in the background. If an update is
rejected, the tool step says why and the last version stays as it was.

To study a view without losing your place, choose the expand control next to its title. It appears when you
point at the view or reach it with Tab, and stays visible on a touch screen. In a window 900 px or wider the
expanded view opens beside the chat: drag its divider, or focus it and use the arrow keys, to resize it. While it is
open, a companion pane that would squeeze the chat stands as a narrow strip; your saved layout does not change. Use
**Fullscreen** to give it the whole work area and again to return beside the chat. Below 900 px it opens straight
to fullscreen.

The expanded view shows the latest version of the surface, while each answer keeps the one it explained. The
answer and the expanded view of the same version share your form edits, table filter, sort and selected rows,
selected tab and open sections, so a change in one shows in the other. Switching between pane and fullscreen keeps
the scroll position, and so does closing the view and opening it again. Sending a form from it asks for the same
confirmation. Close it with the close button, `Esc` or the back gesture (in the home-screen app, swipe from the
left edge); keyboard focus and the chat return to where they were. Switching to another session, deleting it, or
opening Settings or Review changes closes the view.

#### Finding an earlier view

The title of the expanded view opens the list of every view in this conversation, including those far back in the
history. Type to search by title; two views with the same title are told apart by their ID. Choosing one opens its
latest version. Only the current branch of the current session is listed: views from other branches, other
sessions, side conversations and subagents are not. A very long session lists its 200 newest views.

A view with more than one version shows **Revision 3 of 3** with arrows to the earlier ones. An earlier version is
marked **Older revision**, and **Show latest** returns to the newest. Looking at it changes nothing for you in the
chat or on your other devices; a form sent from it asks whether to use the latest version or send the older values.
A view that this version of PiFrame cannot draw is listed too and shows its summary.

**Go to answer**, the speech bubble in the header, scrolls the chat to the answer that version came from, loading
older history if needed. When the view covers the chat (fullscreen or a narrow window) it closes first.

### Custom visuals

Pi can also write its own simulation or graphic. Such a visual is a program written by a model, so it is framed and
labelled **Custom visual · written by the model**, apart from PiFrame's own controls.

PiFrame runs a visual only where it has verified that the program cannot reach your files, the network or your
sessions:

| Where | Custom visuals |
| :--- | :--- |
| Windows app | Run once the isolation check passes on your device. It runs after the app starts and again when Microsoft updates the WebView2 Runtime; **Settings → General → Generated visuals → Isolation check** shows the result |
| Web, in Chrome and Firefox on a computer, and the iPhone home-screen app | Canvas drawings run once the browser passes a check. A visual that needs a web page does not |
| Other browsers (a Safari tab on the iPhone included), iPad, macOS and Linux apps | Do not run |

Where one does not run, the card shows its title, text summary and the reason. **Show source** opens the program as
selectable text; a very long one is shown in part, with a button that copies all of it.

They are on by default. **Settings → General → Generated visuals → Custom scripts** turns them off on this device only.
PiFrame stops a visual that hangs. On Windows it also limits its memory; a browser cannot, so a visual can use a lot of
it there.

A canvas drawing can be clicked, dragged and, once clicked, typed into; `Esc` and `Tab` return to PiFrame. The mouse
wheel scrolls the chat, unless the drawing asked for it and you have clicked into it. On the web, dragging with a finger
scrolls the chat. On Windows a visual that is a web page can also be clicked and typed into. If such a page writes to the clipboard, PiFrame empties the
clipboard and stops the visual, so what you had copied before is lost.

A visual off screen is paused, and one left off screen for half a minute is closed to free its memory; in a browser it is
closed as soon as it leaves the screen. Scrolling back shows it again. If its program saves your place, as Pi is asked to
do, it returns as you left it; otherwise it starts from the beginning. At most three visuals run at once, those on
screen first.

The buttons at the top of a visual are PiFrame's: **Pause the visual** holds its movement until you choose **Resume the
visual**, and is there only for a visual that can move by itself. **Reset the visual** starts it from the beginning. Your
place is kept on this device only until PiFrame closes. With [reduced motion](#reduced-motion) a visual that would move
on its own shows its first picture and waits for you to choose **Resume the visual**; one whose program follows the
setting itself is left to it.

A visual cannot send anything to Pi. It can suggest an action, shown by PiFrame above the visual as **Suggested by the
visual** with a short name. **Review…** opens PiFrame's confirmation with the exact message and values that would be
sent; nothing goes to Pi until you press **Send** there, and **Cancel** drops it. The visual's program wrote that text,
so read it: it may not match what the visual draws. While Pi works you can queue it or steer, as with a form. Read-only
sessions and view-only devices can read it but not send it. The visual is not told what you did, and a suggestion is
gone when the visual stops.

While Pi writes a visual you see only a progress line. One that was cut off, is malformed or is larger than 1 MiB of
program or 2 MiB of data is never shown as a visual.

#### Changing and reopening a visual

Ask Pi to change a visual and it publishes the next version, either whole or by changing only some lines of the program
or its values. A change that does not fit, for example one that makes the program too large, is not published: the
version you had stays. Earlier versions are kept with their program and values, after a restart, in a fork and on your
other devices, and you can step through them in the expanded view.

Opening an old conversation sends nothing and starts no run of Pi. A visual in it runs only while it is on screen,
under the same checks and limits as a new one. A large one is fetched when you come to it; if that fails, **Try again**
asks once more. A visual made by a newer PiFrame shows its title, summary and program.

#### Libraries

A visual can use the libraries PiFrame ships with the app. Pi picks them; nothing is downloaded, and a visual gets only
the ones it names.

| Library | For | Windows app | Web and iPhone app |
| :--- | :--- | :--- | :--- |
| D3 | scales, shapes and layouts | canvas drawings and web pages | canvas drawings |
| Chart.js | charts | canvas drawings and web pages | canvas drawings |
| Three.js | 3D views | canvas drawings and web pages | canvas drawings |
| Mermaid | diagrams | web pages | not available |
| KaTeX | mathematical notation | web pages | not available |

Mermaid comes without its ELK layout and arranges diagrams with its other one, dagre. Mermaid and KaTeX need a web page, so on the web and in the iPhone app the card says so and shows the summary and source. A canvas 3D view can be
turned by dragging; with a finger, drag it sideways, since an up-and-down drag scrolls the chat.

### Editing a view's source

A view's menu (**…**) has **Edit source**, which opens the expanded view with two sides. **Source** holds the view's
definition as JSON, or a custom visual's program and data. **Preview** draws the last version that passed the checks.
Shortly after you stop typing, PiFrame checks the text by the rules Pi's views have and names the problem, with the
line and column for JSON that does not parse. A custom visual's preview runs under the same limits and device
setting as any visual, and a preview never submits a form or sends anything.

Your edit stays on this device until you choose what to do with it. **Reset** returns to the saved source.
**Back to the view** keeps the edit: the card shows **Unsaved edit: continue**. PiFrame asks before an edit is
discarded, including when you close the window; an edit does not survive closing the app, and in a browser closing
the tab drops it without asking.

- **Save as new revision** keeps it with the conversation, on all your devices. The original stays, and Pi reads your
  revision as the latest one. You cannot save while Pi is working. If a newer revision appeared meanwhile, PiFrame
  shows it and keeps your edit, and you choose to discard yours or to save it over the newer one.
- **Send to Pi** shows the exact message first. It holds up to 32 KiB; save a larger edit instead, and ask Pi about
  it.

Read-only sessions, view-only devices and side conversations can edit and preview, but not save or send.

### Copying and exporting

The menu (**…**) on a view, in the chat and in the expanded view, copies and saves what it holds. It works in
read-only sessions and on view-only devices, and changes nothing in the view or the session.

| Kind of view | Copy image, Save as PNG | Save as SVG | Save as CSV | Copy source, Save as JSON |
| :--- | :--- | :--- | :--- | :--- |
| Chart | yes | yes | yes | yes |
| Table | yes | no | yes | yes |
| Flowchart and Mermaid diagram | yes | yes | no | yes |
| Custom canvas drawing, running in the Windows app | yes | no | no | yes |
| Other custom visuals | no | no | no | yes |
| Text, forms, statistics, timelines, file trees, diffs and checklists | no | no | no | yes |

Only drawings of data become SVG; a table is text and goes to CSV. A custom visual written as a web page can be longer
than its frame, so a picture would cut it. On the web a drawing cannot hand PiFrame a picture without opening its
sandbox further, so PiFrame does not ask for one. Timelines and the other text views have their definition only. A
chart with nothing to draw (no data, or every series hidden) offers no picture or CSV.

Where a view holds several charts, tables or diagrams, the entry ends in **…** and asks which one. **Copy image** is
not offered in the Linux app, or in a browser page that is not secure (plain HTTP from another device); **Save as PNG**
works there.

**Pictures** show the chart, table or diagram as PiFrame draws it in the current theme, without the menu or buttons:
a whole table with every page of rows, a whole diagram whatever you zoomed to. Your filter, sort, hidden series and
selection show in it. A picture has two pixels per point, and fewer if it would pass 8192 pixels on a side or 24
megapixels.

**CSV** holds the exact values, not rounded or translated, and the menu says which ones: **all rows** (or **all
values**), or **filtered**, **sorted**, **N selected rows** (those rows only, whatever the filter says), **selected
values** and **shown series** for a chart. The file is comma-separated UTF-8 that Excel reads; an Excel set to another
list separator, as in many European regions, needs **Data → From Text/CSV**. Text that a spreadsheet would run as a
formula (starting with `=`, `+`, `-`, `@`, a tab or a line break) gets a leading apostrophe; numbers are left alone.

**JSON** is the view's definition as saved, whatever you filtered. **Copy source** copies that too, or the program of a
custom visual. Neither holds anything about the session.

Saving opens a save dialog on the desktop, downloads in a browser, and opens the share sheet in the iPhone home-screen
app; if it asks for one more tap, press **Save file**. File names come from the view's title.

#### Saving a visual as HTML

A custom visual's menu also has **Save as HTML (runs a program)…**, set apart from the pictures and data above. The
file is not a picture: it holds the program the model wrote, its values, the libraries it names and the current theme,
and **the program runs when you open the file**, in your browser, outside PiFrame's sandbox. PiFrame says so before it
writes anything; **Cancel** writes nothing. Saving runs nothing, so it also works with custom scripts off, in a
read-only session and on a view-only device.

The file opens from disk without PiFrame or a network. Clicks, dragging, the wheel, keys, animation and resizing work;
the visual fills the window. What PiFrame did around it is gone: suggestions to Pi, theme changes and **Ask Pi to fix
it**. The file holds nothing about your session.

| | Canvas drawing | Web page (HTML or SVG) |
| :--- | :--- | :--- |
| Requests to web addresses (`fetch`, images, scripts, style sheets, fonts, frames, forms, popups) | blocked | blocked |
| Your storage, cookies, the page around it and the path of the file | out of reach | out of reach |
| WebRTC and connections a page prepares in advance (`preconnect`) | a canvas program has neither | **not blocked**: a browser has no setting for them |

So save a web page visual only if you trust it. These protections are your browser's, checked in Chrome and Firefox on
Windows; PiFrame's own isolation also limits memory and stops a runaway program, a file does not.

A canvas drawing needs a browser with `OffscreenCanvas` (Chrome, Edge, Firefox and, by their documentation, Safari 16.4
or later); in another the file says it cannot run. Safari itself was not tested. A canvas drawing that names Mermaid or
KaTeX cannot run on its own and PiFrame says so instead of saving it.

The libraries make the file larger: about 0.2 MB for Chart.js, 0.3 MB for D3, 0.6 MB for KaTeX, 0.75 MB for Three.js
and 4 MB for Mermaid, plus the program and its data. Their licence notices are inside.

A name typed without an extension gets `.html` (the same for the other formats); if a file of that name exists, the save
dialog asks first.

### Asking about an earlier view

Refer to a view in your own words, for example "what did the latency table say for checkout?". Pi can list the
views of the current branch and read one back, at any revision, with the values you sent from its form. It does not
see form edits you have not sent.

To keep requests small, PiFrame leaves a view's older definitions out of what Pi sends to the model once a new
complete one replaces them, from your next message on; Pi reads them back if needed. Your saved session keeps
everything. With a Claude model that thinks, the older definitions usually stay in the request, and Pi versions
before 0.87 always send everything.

### Referencing a view in your message

To ask about a view, open its menu (next to the expand button, inline or expanded) and choose **Reference view in
message**. A chip with the view's title and revision appears in this session's composer. Nothing is sent until you
send the message; select the chip to read exactly what will go with it, or remove it.

You can also reference only part of a view: tick table rows or files of a tree, tick hunks of a diff, select a point,
slice or range of a chart, or a node of a flowchart, then choose **Reference selection in message**. Timelines,
Mermaid diagrams and custom visuals can only be referenced whole. A whole view sends its name and revision, not its
content: Pi reads it back itself. A message carries at most four references, and one selection at most 8 KiB.

If Pi publishes a newer revision before you send, the chip says so. Choose whether to keep the revision you staged or
move to the newest one, which is offered only when it still holds everything you selected. PiFrame checks every
reference against the session before Pi gets it; a refused message stays in the composer with the reason.

The sent message lists what it referenced, with a way back to the view. References work with a prompt, a follow-up,
steering, attachments and `/visualize`, not with other slash commands. Read-only sessions, side conversations and
devices in view mode offer none.

### Who can do what with a view

Looking is always possible: tabs, sections, filters, sorting, selection, zoom and form fields stay local to your device
and send nothing. A read-only session is one open in a Pi terminal, or one PiFrame cannot tell about; a view-only
device is a paired device in view mode.

| | Session | Side conversation | Read-only session | View-only device |
| :--- | :--- | :--- | :--- | :--- |
| Explore, copy and export, open a referenced file | yes | yes | yes | yes |
| Expand, list of views, earlier revisions, jump to the answer | yes | no | yes | yes |
| Source and Preview, editing on this device | yes | no (copy the source) | yes | yes |
| Save a revision, send an edit to Pi | yes | no | no | no |
| Submit a form or a visual's suggestion | yes | no (no button) | no (shown, cannot be sent) | no (shown, cannot be sent) |
| Reference in a message | yes | no | no | no |
| Ask Pi to fix a failed visual | yes | no | no | no |
| Save a custom visual as HTML | yes | none are drawn | yes | yes |
| Custom visuals | yes | none are drawn | yes | yes |

Subagents and workflows draw no views: they have no rendering tools, and a definition one of them prints is only text.
The daemon refuses what the table leaves out even if a client sends it.

### Choosing when Pi draws views

**Settings → General → Generated visuals → Generation** is shared by all your devices and kept by the daemon.

- **Automatic** (default): Pi draws a view when it helps.
- **On request**: Pi is told to draw or update a view only when you explicitly ask, in your own words or with
  `/visualize`. This is guidance to the model: PiFrame cannot tell whether a message asked for a view, so the
  tools stay available and a model can still ignore the instruction.
- **Off**: enforced by PiFrame. Pi gets no tools to create or update views, and a call is refused. Pi can still
  read the views already in the conversation when you ask about one. Views you
  already have stay visible and usable, subject to this device's settings.

A change applies from the next message, in sessions that are already open too. Switching to **Off** during an
answer also refuses any view Pi tries to draw from then on; the other changes wait for the next message.

Type `/visualize`, then say what to show, for example `/visualize how a request reaches the database`. The
command becomes a chip, and `Enter` sends your request to Pi as a normal message. It works in **Automatic** and
**On request**. In **Off** PiFrame sends nothing and tells you where to change the mode.

#### When a view fails

**Automatic repair** is on by default and shared by all your devices. With it on, Pi gets a chance to fix a view
during the answer that made it, at most twice after the first failure:

- A view PiFrame refuses (malformed, too large, a broken change) is returned to Pi with the reason.
- A custom visual that Pi published in the answer still being written, and that fails on your screen (a script
  error, no sign of starting, a renderer that stops, a message PiFrame does not allow), is reported to Pi. Pi gets
  PiFrame's description of the failure and the visual's own error text, cut short and marked as untrusted. It does
  not appear in the conversation as a message of yours. This needs Pi 0.87 or later.

After that Pi is told to explain in words. A version that could not be published changes nothing: the one before it
stays. With the switch off, Pi is told not to try again; switching it off during an answer counts at once.

Nothing is repaired once the answer has ended or you stopped it, when you reopen or scroll back through a
conversation, from a side conversation, from a read-only session or from a paired device in view mode. A visual that
cannot run on a device, or that you or PiFrame stopped, has not failed.

A custom visual whose program failed also offers **Ask Pi to fix it**, whether or not automatic repair is on. It opens
PiFrame's confirmation with the exact message: PiFrame's request, what happened, and the visual's own error quoted.
Nothing is sent until you press **Send**, and the failed program is not started again. The button is not shown in a
read-only session, on a device in view mode, or once Pi has published a newer version. A view that Pi never managed to
publish has no button: ask Pi in your own words.

Under **This device** each device keeps its own choices:

- **Height in the answer**: **Full** (default), **Short**, **Medium** or **Tall**. A taller view scrolls inside
  its card. The expanded view is never limited.
- **Custom scripts**: off, and not available on any device yet. No preference turns it on.
- **Active custom views**: up to 3 visuals run at once, and only while they are on screen.

[Reduced motion](#reduced-motion) is a device setting too.

### Pinned messages

Pin a prompt or a final answer to find it again without scrolling.

- **Message menu**: right-click your prompt or the agent's final answer, or long-press it on a touch screen (which also selects the word you hold), for *Copy* (only while text is selected), *Copy message* and *Pin message*. On a pinned message the last item is *Unpin message*. Text between steps and the steps themselves keep the plain text-selection menu.
- **When you can pin**: once the turn has ended. While a turn runs its messages offer only the copy items.
- **Pin icon**: a pinned message shows a small pin after *You* or after the agent's label. The icon only marks the message; pin and unpin from the menu.
- **Pin rail**: in windows 900 px and wider, a long conversation shows a short column of ticks at the left edge of the chat: a faint one for each of your prompts and a coloured, thicker one for each pinned message, in conversation order, including messages not loaded yet. When a conversation has more prompts than fit, neighbouring ticks share one. The column stays still while you scroll; the ticks of the messages on screen are longer and brighter. Moving the pointer over the column magnifies the ticks near it. Rest on a tick for a preview to its right with the message's role, time and opening words, and a pin button that pins or unpins the message without leaving your place; you can move the pointer into the preview, and moving to another tick switches it at once. Click a tick or the preview, or Tab to a tick and press Enter, to jump straight to the message: PiFrame loads older messages if needed and outlines the message briefly. If you click another tick while a jump is still loading, the newer one wins. On a focused tick, the context-menu key (or Shift+F10) offers *Pin message* or *Unpin message*.
- **Scrollbar**: the thin scrollbar at the right edge of the chat shows where you are in the loaded conversation and is independent of the pin rail. It widens under the pointer. Drag it to move through the conversation; dragging to the very top loads older messages. Click above or below it to move a page. When older messages load or long replies are first measured, the scrollbar eases into its new place instead of jumping, and it never moves against the direction you scroll.
- **Pin button on narrow screens**: below 900 px, on a phone or a narrow window, there is no pin rail. When the conversation has a pinned message on its current branch, a pin button appears at the end of the chat header, after the agent status. Tap it for a list of the pinned messages in conversation order, each with its role, time and opening words; choose one to jump to it, as from the rail. The button is hidden while nothing is pinned.
- **Where pins live**: pins are kept by the daemon, so they survive a restart and every window and paired device shows the same ones. Deleting a session deletes its pins.
- **Remote access**: a device in view mode sees the pins but its menu has no *Pin message* or *Unpin message*. Switching the device to control mode in Settings brings them back without reconnecting.

---

### Chat search

Find text anywhere in the session, loaded or not: press `Ctrl+F` (`Cmd+F` on macOS) to open it. Without a keyboard, use the search button in the chat header, or choose **Find in chat** in the command palette (`Ctrl+K`); both open the same bar.

- **Where `Ctrl+F` goes**: it opens chat search when you are working in the chat pane. That holds when the keyboard focus is in the chat, when your last click was on the transcript (even on text that takes no focus), when the pointer rests over the chat, and in the single-pane layout whenever the chat is the pane on screen. The repository editor, the integrated terminal and the browser pane keep their own `Ctrl+F` while the focus is in them, and chat search does not open there.
- **Selection seeds the query**: with one line of text selected in a final answer, `Ctrl+F` starts the query with that text. A selection that spans several lines leaves the query as it is.
- **The chat search bar**: a small bar at the top right of the chat opens with its field focused, and an open bar takes the next `Ctrl+F` back to its field. Type to search; the search runs a moment after you stop typing. The count reads *N of M*, or *No matches*. While older history is not searched yet it reads *N of M+*: *N* is the position of the current match among the *M* found so far, and more may follow.
- **What is searched**: your prompts (steers and follow-ups included; a command shows its name and what you typed after it) and the agent's final answers, including one that is still being written. Search also includes generated view titles and text alternatives. The steps the agent takes, its intermediate messages, task notifications and the side conversation are not searched. Matching ignores upper and lower case.
- **Moving between matches**: `Enter` or the down arrow button goes to the next match, `Shift+Enter` or the up arrow button to the previous one; both wrap around. The first match is the nearest one above the bottom of the chat, so you look at older messages from where you are.
- **Older history**: the search reaches the whole session. A query with no match among the messages you have loaded searches older messages on its own, page by page, until a match turns up or the history runs out; then the view moves to that match. Going past the oldest match you have loaded does the same. If none turns up, the current match stays where it is.
- **Streaming**: while the agent writes, a match that appears in its answer raises the count, but the view stays where it is and the current match does not change.
- **Closing**: `Esc` or the close button closes the bar. `Esc` closes the bar first, so it does not stop a running agent while the bar is open. Switching to another session closes the bar and clears its search.

## 3. Keyboard shortcuts and title bar

On macOS `Cmd` replaces `Ctrl` unless noted. Shell shortcuts (rows marked "Shell") apply when no text field, composer, editor or terminal handles them first.

| Shortcut | Action | Where |
|---|---|---|
| `Ctrl+N` / `Cmd+N` | New session (opens the folder picker) | Shell |
| `Ctrl+,` / `Cmd+,` | Open Settings | Shell |
| `Ctrl+B` / `Cmd+B` | Show or hide the sessions sidebar; in a narrower window, open or close the sessions drawer; below 900 px, move between the sessions list page and the chat | Shell |
| `Ctrl+Tab` | Go back to the previously active session (if it still exists) | Shell |
| `F6` / `Shift+F6` | Move focus to the next or previous pane (title bar, sessions, repository, chat, companion pane) | Shell |
| `Ctrl+1` … `Ctrl+4` / `Cmd+1` … `Cmd+4` | Move focus to sessions, repository, chat (composer) and the companion pane | Shell |
| `Ctrl+K` / `Cmd+K` | Open the Command Palette | Shell |
| `Ctrl+F` / `Cmd+F` | Find in the chat when you are working in the chat pane (see [Chat search](#chat-search) for where it goes) | Shell |
| `Ctrl+Shift+B` / `Cmd+Shift+B` | Open or close the session's side conversation | Shell |
| `←` / `→` with focus on a divider | Move the divider by 20 px (sessions sidebar and dividers between panes); dividers take focus with `Tab` | Dividers |
| `Ctrl+F` / `Cmd+F` | Search in the file open in the repository editor | Editor (Repository pane) |
| `Ctrl+G` / `Cmd+G` | Open *Go to line* | Editor (Repository pane) |
| `Ctrl+S` / `Cmd+S` | Save the open file | Editor (Repository pane) |
| `Enter` / `Ctrl+Enter` / `Cmd+Enter` | Send the message; depends on **Send with Enter** (see above) | Composer |
| `Shift+Enter` | New line in the composer (with **Send with Enter** on) | Composer |
| `Tab` / `Enter` | Accept the selected slash command or mentioned file | Composer |
| `↑` / `↓` | Move through slash commands, mentioned files and suggestions | Composer, file picker, Command Palette, branch picker |
| `Enter` | Confirm in the Command Palette, the branch picker and session rename | Palette, branch picker, session rename |
| `Shift+F10` / Menu key | Open the context menu of the focused row (or the cursor row) in the sessions list, the Git list and the file tree | Sessions, Git, Repository |
| `F2` / `Enter` on the session title | Rename the session (like double-clicking the title) | Session header |
| `F2` on the selected session row | Rename the session under the list cursor (not for folders) | Sessions |
| `Enter` on a session or folder row | Open the session, or expand or collapse the folder | Sessions |
| `Enter` on an unsent message | Put its text and attachments back in the composer (like double-clicking) | Chat |
| `Esc` | Close the topmost layer, in this order: menu, dialog, drawer (sessions or context), diff in the pane, Review mode, Settings. It stops the agent only when no layer is open and the composer has focus during a run | Shell (uniform) |
| `Tab` / `Shift+Tab` | Focus order: title bar, sessions, repository, chat, composer, companion pane; top to bottom inside each pane | Shell |
| `←` / `→` | On the companion pane tabs (Files, Review Changes, Chat): select the previous or next tab; `Enter` or `Space` selects the focused tab | Companion pane |
| `Enter` / `Ctrl+Enter` / `Cmd+Enter` | Send in the side conversation (according to **Send with Enter**) | Side tab |
| `Ctrl+C`, `Ctrl+L`, `Ctrl+V` | Interrupt, clear the screen, paste in the terminal | Integrated terminal |
| Arrows, `Tab`, `Enter`, `Backspace` | Sent to the integrated terminal's shell | Integrated terminal |

**Conflicts.** The composer and text fields handle `Tab` and `Enter` before the shell, so `Ctrl+Tab` is not used while the slash command menu is open. The integrated terminal handles `Ctrl+C`, `Ctrl+L`, `Ctrl+V` and `Tab` first, so they stay with the terminal. `Ctrl+Shift+B` opens the side conversation, not the sessions sidebar, which stays on `Ctrl+B`.

### Anchored action menus

Action buttons such as **Attach** in the composer, the layout button, and the session actions button open a menu
next to the button. Press **↑** or **↓** to move through available actions and **Enter** to choose. Press **Escape**
or click outside the menu to close it. When space is tight, scroll the menu to reach more actions.

### Title bar

The title bar has two groups separated by a thin vertical line:

- **View**: the menu to show or hide panes (from 900 px, with a session open) and the light/dark theme switch.
- **Workspace**: the **Session** button (model, context and branches of the session) and **Settings** (`Ctrl+,` / `Cmd+,`). From 1100 px the Session button shows its label; below that width it is an icon with a tooltip.

The daemon connection state sits on the left next to the brand mark. From 920 px it shows the dot and the label (*Local Pi* or *Not connected*); below 920 px only the dot remains, with a tooltip and a screen-reader description. A click opens **Settings → Diagnostics**.

### Pane animations and notifications

**Panes.** Showing, hiding or collapsing a pane (from the title bar **View** menu, or with the shortcut) animates its width. Text in the other columns does not rewrap during the animation: the layout is stable and the incoming pane fades into place. With **Reduce animations** (see [Reduced motion](#reduced-motion)) or the system preference on, the layout changes at once and the incoming pane only fades, without movement.

**Notifications (snackbars).**
- Success messages appear at the bottom right and close by themselves after 4 seconds. A click on the card closes them at once.
- Error messages stay visible until you close them with the ✕ (they are also announced to screen readers).
- With **Reduce animations** on, the notification does not slide: it fades in.

---

## 4. Agents pane: subagents, workflows and tasks

When the main agent starts subagents (`Agent`) or workflows (`SubagentWorkflow` from `@tintinweb/pi-subagents`), the **Agents** pane opens to the right of the chat pane. When the pane opens, also when you enter a session where it was already open or with agents at work, the Git Changes or browser pane is minimized; during a review it stays visible. When closed, the pane remains a vertical strip with the number of active agents; a click reopens it. The pane does not appear below 900 px of width.

The pane shows agents as a tree starting from the **Main session**:

- **Workflows**: name, state, duration, a bar with one segment per agent (green finished, colored working, red error) and the phases declared in `meta`. The workflow's child sessions, that is the subagents started while the workflow was active, hang below it. The script path is not shown. Expanded, it shows the description and the final result.
- **Agents**: task (for workflow agents, the first line of the prompt that they do not share with the others, for example `TASK: …`), type, model, cost (or `N/A`) on one line with the duration at its right, and current activity: the tool in use with its main argument while it works, the last line of the answer when it has finished. Active branches have an animated ring and a spark running along the connector. Expanded, an agent shows its run the way the chat shows a turn: its answers as text and its tool calls and thinking in collapsible step groups, each step expandable as in the chat. The box keeps a fixed height, follows the newest step while you are at its end, and refreshes every two seconds while the agent runs. An agent whose child session PiFrame cannot find shows its plain output instead. `Agent` subagents also accept a steer and an interrupt.

The state comes from the subagent package itself: PiFrame's extension in the Pi worker reports the subagents' live status, so the pane matches `/agents`. Activity and output are read from the child sessions' session files (`~/.pi/agent/sessions`). For a read-only session (for example, one open in a Pi terminal), the pane falls back to those files: a child session with no activity for 10 minutes is considered finished. This needs an up-to-date daemon: with an older daemon the pane shows only name and state.

**Completed subagents** is a group below the running agents that holds every finished subagent and every finished workflow with its child subagents. It is collapsed unless you open it, whether or not anything is still running, so when all work is done the tab shows the Main session and one collapsed row. Its header counts the finished subagents, including those inside workflows: *Completed subagents (6)*, or *Completed subagents (6 · 1 failed)* with the failed count in red when any ended in an error; stopped subagents are not counted as failed. Press Enter or Space on the header to open or collapse it. An entry you expanded to read stays where it is: one you open inside the group stays in the group, and one you opened while it was running stays above the group after it finishes, until you collapse it. The group closes again when the agent starts new work in that session. Running and stuck subagents are never inside the group.

**Stop** on an agent stops it through the subagent package's own stop, the same as `/agents`, and the pane says so if it could not. The main agent also has a `stop_subagent` tool, so you can ask it to stop a subagent. A running subagent whose session has not moved for 10 minutes shows *No activity for N min, it may be stuck*: usually a tool call that does not return; stop it, or steer it. PiFrame does not stop an idle Pi worker while one of its subagents is still running.

### Tasks tab

The agent's task list (todos) lives in the same pane, as a **Tasks** tab next to **Agents** and **Side**. The tab shows how many tasks are done (`Tasks (3/5)`). The pane's header lists its tabs and, on the right, one **>** button that hides the whole pane, whichever tab is showing; the tabs have no close buttons of their own. When the agent adds tasks, the pane opens on the Tasks tab, unless a side conversation is open there; once you hide the pane, new tasks no longer reopen it in that session. In the tab you can tick tasks, expand one to read its description, and add your own with **+**. When the pane is hidden, its strip reopens the last tab you used. An unsent message in the Side tab is kept when you hide the pane or switch tab.

Drag the thin line between the chat pane and the Agents pane to make the pane wider or narrower.

In the `/agents` menu, **Workflows (N)** opens this pane instead of the Pi terminal view, which is not available over RPC. In the Sessions sidebar, a session stays marked as running until its subagents or workflows finish.

---

## 5. Side conversations

A side conversation is a short-lived, read-only exchange about the current session, for questions you do not want in the main conversation ("Explain this function", "Review the tests", "Which constraints came up?"). The assistant answers from a snapshot of the session and can read the workspace files.

- **Opening it**: type `/btw [question]` or `/side [question]` in the composer (the composer handles them itself; they are never sent to the main agent and appear in the slash menu as *"Read-only side conversation"*), press `Ctrl+Shift+B` (`Cmd+Shift+B` on macOS), or pick *Side conversation* in the Command Palette (`Ctrl+K` / `Cmd+K`). Opening it splits the chat area, with the same animation rule as panes.
- **The Side tab**: side conversations live in the Side tab of the Agents pane, to the right of the chat pane, resizable by dragging (240–700 px). Every side conversation started in the session is kept and can be browsed through a row of pills, with an active, closed or error indicator, and deleted on request. A `+` button in the header starts a new one at any time.
- **Header and transcript**: the header has a `Side · read-only` badge, the active model chip, the count and the note *"Not part of the main conversation"*. A mini transcript shows the answers with the same rich content, thinking blocks and tool cards as the chat pane, and a mini composer takes follow-up questions, honoring **Send with Enter**.
- **Actions**: **Stop** interrupts the running answer and **Close** ends the side conversation; Esc or X closes the pane, asking for confirmation only if the mini composer holds a draft. **Insert into composer** on an answer appends its text to the main composer draft, only on an explicit click. When a side conversation ends (idle, parent session closed, error or closed by you), a notice says why.

What a side conversation can and cannot do:

- **It never changes the session.** The session file in `~/.pi/agent/sessions/` stays byte-for-byte identical, and no side conversation event reaches the session's journal. Its events are kept only in memory for the daemon's lifetime, so a client can reconnect; nothing is written to disk.
- **Read-only tools.** Its Pi worker runs with only `read`, `grep`, `find`, `ls` and PiFrame's three tools that draw a view (`ui_render`, `ui_update`, `ui_examples`), without MCP servers, skills or any other extension; tools that write or run commands (`bash`, `edit`, `write`) are not available. A worker that reports another tool is stopped.
- **Views.** A side conversation can answer with a view made of PiFrame's own components: tabs, tables, charts, diagrams and local form fields, with copy and export from its menu. It has no submit button, cannot be expanded and draws no custom visual. **Settings → General → Generated visuals → Generation** applies to it. The view is kept in memory only and is gone, replaced by a line naming it, once the side conversation is closed, expires, or the daemon restarts. It is no part of the main session's chat, list of views, search, pins or forks, even under the same ID as a view there.
- **Snapshot.** The session is copied to a temporary folder under `~/.piframe/runtime/side/`, readable only by you, capped at about 120,000 characters (the most recent exchanges are kept, with a notice when the cap is reached), and deleted when the side conversation closes or the daemon stops.
- **Limits.** One active side conversation per session (opening again returns the existing one), at most 4 at the same time on the computer, and an idle timeout after 10 minutes. It ends at once when its session closes.
- **Remote access**: opening and prompting need control mode; a device in view mode can still stop and close it.

---

## 6. Models and context limits

Open the **Session** button in the title bar → **Context size**, and choose a tier or **Custom**. For GPT-6 Luna the options are `Custom`, `272k (base tier)` and `1M (max / extended tier)`, unless the provider catalog declares different thresholds. Only Custom shows the maximum-window slider: **100,000–1,000,000 tokens**, in steps of **50,000**. The maximum is always reduced to the model's capacity and to the available grid; below 100k Custom is not available. Provider tiers keep their exact value, even when they are not multiples of 50k.

The context chip in the chat pane opens the same picker, with tiers and Custom kept in sync with the Session panel. If the catalog was not available yet at first launch, the click reloads it; an error is shown, not ignored. The sliders show the value while dragging and apply it on release.

The **Compaction margin (%)** slider goes from **0.5% to 25%**, in steps of **0.5%**. It is the share to keep free, not the share to fill:
- 200,000 tokens, default margin 2.5% → threshold 195,000 tokens.
- 1,000,000 tokens, margin 5% → threshold 950,000 tokens.

PiFrame applies the threshold to Pi, including between tool continuations; at the end of a turn it starts compaction if the threshold was reached. Automatic compaction that is disabled in Pi stays disabled. Wait for the turn to finish before changing these values. The context limit and margin are saved per session in `~/.piframe/context/`, restored when the session reopens and copied into duplicates. When you switch to a smaller model, the limit is reduced to its maximum.

The control uses an internal extension loaded only in PiFrame's Pi workers; it does not install `max-context` and does not change settings or credentials in `~/.pi/`. It needs Pi's `getSettings` extension API, verified with **Pi 1.4.0**. If your version does not support it, the app reports that the limit was not applied: update Pi and restart the Pi worker.

Like [max-context](https://github.com/indie-arch/max-context), it is a preventive check based on token use and estimates, not an accounting guarantee on cost. A single input, tool output or answer can exceed the margin before the next check, and the summary request uses tokens too. Use a wider margin for tools with large outputs. Very low limits may not fit the system prompt, the tools and the recent messages Pi keeps.

The GitHub Copilot picker checks the authenticated catalog and the organization's policies before applying any local `enabledModels` filters. It does not enable models or change GitHub policies. If the check fails, unverified Copilot models stay hidden and a notice appears; other providers stay available. A successful check is cached briefly: a policy change can take up to a minute to show.

---

## 7. Subagent settings (Settings → Agents)

The **Agents** tab in Settings shows and configures the subagents Pi can start:

- **Discovery**: it detects installed subagent packages (`pi-subagents` by nicobailon and `@tintinweb/pi-subagents`), built-in agents, user agents in `~/.pi/agent/agents/` and project agents in `.pi/agents/`. For each agent it works out the effective model and thinking level, where each comes from (`override`, `frontmatter`, `default` or `none`) and whether the model is available with your credentials.
- **Header and packages**: the detected packages with their version. If no package is installed, a banner explains how to install one from the CLI (`pi install pi-subagents`) or from the Packages tab. Configuration warnings from the daemon are highlighted. A note reminds you that changes apply globally to Pi (from the terminal too) and to new sessions and subagent runs.
- **Defaults for new sessions**: the default model for new sessions (the dropdown lists only available models, with a warning when credentials are missing) and the thinking level (limited to `off` if the model does not support reasoning). A *Reset* button removes the default.
- **Subagent defaults**: global subagent defaults (model and thinking for `pi-subagents`, or the fallback agent for `@tintinweb/pi-subagents`), with reset buttons and warnings for unavailable models.
- **Agent list**: every discovered agent, with a source badge (`builtin`, `user`, `project`, `package`), description, effective model with an origin badge, effective thinking and a context-limit picker (for example `272k`, `1.05M (full)`) when the model has more than one tier (otherwise `n/a` with the tooltip *Model has a single context tier*). Agents that cannot be edited (for example external CLI runners, project or tintinweb agents) are disabled, with a tooltip giving the reason. Every field has a *Reset* button that clears the override.
- **Save bar**: *Save changes* (enabled only when there are unsaved changes), *Cancel* to discard local changes, inline per-field validation errors and a success notice. Paired devices see the tab read-only, with a notice.

Where PiFrame writes your changes:

- With `pi-subagents` (nicobailon), Model and Thinking overrides go to `subagents.agentOverrides.<name>` in `~/.pi/agent/settings.json`. PiFrame takes a lock compatible with Pi's own, makes a `settings.json.piframe-backup` copy and writes atomically; a `settings.json` that is not valid JSON is never overwritten.
- `@tintinweb/pi-subagents` reads a subagent's model and thinking only from the agent file's frontmatter, so with tintinweb installed PiFrame rewrites the `model:` / `thinking:` line of user agents in `~/.pi/agent/agents/*.md`. Every other byte of the file stays as it was, a `<file>.piframe-backup` copy is made before each write, and the replaced line is recorded in `~/.piframe/subagent-frontmatter-originals.json`, so *Reset* puts the original line back (or removes the line if the field was absent). Package and project agents stay read-only. tintinweb has no per-agent context limit, so the Context control shows `n/a` with that reason.
- **Per-agent context limits**: the daemon generates a small extension in `~/.piframe/runtime/subagent-context-limit.mjs`, which Pi loads only for that subagent, so the main session and the installed packages are untouched. Before removing PiFrame, reset these limits (see [Uninstallation](install.md#6-uninstallation)).

---

## 8. Repository pane and file editor

Opening a file from the **Repository** pane opens the code editor, in a monospace font (Source Code Pro, 13/20 px) for every file type, Markdown included in source mode.

- **Line numbers**: the left column (44 px, in a muted tone) shows a number for every logical line, aligned also when lines wrap. The cursor line has a highlighted number and background.
- **Wrapping**: off for code, on for Markdown and plain text. The *wrap* button in the editor bar changes the choice for the open file.
- **Markdown**: the preview/source button switches between the formatted view and the source text.
- **Go to line**: `Ctrl+G` (`Cmd+G` on macOS) opens *Go to line*; type the number and press Enter.
- **Saving**: `Ctrl+S` (`Cmd+S` on macOS) saves the file. A file with unsaved changes shows a `●` next to its name and a filled *Save* button; with a clean file *Save* is a text button.
- **Unsaved changes**: closing the editor or switching session with unsaved changes asks *Save*, *Don't save* or *Cancel*.
- **Add selection to chat**: selecting text and opening the context menu (right-click) shows *Add to chat (file:L10–L24)*. The reference uses the real line range and the full file path in the composer.
- **Folder menu**: right-click a folder in the Repository pane for *New session here*, *Add folder to chat* (inserts `@folder` in the composer) and *Copy path*. File rows also show an *Add to chat* button on hover or focus.

The `Ctrl/Cmd+G` and `Ctrl/Cmd+S` shortcuts work when the cursor is in the editor.

---

## 9. Git Changes pane

- **Always up to date**: the pane updates on its own when files in the repository change, whoever changes them: the agent, your editor, a terminal or another Git client. On Windows and macOS changes appear within about half a second; on Linux and for WSL repositories, within about 2 seconds. The Refresh button is still there for an immediate re-read.
- **Branch picker**: the current branch is a chip at the top of the Git Changes pane (with an icon and the commit SHA on a detached HEAD). Clicking it opens a picker with search, keyboard navigation (arrows, Enter, Esc), every local branch with its upstream state (↑n ↓m) and the date of its last commit.
- **Branches in another worktree**: Git checks a branch out in only one folder at a time. A branch that another worktree of the repository has checked out (for example one an agent made with `git worktree add`) shows that folder under its name. Choosing it opens a dialog instead of a Git error: **Open in new session** starts a session in that folder; **Repair worktree** appears when the folder exists but Git cannot follow its links (for example links that Git for Windows wrote for a WSL repository) and fixes them with `git worktree repair`, leaving the files as they are; **Remove and switch** appears when the folder no longer exists and removes the leftover record, then switches. To see the changes in that folder without leaving the session, show it with the worktree picker (below).
- **Showing another worktree**: when the repository has other worktrees, a worktree button sits at the end of the folder path at the top of the Git Changes and Files panes. It lists the session folder and every worktree with its branch. Repeated folder names include the parent folder. Hover over a row to see its full path. A worktree whose links are broken or whose folder is gone is listed but cannot be chosen. Choosing a worktree switches both panes to it: the list, diffs, staging, commits, branch switching, Fetch / Pull / Push / Sync and file edits then act on that folder, a **Worktree** tag starts the path row, and the back button returns to the session folder. The terminal and the agent stay in the session folder. You cannot switch while a file in the Files pane has unsaved edits. PiFrame remembers the choice until it closes; if the worktree disappears, both panes go back to the session folder.
- **Agent working in another worktree**: when the agent writes or edits a file inside another worktree of the repository, Git Changes shows "Agent is working in <folder>" above the list, with **Show** and a close button. Show switches both panes to that worktree; PiFrame never switches by itself. With several such worktrees the notice names the one written to most recently, and the worktree picker marks every worktree the agent wrote to. A worktree the agent only reads, or enters with `cd` in a shell command, is not detected; you can still pick it.
- **Switching with uncommitted changes**: switching is refused while the workspace has changes, and a dialog shows how many files are changed or untracked. You can cancel, or stash the changes first: PiFrame stashes them as `piframe: before switching to <name> (<time>)` and puts them back if the switch fails. Switching is not available for read-only sessions or while the agent is working.
- **Fetch / Pull / Push / Sync**: at the bottom of the pane, four buttons run `git fetch --all --prune`, a fast-forward-only pull (a diverged history is refused, never merged silently), a push (a branch without upstream is published to `origin` with `--set-upstream`) and sync (pull, then push). Like every repository write, they are disabled for read-only sessions or while the agent works. PiFrame never opens credential prompts in a terminal, and Git errors appear in a notification.
- **Incoming and outgoing commits**: beside the Sync button, `↓1 ↑0` counts the commits waiting on the upstream to pull (↓) and the local commits not yet pushed (↑), so you can see whether a commit has been pushed. Hover for the full wording. The counts compare with the remote branch as of the last fetch, so run Fetch to see new incoming commits. The counter is hidden when the branch has no upstream or its upstream was deleted.
- **Diff in the pane**: selecting a file replaces the list with its diff, and the chat stays visible above. The header shows "← Changes", the file name, the position (for example 2/5), previous and next file buttons, Stage or Unstage, Discard… and "Open in window", which shows the diff in a wider window. Keyboard: Enter opens the file under the cursor in the list; Alt+↓ and Alt+↑ move to the next or previous file, without animation; Esc or Alt+← go back to the list. Below 900 px the diff fills the whole pane.
- **Inline commit**: you write the commit message directly in the pane, above Fetch, Pull, Push and Sync. The subject is one line with a counter that references 72 characters; past that limit the counter switches to the warning color, but the commit is still allowed. The description is optional and opens with "Add description". The Commit button stays disabled while the subject is empty. Ctrl+Enter (Cmd+Enter on macOS) commits from the fields. In the compact layout (below 900 px) the Commit button takes the full width, below the four Fetch, Pull, Push and Sync buttons. After the commit, a notice shows the short hash of the new commit; if the commit fails, the error appears in the form and the message is kept.
- **Actions on Git rows**: stage, unstage and discard appear on hover or when the row has keyboard focus. Where there is no pointer (compact layout below 900 px, iOS, Android and the web on mobile devices) they are always visible.

---

## 10. Integrated terminal

The integrated terminal runs PowerShell, bash, zsh or WSL. Its processes use pipes, not a pseudo-console; PiFrame converts every lone line feed to a carriage return plus line feed before drawing the output, including stderr, so the output of tools such as `git branch` or `git log --oneline` stays aligned.

---

## 11. Settings

### Navigation

In windows at least 900 px wide, **Settings** shows a navigation column on the left with three groups: **General** (Appearance, Terminal, Updates, Generated visuals), **Pi** (Pi CLI, Packages, Agents) and **System** (Daemon, Diagnostics, Remote access; privacy is under Diagnostics). In narrower windows the navigation becomes a scrollable row of tabs. The ↑/↓ arrows move the selection between sections, Esc closes Settings, and the header shows the state of the active session (for example *Running*) even while you are in Settings.

- **Appearance → Theme**: a single control with three choices, **System**, **Light** and **Dark**. With *System*, both the *Default dark theme* and *Default light theme* pickers appear; with *Light* or *Dark*, only the picker for that mode appears. PiFrame ships with **PiFrame Dark**, **PiFrame Light**, **Catppuccin Mocha**, **Catppuccin Latte**, **Nord Dark**, **Solar Light**, **Rosé Pine**, **Rosé Pine Moon**, **Rosé Pine Dawn**, and **VS Code Dark Modern** out of the box, and also loads any **User themes** from `~/.piframe/themes/*.json`.
- **Diagnostics**: also holds the privacy text and the zero-telemetry note.
- **Terminal**: the list of native terminal apps is disabled until you choose *Native OS terminal*.
- **Daemon → Restart daemon**: the text under the button says that *running sessions will reconnect*. If an agent is running, PiFrame asks for confirmation before restarting.
- **Pi CLI**: the recommended command (`pi update`) is marked *Recommended*; every *Run* button is outlined. In wide windows the command output is in a column on the right; in narrow windows, starting a command scrolls the output into view. On desktop, when a Pi update is available, a scrollable **Pi release notes** card appears below the command output showing the version transition, release notes for newer versions (newest first, up to 10 releases), and a link to the upstream GitHub releases page; if notes cannot be loaded, the card offers a **Retry** button and the releases link, and it disappears automatically once `pi update` brings Pi up to date.

### Packages: updating Pi packages

In **Settings → Packages**, the update buttons are enabled only after PiFrame has verified that a newer installable version exists. **Update all** is enabled when at least one package meets that condition, and it updates, one after another, only the packages with updates available, using the Pi package manager. Packages that are already current, pinned versions, incompatible updates and unverified versions are left out. After you confirm, progress is shown; the update, remove and pin buttons stay disabled until it finishes. If one package fails to update, PiFrame continues with the others and shows a summary with the errors of the failed packages. The installed packages appear as soon as the page opens; the update check, which asks npm about each package, runs after that, and the buttons stay disabled until it finishes. If the check fails, the list stays and the error is shown above it. The list is reloaded at the end of an update: the buttons are disabled again when no updates remain. Restart Pi to load the updated code. Project packages are not changed.

The summary separates updates that were actually installed from packages that were already current and from pinned versions. For npm packages the daemon compares the version on disk with the version the configured source expects: without a version it uses `latest`; with a range or a tag it keeps that constraint. A command that exits with code zero but leaves an older version is reported as an error. Update, remove and pin also re-check the update notice. On Windows the official standalone runtime in `%LOCALAPPDATA%\pi-node\current` is recognized too.

Before offering a newer npm version, PiFrame checks that it can be installed, including its required dependencies, with a dry run that runs no scripts. Versions not supported by the operating system do not trigger the update notice; the reason stays visible on the Packages page. The install, update and remove commands in the **Pi CLI** tab also re-check the list and the notice when they finish.

### Interface language

In **Settings → Appearance → Application Language** you can choose English or Italian. The choice applies to the whole interface: title bar, Sessions sidebar, Repository pane, chat pane and step groups, composer, Session panel and context picker, Git Changes pane, change review, integrated browser, terminal, Agents pane, side conversations, Settings, update and error messages, and desktop notifications. The daemon's own messages (for example the remote pairing page and "Read-only session.") are in English.

**Default language**: English.

- **New install** (no PiFrame settings file in `~/.piframe` yet): the app starts in English. Other files you keep in that folder do not count.
- **Existing install with no language choice** (a settings file saved by an earlier PiFrame, such as `theme_settings.json` or `window_state.json`, but no language picked): the app keeps Italian, the old default, so an update does not change your language.
- **Explicit choice**: the language you pick in Settings always wins.

The language is decided once, on the first launch of this version, and saved, so the rule above does not change later.

- **Desktop app**: the choice is saved in `~/.piframe/language_settings.json`.
- **Web and phone (remote access)**: the web client cannot read `~/.piframe`, so it saves the choice in the browser's `localStorage`. If you have never picked a language on that browser, the web client follows the browser's language when it is Italian or English, and starts in English for any other language.

### Technical stats

**Settings → Appearance → Technical stats** shows real-time system metrics in the title bar (off by default):
- **Off (default)**: the title bar shows no hardware metrics or frame counters, and PiFrame does not ask the daemon for them.
- **On**: a compact monospace box in the title bar shows, for example, `CPU 12.3% · RAM 48% · DISK 62% · GPU n/a · 60 FPS`. Hovering it shows a tooltip with exact RAM use (used / total and percentage), disk space on your main volume, GPU use with VRAM and the detection source, and the rendering frame rate.
- **Warning thresholds**: when a resource goes above 85% use, its percentage takes the active theme's warning color.
- **Unavailable or stale data (`n/a`)**: if a sensor or metric is not available, or no sample arrives from the daemon for more than 5 seconds (or the connection drops), the value is shown as `n/a`; PiFrame never makes up data.
- **FPS counter**: measured from the app's own rendering. When the app is idle, nothing is redrawn and the counter reports a low value or zero frames in the last second. The display refreshes at most once a second.
- **On the web**: the system metrics (CPU, RAM, disk, GPU) stay hidden; only the FPS segment is shown.
- **GPU support**: NVIDIA everywhere through `nvidia-smi`; Windows GPU engines through `typeperf` (only with an English system locale, otherwise `n/a`); AMD on Linux through `sysfs`; Apple Silicon through `ioreg`; anything else shows `n/a`.
- **Local only**: metrics are sampled on your computer and sent only from the daemon to the app over PCP (the PiFrame Communication Protocol); nothing is stored or sent out. The preference is saved in `~/.piframe/nerd_stats_settings.json`.

### Reduced motion

**Settings → Appearance → Reduced motion → Reduce animations.**

- With the switch on, PiFrame stops moving elements: panes and rows appear with a fade, decorative loops (the composer's active ring, the dot of running sessions, the subagent animation) become static, and expand animations are short fades.
- The preference is saved in `~/.piframe/reduced_motion_settings.json` (on the web and phone, in the browser) and applies to every session on that device.
- The operating-system setting that asks to *reduce or remove animations* (macOS: Reduce motion; Windows: Animation effects off) is honored too. Either one turns reduced motion on.
- Circular working indicators become a static sync icon of the same size, so nothing spins on screen. Indeterminate progress bars in **Settings → Packages** and **Updates** become a full, still bar; a bar with a known percentage keeps showing it.
- [Custom visuals](#custom-visuals) that would move on their own start paused.

Normal motion: while the agent works, the composer ring runs around the border in a loop (3.6 s per lap) and stops when the work ends. Panes, rows and intermediate steps use short durations (120–240 ms).

### Startup animation

**Settings → Appearance → Startup animation.**

- The first time PiFrame opens, you see a startup animation of about 1.4 seconds, with audio. Later launches show the app at once with a short fade (620 ms).
- With the switch on, the animation with audio plays again on every launch.
- The preference is saved in `~/.piframe/startup_animation_settings.json`. The first-run flag is in `~/.piframe/app_first_run.json`.
- With **Reduce animations** on, the animation does not play.

---

## 12. Taskbar and dock indicators

While an agent is working in any session:
- **Windows**: the taskbar button shows an animated progress marquee while an agent is working, and a solid progress indicator when the agent finishes its answer while PiFrame is not focused.
- **macOS**: the dock tile shows a progress indicator and a `⋯` badge while the agent is working, and an unread dot (`•`) when an answer finishes while the app is in the background.
- **Linux and the window title**: the window title shows `● PiFrame` while an agent works and `• PiFrame` when an answer is unread.
- Focusing or opening PiFrame clears the unread indicator and the dock badge.

---

## 13. Release notes after an update

The first time you open PiFrame after an update, a dialog shows what changed in the new release:
- Only new features and bug fixes are listed, without internal changes; each entry shows the area it affects (for example `settings`, `chat`, `git`, `workspace`).
- The last version seen is saved in `~/.piframe/changelog_state.json`, so the dialog appears once per release and never on a new install.
- You can read the notes of the current release at any time in **Settings → Updates → Release notes**.

---

## 14. PiFrame on your phone (remote access)

With remote access turned on, the web app opened from a paired device works like this:

- **Startup checks**: before downloading the app, the browser checks the device credential. If the phone is no longer paired it shows "Pair the device again"; if the computer cannot be reached (PiFrame closed, Tailscale off on the phone) it shows a message and retries every 5 seconds. If the app does not start within 30 seconds, it offers *Reload*.
- **Pairing lasts**: the device cookie expires after 30 days and is renewed on each visit, so closing the browser does not unpair the phone.
- **Always the current version, downloaded once**: the daemon serves the most recently built copy of the web app. The phone checks the page on every launch, and the page names the files of that exact build, so the app, its engine and its fonts come from the phone's cache until the next update, and the phone never runs an old build after one.
- **Speed**: web files are compressed and large messages are compressed on the WebSocket. The app downloads while the phone checks its pairing. On narrow screens (the single-pane layout) the animated intro, the composer's glowing border and the sessions' animated working glow are off.
- **Sessions list as a page**: the sessions list is a full page behind the chat, and the chat, files and third pane slide like pages of one row (see the Sessions section). The app opens on the chat of the session you had open last.
- **Edge swipes**: in the home-screen app, a swipe from the left screen edge goes one page back and from the right edge one page forward, as in native iOS apps (see the Sessions section). In a Safari tab the browser keeps the edges.
- **Taps match the screen**: the page does not scroll or zoom (no pinch or double-tap zoom), and any leftover iOS scroll or zoom after the keyboard closes is reset. The composer text is 16 px, so Safari does not zoom while you type, and the caret and selection land where they are drawn.
- **Compact composer**: below 600 px the model and effort pickers show only their icon (the tooltip is unchanged), the "expand" button does not appear, and the composer never grows past the space above the keyboard: a long message scrolls inside the field.
- **Step groups start collapsed** below 600 px, even while the agent works (a tap opens them), to leave room for the conversation.
- **Status bar in the theme colour**: the strip behind the clock, Wi-Fi and battery takes the background of the theme you chose, and changes with it; the app remembers it, so the next launch starts in that colour. Nothing on the page moves.
- **Rounded corners on iPhone**: the bottom corners follow the display curve like native apps; with the keyboard open, or in a Safari tab with a toolbar, the normal corners come back.
- **Files and images from the phone**: the chosen file is uploaded to the computer (control mode needed, up to 50 MB) and the prompt carries its path there (`~/.piframe/blobs/<id>/<name>`), so the agent can read it. Sending waits until uploads finish; uploaded files are deleted after 14 days.
- **Tunnel restart**: if the tunnel does not start with the daemon (for example Tailscale is not ready yet), the daemon retries for up to 60 seconds.
- **Diagnostics**: opening the web app with `?pfdebug=1` shows a strip with the viewport and the coordinates of the last tap.

Pairing, view mode and control mode, and how the tunnel is protected are described in [docs/security.md](security.md).
