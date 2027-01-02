# Gokko design rules

How a Gokko screen should look and behave. The rules are read off the screens
that already have the look we want: **More**, **Gokko Settings**,
**Appearance** and the **Presets list**. When another screen disagrees with
this file, change the screen.

- Which widget to use for what: [docs/UI_KIT.md](docs/UI_KIT.md)
- Which screens still need work: [docs/audits/design.md](docs/audits/design.md)
- What the product is and who it is for: [PRODUCT.md](PRODUCT.md). It describes
  the website, but its principles hold for the app.

Sizes are logical pixels at the default interface size.

## 1. Principles

1. **Simple first.** A screen opens on what most people came for. Everything
   else sits under one collapsed "Advanced" section on the same screen.
2. **Nothing is removed.** Power features move out of the way, not out of the
   app, and stay findable from settings search.
3. **Plain words.** Write for someone who used JanitorAI last week.
4. **One way to do each thing.** The same job has the same control, name and
   place everywhere.
5. **Quiet surfaces.** Black or white page, soft blocks, one accent. Content
   (character art, chat) is the only loud thing on screen.

## 2. Pick a pattern first

| The screen is… | Pattern | Model to copy |
|---|---|---|
| A page of links | Quiet groups of rows | More |
| A page of options | Quiet groups of controls | Gokko Settings, Appearance |
| A list the user manages | Edge-to-edge rows, `GlazeListScreen` | Presets list |
| An editor for one item | Quiet groups of fields, same as a settings page | None yet; build it from the settings pattern |
| A menu, a confirm or 1–3 fields | `GlazeBottomSheet` | Chat session actions |
| A tool opened over a chat | `SheetView` with the flat header | Sessions sheet |

Lists are never cards. Options are never edge-to-edge rows. Do not mix the two
on one screen.

## 3. Spacing and shape

- Side gutter: **16** on phones, for groups and headings alike.
- Between groups: 8 below a block plus 12 above the next title.
- Inside a group: 4 above the first row and below the last.
- Rows: 16 × 13 padding for links, 16 × 10 for switches.
- Touch targets: at least **44 × 44**, even when the icon is 18–22.
- Leave room at the bottom of a scroll view so a floating button never covers
  the last row, its time or its menu.

| Shape | Radius | Used for |
|---|---|---|
| Control | 10 | Inputs, selectors, small tiles |
| Card | 16 | Quiet groups, image cards |
| Sheet | 22 | Top corners of sheets, dialogs |
| Pill | 999 | Buttons, chips, search bar, composer |

Take these from `ui_scale.dart`, never as literals: the user can scale corner
roundness. No square corners except full-width list rows.

## 4. Type

Platform font by default; the user's own font choice applies everywhere.

| Role | Size | Weight | Colour |
|---|---|---|---|
| Page title | 22 | 500 | On surface |
| Sheet title | 18 | 500 | On surface |
| Group title | 15 | 500 | Accent |
| Link row label | 15 | 500 | On surface |
| Input text, selector value | 15 | 400 | On surface |
| Switch, field and selector label | 13 | 500 | On surface |
| Value at the end of a row | 14 | 400 | Muted |
| Description | 12 | 400 | Muted |

- Sentence case: "Import from link", not "Import From Link". Names of products
  and agents keep their capitals.
- No all-caps headings.
- Titles stay on one line and end with "…"; descriptions wrap.
- Hierarchy comes from size and colour. Avoid heavy bold.

## 5. Colour

- One accent, picked by the user. Default Yamabuki `#F2B544`, with dark text
  `#1A1300` on fills. Thin accent marks on light backgrounds use `#A8700A`.
- Accent is for group titles, leading icons in groups, the selected item, an
  "on" switch and the one primary button. Not for back arrows, close buttons,
  body text or outlines.
- Page: pure black (or warm `#151311`) in dark, `#F7F8FA` in light.
- Group block: the accent at 7 % over the container colour. **No outline, no
  lines between rows.**
- Red only for destructive actions and errors. Green only for a live
  "connected" state. No other status colours and no multicoloured icon sets.
- Text on top of artwork needs its own dark scrim. Never put a theme-coloured
  label straight on an image.
- Contrast: 4.5:1 for text, 3:1 for icons and control outlines, in both
  themes.
- Always use theme colours, never literals: imported themes must keep working.

## 6. Headers

One header for every page and sheet: the **flat header**.

- 56 tall, page background, no card, outline or blur.
- Plain arrow in the normal text colour, then the title aligned left.
- Up to three actions at the end, each 44 × 44. Anything more goes under ⋮.
  The order is search, filter, sort, ⋮, and on desktop "+ Add" after them. They
  end the row on every page, also where the cards fill the window.
