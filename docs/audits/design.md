# Design and UX audit

Date: 2026-12-22, on `main` at `da248fb0`. The target rules are in
[DESIGN.md](../../DESIGN.md).

**How it was checked.** Screens were rendered with made-up data at phone size
(390 × 844) and Windows size (1440 × 900), most in dark and light. Flows were
walked by driving those renders and reading the code behind each step. Nothing
was tested on a real device. Items marked **(code only)** were not rendered.
The full list of blind spots is at the [end](#what-i-could-not-see).

**Marks.** *Keep*: matches the rules, or needs a word changed. *Polish*: right
shape, wrong details. *Redesign*: the structure itself is wrong.

## Summary

More, Settings, Appearance, the lists and the library already look like one
app. The editors, chat tools and catalog sheets still look like the older one.
The larger problems are in the flows:

1. **Setup ends with "You're All Set", but the first message can be blocked.**
   Sending needs a persona, and setup never asks for one.
2. **Connecting an AI is the hardest step and gets the least help.** Setup
   opens a long expert form. "Skip for now" is the filled button.
3. **"Give me another reply" is hidden.** The regenerate button is not shown
   on a normal reply. Swiping for a new one is off by default.
4. **Changing the model takes a trip to the full API form.**
5. **The editors speak in SillyTavern terms** and show expert options first.

## User flows

### F1. First launch to first reply

**Now** (nothing imported, no connection):

1. Welcome → look → "Connect an AI" with one card, "Open API Settings".
2. An empty API page → Add API Config → a sheet that asks only for a *name*.
3. A long form: config name, protocol, endpoint URL, model, key, streaming,
   then context and token numbers. The model list needs the URL and key first.
4. Back → import a card → notifications (Android) → "You're All Set".
5. Characters → open the card → start the chat → type → send.
6. A "No persona selected" sheet → persona list → New Persona → fill in the
   editor → back twice → send again.

| # | Problem | Severity |
|---|---|---|
| 1 | The persona requirement appears only when sending, after setup said all is ready. | High |
| 2 | The user must know their provider's endpoint URL. Nothing lists providers or says where to get a key. | High |
| 3 | "Protocol" is the first real question, before the provider. | High |
| 4 | "Skip for now" is the only filled button on the connect and import steps, so skipping looks like the right answer. | High |
| 5 | Streaming is off by default, so a new user sees no text until the full reply lands. | Medium |
| 6 | The final step says "Use Setup for presets, API and models" instead of starting a chat. | Medium |

**Proposed:**

1. Welcome → look.
2. **Your name** (one field, prefilled "You", description optional). This
   creates and selects the persona.
3. **Connect an AI:** a list of providers (OpenRouter, OpenAI, Anthropic,
   Google, DeepSeek, "On my computer", "Other"). Pick one → paste key, with a
   "Get a key" link → Gokko fills in URL and protocol, tests the key, then
   shows a searchable model list. Streaming on.
4. **Pick a character:** import a file, paste a link, or browse. The last
   button is **Start chatting** and opens that chat.
5. "Skip for now" is a plain text button. If anything was skipped, the first
   chat shows a small checklist above the composer instead of a blocking sheet
   after typing.

The current full form stays as "Other / advanced" with every field.

### F2. Importing a card

**Now:** Characters → Add → Import, Import by Link, Create or New Folder. Or
Browse → card → Import to library.

| # | Problem | Severity |
|---|---|---|
| 1 | The link sheet lists nine supported sites before the field, so the field sits at the bottom of the phone. | Medium |
| 2 | "Import by Link" and "Import from URL" are the same feature under two names. | Low |
| 3 | When JanitorAI refuses a card, the sheet opens with the site's own message and says the character cannot be recovered. The useful part, importing the public details, is only a button label. | Medium |
| 4 | Filters open on token ranges and rating numbers. Tags, the thing people look for, come later. | Medium |

**Proposed:** Add → **From a file**, **From a link**, **Browse online**,
**Create new**, with New Folder last. The link sheet is one field prefilled
from the clipboard only after the user taps Paste, one line of examples, and
"All supported sites" as a link. After any import, a toast offers **Start
chat**. The refused sheet
says what can still be imported, then offers it.

### F3. Changing the model

**Now:** in a chat, ⋮ → API → a list of saved *connections*. To use another
model on the same connection: tune icon → full API page → scroll to Model Name
→ dropdown → pick → back → back.

| # | Problem | Severity |
|---|---|---|
| 1 | The sheet switches connections. Most people want another model on the one they have. | High |
| 2 | People get around this by making one connection per model, copying the key each time. | Medium |
| 3 | The same thing is called API, API Config, Connection, LLM and Provider. | Medium |

**Proposed:** ⋮ → **Model** opens one sheet: the current connection on top,
then recent models, then a searchable full list. One tap switches. Other
connections and "Edit connection" are at the bottom. That is three taps, without
leaving the chat. The model stays saved on the connection as it is today.

### F4. Editing a character

**Now:** library → card → Edit, or long-press in Chats → Edit character. In a
chat: tap the name in the header → Edit. Getting there is fine. The editor is
the problem: four tabs, and the fourth is cut off on a phone.

| # | Problem | Severity |
|---|---|---|
| 1 | The avatar fills half of the first screen; the text people came to edit is below it. | Medium |
| 2 | Creating needs a check mark in the header. Editing saves by itself. | Medium |
| 3 | "Display Name", "Prompt Blocks", "Depth Prompt" and "Post-history" are not explained. | Medium |
| 4 | "Lorebooks (World Info)" is printed twice on the same tab. | Low |

**Proposed:** one scroll with quiet groups and a desktop rail: **Basics**
(small avatar beside name, description, tags) → **First message** (with other
greetings) → **Personality and scene** → **Example messages** → **Lorebooks** →
**Advanced** (display name, creator notes, prompt overrides, depth prompt).
Autosave in both create and edit.

### F5. Fixing a bad reply

**Now:** the row under the newest reply shows Copy, Edit, Delete and "More
actions", plus an unlabelled "Guided swipe" icon. Regenerate is only in the
"More actions" sheet. The row's own regenerate button appears only under your
own last message or an error. Swiping left for a new reply exists, but
"Swipe to Regenerate" is off by default; left and right arrows appear only once
a second reply exists.

| # | Problem | Severity |
|---|---|---|
| 1 | The most-used action in a roleplay chat is behind an extra sheet, while Delete is always one tap away. | High |
| 2 | JanitorAI users expect a right arrow or swipe to make a new reply. Here it silently does nothing. | High |
| 3 | "Guided swipe" is a good feature with no explanation. | Medium |
| 4 | Swipe, version, variation, pass and branch are all used for alternative replies. | Medium |
| 5 | "Pin cache anchor" sits between Branch and Delete in the message menu. | Low |

**Proposed:** under the newest reply: **‹ 1/1 ›** and **Regenerate** always
visible, then Edit, then More. `›` on the last reply makes a new one. Turn the
swipe setting on for new installs; leave existing users' choice alone. Copy
and Delete move to More for older messages and stay on the row on desktop. Long
press on Regenerate, or its menu, gives **Regenerate with instructions** (the
guided one) and **Continue**. "Pin cache anchor" moves to the bottom of More.

## UX issues that cut across screens

| # | Issue | Now | Proposed | Severity |
|---|---|---|---|---|
| U1 | Two header styles | Flat header on most pages; the old floating card with an accent arrow on the character editor, Memory, Prompt Inspector, Author's Notes and Glossary | Flat header everywhere | High |
| U2 | Accent back arrow | Memory and summary settings, Backups, Cloud Sync, DataCat link and preset Bindings use an accent arrow; other sheets a plain one | Plain arrow | Medium |
| U3 | Two "off" switches | Dark outlined in Settings and API; filled grey in lorebooks, regex, memory, backup and filters | The dark outlined one everywhere | Medium |
| U4 | Save or autosave | Settings and editors autosave; memory, summary and character create need a check mark | Autosave everywhere | High |
| U5 | Names for a chat | Chat, Dialog ("No dialogs yet", "Group Dialogs"), Session, Messages | "Chat" | Medium |
| U6 | "Bindings" and "Connections" | Both mean "where this is used", and "Connection" also means the API | "Used by" | Medium |
| U7 | "Test Connection" in a lorebook | Reuses the API wording, but opens a box that tests which entries a text triggers | "Try with sample text" | Medium |
| U8 | Two ways back on desktop | A "Back" button in the title bar and an arrow on the page | Keep the page arrow only | Medium |
| U9 | Forms as wide as the window | Lorebook and preset editors stretch across 1440 | Cap at 900 | Medium |
| U10 | Raw errors | "Exception: HTTP 401…" in a dialog that spans the whole desktop window | "Your key was refused. Check it in Connection." + button; raw text behind Details; 480 wide | High |
| U11 | Tabs inside tabs | Setup: Presets / API, then LLM / Agents. Memory: three levels | One strip per screen | Medium |
| U12 | Expert terms at top level | See the word list in DESIGN.md | Plain label, old term in help and search | High |

## Screens

### Shell, More and settings

| Screen | Mark | Reason and change |
|---|---|---|
| Navigation (five tabs) | Keep | Clear and the same on both sizes. |
| More | Keep | The reference for a page of links. |
| Gokko Settings | Keep | The reference for options. "Swipe to Regenerate" default changes with F5. |
| Appearance | Keep | The reference. On desktop the rail's divider runs up through the header; stop it below. |
| Theme editor, theme library | Polish | Good structure. The editor is long; put layout and code fields under Advanced. |
| Chat text, Customize | Keep | Match Settings. |
| Setup → Presets list | Keep | The reference for a list. |
| Setup → API | Redesign | Expert form shown whole, tabs in tabs. Show provider, key, model and Test; put protocol, URL, context, sampling, caching and timeouts in Advanced. Move Agents to its own row or page. |
| API connections picker | Polish | Add the model list from F3. |
| Statistics | Polish | Lines between rows and small tabs; "General" comes last. Quiet groups, General first. |
| Backups | Polish | Accent arrow, white group titles, a large gap at the top on desktop. |
| Cloud Sync | Polish | When no provider is available it lists two disabled ones. Show one line saying so. Connected state not seen. |
| Content providers | Keep | Rename to match Browse: "Browse sources". |
| About, Logs list | Keep | |
| Log viewer | Keep **(code only)** | Uses the shared page frame. |
| Glossary | Redesign | Old header, outlined cards, multicoloured icons. Flat rows with search on top. |
| Plugins list | Polish | Seen only while loading; frame is right. |
| Plugin page, hub, history | Keep **(code only)** | Built from quiet groups. |
| Update sheet | Polish | Notes in an outlined box plus a loose switch. Use a quiet group. |
| Error dialog | Redesign | See U10. |

### First launch

| Screen | Mark | Reason and change |
|---|---|---|
| Welcome, look | Keep | Clear, one decision each. |
| Connect an AI | Redesign | See F1. |
| Import characters | Polish | Two good cards, but Skip is the filled button. Add "From a link". |
| Notifications (Android) | Keep **(code only)** | |
| You're All Set | Redesign | Add persona. End in a chat. The second row of navigation icons looks tappable but only teaches; drop it. |

### Characters

| Screen | Mark | Reason and change |
|---|---|---|
| Library, folders, empty library | Keep | Art leads, controls are quiet. |
| Sort sheet, add to folder | Keep | Sort was rendered; add to folder is **(code only)**. |
| Library filter sheet | Redesign | Same problems as the catalog filter; share one design. |
| Add sheet | Polish | Reorder and rename as in F2. |
| Character details | Polish | Good header and actions. "2 chats" above "Sessions 2"; Resume covers a chat row's time and menu; hairlines instead of groups. Say "Chats", add bottom room, use quiet groups. |
| Variations | Redesign | A tall, mostly empty sheet of pictures. No mark for the one in use, and the "Original" label is unreadable on artwork in the light theme. Make it a list with thumbnail, name and what differs; mark the active one; put "New variation" on top with a one-line explanation. |
| Image gallery | Keep | |
| Character editor | Redesign | See F4: old header, outlined cards, cut-off tabs, huge avatar, content visible behind the tabs. |
| Character picker | Keep | |

### Chats and the chat screen

| Screen | Mark | Reason and change |
|---|---|---|
| Chat history | Keep | Clear rows with art, name and last line. Change "No dialogs yet". |
| Chat actions, chat picker | Keep | |
| Chat header and composer | Keep | Clean. The name opens the character card. |
| Chat ⋮ menu | Polish | Seven equal rows with the Inspector first. Order: Model, Preset, Persona, Lorebooks, Memory, Customize, Prompt Inspector. |
| Chat `+` drawer | Polish | Twelve tools repeat most of ⋮. It opens on Tools; open on Actions instead and keep Tools as the editable second tab. |
| Message actions sheet | Polish | Regenerate first; see F5. |
| Messages in the chat | Not seen | Controls judged from code; see F5. |
| Sessions sheet | Keep | Rename to "Chats". |
| Persona required, API required | Polish | Useful fallback, but arrives after typing. See F1. |
| Memory | Redesign | Old header, pill tabs over an underline over chips, and a fixed "Compact history" bar. Lead with "What this chat remembers" as one list; waiting suggestions on top; books and summary as filters. |
| Memory settings | Redesign | Opens with "Base modern deterministic selector…". Three switches (create, generate, approve) are one choice. Offer **Off / Suggest / Automatic**, plus "How often". Everything else goes under Advanced. Autosave. |
| Memory mode | Redesign | Legacy, Fast, Balanced and Deep; the Deep text says it equals Balanced today. Show Fast and Balanced as "Simple" and "Smart"; keep the others under Advanced. |
| Memory entry editor | Polish | Right groups, old names. Name first. |
| Summary settings | Redesign | Same treatment as memory settings, on the same page. |
| Summary part editor | Keep **(code only)** | Quiet groups. |
| Author's Notes | Polish | Old header, card touching it. Add one line on what it does and move depth and role to Advanced. |
| Prompt Inspector | Polish | A good expert tool. Old header, loose rows, "Mes Examples", tokenizer hidden inside. Quiet groups; put token totals first. |
| Prompt preview, requests | Polish | Material-style chips; use the kit's chips. Keep raw view and copy. |
| Triggered items | Polish | Ruled rows. Say why each entry was triggered, in words. |
| Chat statistics, tokenizer | Polish | Quiet groups and plain labels. |
| Persona list for a chat | Keep | |
| Reply limit, macro limit, stopped regex | Polish **(code only)** | Say it shorter, with a button to the setting. The reply limit text names Max Tokens but should take you there. |
| Version picker, script prompt | Keep **(code only)** | |

### Prompt building

| Screen | Mark | Reason and change |
|---|---|---|
| Preset editor | Redesign | Outlined card, lines between rows, a text character as the drag handle, unlabelled icons for hidden parts and regex, "20t" chips. Tapping a row does nothing: only the pencil edits. On desktop it fills the window. Use the list pattern: handle, name, one-line preview, switch; tap opens. Two sections, "Prompt parts" and "Advanced". |
| Preset part editor | Redesign | Bare fields. "Relative", "Append to last user message" as a Yes/No picker. Groups: Name and text → Where it goes → Advanced. |
| Preset advanced | Redesign | "NoAssistant", "Prompt Postprocessing" as separate cards. One quiet group under Advanced, each with a sentence and its default. |
| Preset Bindings | Polish | "Used by"; plain arrow. |
| Lorebooks list | Polish | Global Settings with two number tiles sits above the user's books, even when there are none. Move it to a header icon. One add button when empty. |
| Global lorebook settings | Polish | Right groups. Explain scan depth as "How many recent messages to check". |
| Lorebook entries | Polish | Square tinted blocks and a settings tile first. Use flat rows and a header icon. |
| Lorebook entry editor | Redesign | The entry's name ("Comment / Note") is buried under the content. Order: Name → Trigger words → Text → Always on → Advanced (secondary keys, chance, position, order, depth, timing, smart search). Put on/off in the first group. |
| Lorebook settings | Polish | Fix U7; hide rarely used overrides under Advanced. |
| Regex list | Polish | Handle on the right and an accent edge bar; other lists use a left handle and a tinted row. |
| Regex editor | Redesign | No descriptions; "Ephemerality", "Trim Out"; depth in separate cards; the desktop layout is a different design. Order: Name → Find → Replace with → a live test box → Where it applies → Advanced. |
| Personas list | Keep | |
| Persona editor | Redesign | Large avatar and one outlined card. Same layout as the character editor's Basics. |
| Persona Used by | Polish **(code only)** | Same as preset Bindings. |

### Browse and imports

| Screen | Mark | Reason and change |
|---|---|---|
| Browse grid, search, creator page | Keep | Strong, art first, good filter chips. |
| Catalog card page | Keep | Import is clear. |
| Catalog first-visit guide | Keep | |
| Catalog filter sheet | Redesign | Outlined cards, big grey labels, "Token range 29–100000", "Minimum AI rating" first. Order: Tags → Hide or show content → Sort → "Card size" as Short / Medium / Long, exact numbers under Advanced. Fixed bar with Clear and Show results. |
| Chub and JanitorAI login | Polish | "Authentication" titles, two title bars on desktop, "Log out" shown while logging in. Title "Log in to…", one bar, one line on why logging in helps. |
| Saucepan login | Polish | "Bearer token" and "Extraction pulls the companion definition". Put the token method under Advanced. |
| DataCat link | Polish | Plain arrow, shorter text. |
| DataCat check, sort | Keep **(code only)** | |
| Login needed, session expired | Keep | Clear next step. |
| Card refused | Polish | See F2. |
| Extraction, its settings, lorebook capture | Polish | Expert tools with square corners and old cards. Low use; restyle last. |
| Import from link | Polish | See F2. |

## Redesign batches

Numbered by impact. Each batch is one PR-sized theme whose screens share parts.
Keep every existing option reachable, keep stored data and SillyTavern formats
unchanged, and update both the English and Russian strings.

**1. First reply** · F1, F3
Setup (persona, provider picker, first chat), Setup → API, connections picker,
the "required" sheets, error dialog.
*Done when* a new user can go from launch to a streamed reply with only a key
to paste, and can switch model without leaving a chat.
**Done.** Setup is one row of tabs: Presets, Connection, Agents. A new
connection starts from the list of providers. A failed reply says what went
wrong in plain words, with a button to the connection or to the models.

**2. Fixing replies** · F5
Reply controls in the chat page, message actions sheet, swipe default, chat ⋮
order. Small change, used in every chat.
*Done when* a new reply is one tap or one swipe, and the old one is kept.

**3. One frame for everything** · U1–U4, U8, U9
**Done** on 2026-12-22, except U4 (autosave), which goes with the screens it is
about: memory and summary in batch 5, creating a character in batch 4. Imported
glass themes keep their floating header, now with the plain arrow.

Flat header, plain arrow, one switch, autosave, one desktop back control and a
900 cap across Memory, Inspector, Author's Notes, Glossary, Backups, Cloud Sync
and the editors. Mostly shared widgets. Do this before batches 4–7.
*Done when* no screen draws the old header.

**4. Characters and personas** · F4
Character editor, persona editor, details, variations.

**Done** on 2026-12-22. A new character saves by itself as soon as it has a
name; only a nameless draft asks before it is thrown away. The variations list
marks "Last used" instead of "active": a group has no active variation, only the
one last chatted with. The persona's "Used by" sheet was already the shared one.

**5. Memory and summary**
Memory, memory settings, summary settings, entry editor. Off / Suggest /
Automatic, one Advanced section, one save model.

**Done** on 2026-12-22. New memories has four choices, not three: "Mark only"
is what the app always did out of the box (suggestions line up, the model is
asked on a tap), and folding it into Suggest would have started spending
requests for everyone. The three stored switches stay as they were. Summary and
memory keep a settings page each, since each opens from its own tab. The entry
editor keeps Save: its text is long and has no undo. Author's Notes is done
too; the Inspector, requests, triggered items, statistics and tokenizer rows go
with batch 8.

**6. Prompt editors**
Preset editor and its parts, lorebook list, entries, entry and settings, regex
list and editor. One shared editor pattern with name first and Advanced last.
The preset editor, its parts and "Where it's used" (presets, personas and
lorebooks share one sheet) are done. The shared form is quiet now, so the
character and persona editors follow it.

The lorebook and regex screens are done too, which finishes this batch: settings
moved from cards to the header, one form per entry and script with the rare
options under Advanced, and a box to try each on real text. Both boxes run the
same code as a chat, so what they show is what happens.

**7. Finding and importing** · F2 · done
Catalog and library filters, link import, logins, refused card, extraction.

Two departures. The sort order stayed out of the filter sheet: its own button
sits right beside Filters, and a second place for it is one more thing to read.
JanitorAI shows no card size, because its search cannot filter by one.

**8. Words and leftovers** · U5–U7, U12
The word list from DESIGN.md across all strings, Statistics, Triggered items,
Inspector, Update sheet. Can run in small pieces beside the others.

**Done** on 2026-12-22. The `+` drawer opens on Actions only over the keyboard;
the desktop sidebar is the list of tools, so it still opens on Tools. Statistics
puts General first, but opened from a chat it still starts on that chat.

The last rows of the screen table followed in a small batch of their own:
Glossary as flat rows with the app's current names (the old ones still find a
term), "Browse sources", no gap above Backups on desktop, and one line in Cloud
Sync when a build has no provider.