- Content never shows through behind the title while scrolling.
- **Arrow** = go back one level. **X** = close a dialog or a login
  page. Never both, never two back buttons.
- No header check mark: changes save as you make them (section 8). The few
  editors that wait for a save have a filled **Save** pill there instead.

Tabs go directly under the header as an underline strip. One tab strip per
screen. If a tab needs its own tabs, make the second level a filter row or a
separate page. All tab labels must fit, or the strip visibly scrolls.

## 7. Groups and rows

- Accent title above the block, starting at the block's text edge.
- A group holds one topic and usually 2–6 rows. A lone switch joins its
  neighbour.
- Row order: used daily → used once → rarely used. Destructive rows last.
- Link row: accent icon 22, label, optional description, optional muted value
  and a chevron when it opens another page.
- Switch row: label, one-line description, switch at the end. Say what happens
  when it is on.
- One switch look: `GlazeSwitch`. "Off" is a dark outlined track, everywhere.
- Never offer a Yes/No picker where a switch would do.
- "Advanced" is the last section, collapsed, and remembers nothing: it opens
  closed.

## 8. Lists, forms and saving

**Lists**

- Rows run edge to edge. Drag handle at the start, only in manual order.
- Tap a row to open it. Long press selects. ⋮ holds the rest: it is the row's
  only icon button, on phones and desktop alike, with Edit and "Where it's used"
  first in it. It is always in view, also on the rows inside an opened group.
- A small mark beside the name shows that something uses the item.
- The active item has the tinted row and a check. One marker, not several.
- Search, filter and sort live in the header, never in a row of their own above
  the list. Where that makes more than three, sort goes under ⋮.
- Settings that belong to the whole list go under ⋮ or a header icon, never
  above the user's own items.

**Forms**

- Same groups as a settings page. Label above, input below, help under that.
- Name first. Then what the thing does. Then when it applies. Then Advanced.
- Every number field says its unit and what a normal value is.
- On desktop a form fills its room: in one column up to **960** wide, in two
  beyond that. Never one wider column.

**Saving**

- Everything autosaves, including new items once they have a name.
- Offer Undo after a delete where it can be undone; otherwise confirm.
- Prompts are the one exception: a long prompt may have "Restore default".

## 9. Buttons

- One filled primary button per screen or sheet. It is the thing we want the
  user to do, never "Skip" or "Cancel".
- Height 48, pill, label 13, icon 16, via `GlazeActionButton`.
- Neutral = soft fill. Destructive = red text or fill, always the last one.
- Phones: a floating button for "add" on lists. Desktop: a filled "+ Add" pill
  in the header (`SheetViewAction.label`, `HeaderActionPill`), the only filled
  action there. Both say "Add".
- An icon on its own needs a tooltip, and only for well-known icons (search,
  filter, add, edit, delete, more). Anything else gets a text label.
- Label the action: "Import card", not "OK".

## 10. Sheets and windows

- `GlazeBottomSheet` for a menu, a confirm or a short form. Its height follows
  the content.
- `SheetView` for anything with its own scrolling content or tabs.
- Max width 640.
- On desktop nothing floats. `showGlazePage` and `showGlazeSheet` open a page
  where the user is (section 13), with an arrow back. Only a quick pick that
  closes on choice stays a dialog, centred over a dimmed page
  (`windowDialog: true`). The one exception are the two portraits of a chat,
  which float over it because the reader keeps them in view
  (`FloatingPortraits`).
- One title row per page. If the frame draws one, the page inside has none.
- Confirm in a sheet, never in an alert dialog. Name the thing being deleted.
- Do not open a sheet from a sheet from a sheet: two levels at most.
- In a menu sheet: common actions first, destructive last, at most seven rows.
  Put the rest behind "More actions" (`moreActionsItem`).
- On desktop a menu opens at the button that was pressed, and at the pointer
  after a right click. Arrows or Tab, Enter and Escape work in it.

## 11. Empty, loading and error states

- **Empty:** one line saying what goes here, one line on why it helps, one
  button. Centred. No floating button at the same time, and hide list-wide
  settings.
- **Empty search:** say what was searched and offer "Clear filters".
- **Loading:** a spinner for under a second or so of waiting; keep the header
  and tabs in place so nothing jumps.
- **Error:** what went wrong in plain words, then what to do, then a button
  that does it. The raw text goes behind "Details". An error next to its cause
  stays inline; a dialog is only for something that interrupts.

## 12. Motion

- Page change: fade through, 200 ms. Closing a chat: 180 ms.
- On desktop the whole page area fades with it, list and header included. The
  old page keeps its place and size until it is gone (`PageFade`).
- On desktop a column that folds, opens or closes slides, 260 ms, ease-out, and
  the columns next to it move along (`ColumnMotion`). What is on it fades and
  grows the last bit to its size. An icon that comes or goes pops: it scales and
  fades, one after another in a row.
- A web page never shows stretched: where the chat gets another width, its last
  picture stays up until the page has drawn itself again (`ResizeCover`).
- Chevron and small state changes: 150 ms. Scroll to a section: 220 ms,
  ease-out. Header hide and show: 300 ms, ease-out.
- On a phone the message box sinks and fades while a message is edited, 200 ms,
  and comes back the same way (`ComposerAway`).
- Motion shows where something came from. No looping or decorative motion.
- A tap answers at once, even when the work behind it takes longer.
- Respect the system's reduced-motion setting and Battery Saver.

## 13. Phone and desktop

The desktop layout starts at 720 wide on a computer. A tablet has it while it
is held sideways; phones, and tablets held upright, have the phone layout.

| | Phone | Desktop |
|---|---|---|
| Navigation | Bottom bar, five tabs | Sidebar on the left, full height |
| Chats, Setup, More | A list, then its page | The list stays, the open item beside it |
| Add to a list | Floating button | "+ Add" pill in the header |
| Selecting | Bar floats at the bottom | Bar under the header |
| Pages over a chat | Full page or sheet | Beside the chat, in place of its tools |
| The chat's own icons | Search and ⋮ | Search, ⋮ while its tools are closed, and the button for the tools |
| Other pages opened from a page | Full page or sheet | Take that page's place until left |
| Content width | Full, minus gutters | See below |

**Desktop widths.** A window is filled from edge to edge, and every page starts
at the same place: right beside its list. The columns grow with the window, so
nothing is left over at the end and no line gets too long.

| Window | Sidebar | List | Chat tools | Text |
|---|---|---|---|---|
| 1440 | 228 | 300 | 320 | 100 % |
| 1920 | 280 | 360 | 400 | 100 % |
| 2560 and up | 336 | 482 | 549 | 112 % |

- Between those sizes the widths grow evenly (`WorkspaceSizes`).
- In a column under 380 wide the header's "+ Add" pill keeps only its icon.
- The sidebar folds to an 80 rail of icons, on its own below 1100.
- The chat gets everything between its list and its tools, up to about 120
  characters a line. Its right edge can be dragged in.
- Where the chat would get less than 520, its list folds to pictures.
- A settings page or a form puts its groups in two columns from 960 wide
  (`GroupColumns`): first groups on the left, the rest on the right.
- A character's page has two columns from 960 wide too: picture, name, buttons
  and description on the left, images and chats on the right. Resume is the
  filled button in its header.
- A list that is empty has the whole page, with its one button.
- Character editor: 960. Characters and Browse fill the width with cards.

**On both:**

- Same order, names and options on both. Only the arrangement changes.
- Desktop shows one way back, not a title-bar button and a page arrow.
- Everything works with a keyboard, with a visible focus ring. Hover may reveal
  extra actions but they must also exist in ⋮.

## 14. Words

Use the left column everywhere. The technical name can appear once, in the
help text.

| Say | Not |
|---|---|
| Chat | Dialog, session |
| Connection | API config, LLM config, provider preset |
| Preset | Prompt preset, generation preset |
| Prompt part | Prompt block |
| Used by | Bindings, connections (for what an item is attached to) |
| Trigger words | Primary keys |
| Always on | Constant |
| Try with sample text | Test connection (for lorebooks) |
| Text rules (regex) | Regex extensions, scripts |
| Smart search | Embeddings, vector search |
| Example messages | Mes examples, dialogue examples |
| Version (of a reply) | Swipe, variation, variant (the gesture itself is still a swipe) |
| Log in to Chub | Chub authentication |

- Address the reader as "you". Short sentences, no exclamation marks.
- Settings say what the user gets, not how the code does it.
- Say the default when it matters: "Off by default. Turn on if…"
- Keep the words SillyTavern users look for (regex, lorebook, depth) in help
  text and settings search, so nothing becomes harder to find.

## 15. Before you ship a screen

1. Is the most common action visible without scrolling, and the only filled
   button?
2. Does it use a pattern from section 2 with the flat header?
3. Would a JanitorAI user understand every label above "Advanced"?
4. Have you seen it at 390 wide and 1440 wide, in dark and light?
5. Have you seen it empty, with one very long name, and with an error?