If only two get done, do 1 and 2: they decide whether a new user stays.

## Choices made without asking

- Swipe to regenerate should be **on** for new installs only.
- Setup should **ask for a name**, rather than letting chats start with no
  persona. A silent "You" persona is the fallback if it is skipped.
- Old technical words stay in help text and settings search, so guides written
  for SillyTavern still make sense.
- Agents stays in the app but leaves the main API page.

## Other things noticed

- Eleven existing screenshot tests fail against today's app (chat header,
  lorebook capture, theme editor, tools, setup). They look for texts and icons
  that have changed.
- On Windows, widget tests that use the library fixture write thumbnails into
  the developer's real dev data folder. Tests should use a temporary one. The
  first runs for this audit did this before it was noticed.

## What I could not see

- **The message area.** It is a web page that tests do not draw: bubbles,
  streaming, swipes, reply buttons, images and message scripts. F5 is from code.
- **Real login pages** and live catalog data, including rate limits, age checks
  and refusals.
- **Real replies:** speed, waiting states, and how good the default settings
  are. Every "medium" on speed is a judgement, not a measurement.
- **Connected Cloud Sync,** sync conflicts and an interrupted sync.
- **Filled Plugins and log pages,** plugin permission prompts and panels.
- **Agents (Studio) in use.** Only its settings page was rendered.
- **Feel:** motion, haptics, scrolling, blur and shadows. Tests draw still
  frames, and draw shadows as solid outlines.
- **Real devices:** the on-screen keyboard, notches, tablets, very small phones
  and large system text. Also iOS, macOS and Linux.
- **Other languages,** apart from a few old Russian images.
- **Imported glass themes,** beyond the built-in ones.
- **Screen readers and keyboard-only use.** Contrast was judged by eye, not
  measured.
- **Real users.** Tap counts are exact; what people find confusing is my
  judgement.
