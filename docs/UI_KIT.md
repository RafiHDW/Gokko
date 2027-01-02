# UI Kit

How a Gokko screen should look is in [DESIGN.md](../DESIGN.md); read it first.
This file says which widget to build it from.

Glaze has its own widget set in `lib/shared/widgets/`. **Build screens, sheets
and dialogs out of it — do not reach for the raw Material equivalent when a
Glaze widget already covers the case.**

The kit carries the app's solid, rounded appearance, focus and press feedback,
safe-area and nav-bar insets, and tap haptics. It also keeps the saved opacity,
blur, and texture of imported glass themes and handles battery saver.

Until this file existed the rule was unwritten, and it showed: the memory books
sheet shipped on `DefaultTabController` + `TabBar` + `OutlinedButton` +
`FilterChip` without breaking any documented convention. If you find yourself
styling a Material widget with `Colors.white.withValues(alpha: 0.05)` and
`BorderRadius.circular(12)` to make it "look Glaze", stop — that is a
`GlassSurface` or a `MenuGroup`.

## What to use instead of what

| Instead of | Use | Notes |
|---|---|---|
| `Scaffold` + `AppBar` | `GlazeScaffold` (`glaze_scaffold.dart`) | The flat header (a floating glass one only under an imported glass theme) for screens **outside** the shell. A list or a form passes `maxBodyWidth: kContentMaxWidth`. Screens inside a shell branch pass `useShellHeader: true` + `headerBranchIndex` and publish into the shell's persistent header instead. |
| `showModalBottomSheet` with a hand-rolled body | `SheetView` (`sheet_view.dart`) or `GlazeBottomSheet.show` (`glaze_bottom_sheet.dart`) | See "Which sheet" below. |
| `TabBar` / `TabBarView` / `DefaultTabController` | `GlazeTabBar` + `SwipeTabSwitcher` + `TabSlideSwitcher` | The segmented control. `GlazeTabBar` handles tap, swipe-on-the-strip and scrolling past ~2.35 tabs; `SwipeTabSwitcher` adds body swipe; `TabSlideSwitcher` animates the body in the swipe's direction. `style:` picks the look — `pill` (default) for a strip *inside* a screen or sheet, `underline` for one that *heads* a surface (every strip in `SheetView.headerBottom`), where a filled accent segment would outweigh the content below it. `scrollable: true` (underline only) sizes each tab to its label for a list of any length, such as the library's folders. |
| `Card` / `Container` with a translucent fill | `GlassSurface` (`glass_surface.dart`) | Reads the active theme preset. Give it `onTap` for a `GlowInkWell` ripple, or `enableRipple: true` for the hover glow without a tap handler. |
| `ListTile` groups, settings rows | `MenuGroup` + `MenuItem` / `MenuSwitchItem` / `MenuSelectorItem` / `MenuFieldItem` / `MenuRangeItem` / `MenuScriptItem` / `MenuSubHeader` / `MenuCollapsibleSection` (`menu_group.dart`) | The standard settings/form row set. `MenuGroup` already supplies the surface, the border and the 16 px horizontal margin. Inside `SettingsContent` / `QuietMenuGroups` (More, every settings page) each group is a soft tinted block with no outline and no rules, under a small accent title. |
| `ElevatedButton` / `OutlinedButton` / `FilledButton` in a toolbar | `GlassSurface` tile with `onTap`, `GlazePillButton` (`glaze_scaffold.dart`), or `GlazeActionButton` (`glaze_action_button.dart`) | There is no generic Glaze button — a tile built on `GlassSurface` *is* the button. `GlazeActionButton` is that tile with the states an action needs: `tone` (primary / neutral / destructive), a null `onTap` for disabled, `busy` for a spinner in place of the glyph, `expand` for a full-width bar. Reach for it where a surface has several actions that must read as one control. |
| `ExpansionTile` | `GlazeExpansionTile` (`glaze_expansion_tile.dart`) | A header that opens a body, in the kit's colours and haptics. `surface: true` gives it its own glass card; leave it false inside a `GlassSurface` or `MenuGroup` so the two do not stack. |
| `Chip` / `FilterChip` / `ChoiceChip` | `GlazeFilterChipBar` (`glaze_filter_chip_bar.dart`), `GlazeDropdownChip` / `GlazeActionChip` / `GlazeFilterIconButton` (`list_controls.dart`), `VariationChip`, `ConnectionChip` / `ConnectionScopeChip` | Pick the one that matches the role; a bare toggle in a form is usually a `MenuSwitchItem`, not a chip. |
| `DropdownButton` / `PopupMenuButton` | `GlazeDropdownChip` + `showGlazePickerSheet` (`list_controls.dart`), or `MenuSelectorItem` inside a `MenuGroup` | |
| A hand-built list screen with folders, filters, sort, drag order, multi-select and an inline editor | `GlazeListScreen` + `GlazeListBody` (`glaze_list_screen.dart`) | The pattern the Presets list set, shared by Regex, Lorebooks and Personas. Rows run edge to edge (`menuRowsFlat`), never as cards. Rows in manual order are dragged by the `GlazeDragHandle` at their start (`HandleReorderSliver`, `hold_reorder_list.dart`), so a long press only ever selects; `HoldReorderSliver` (hold and move) remains for grids of rows with no room for a handle. A row is a `GlazeListItem` with `onMenu`: the ⋮ is its only icon button, and `GlazeListBoundMark` beside the name says that something uses the item. An empty list centres its message and add button (`GlazeListBody.empty`) and shows no FAB. The add action is a FAB on phones and a labelled "+ Add" pill in the header on desktop (`SheetViewAction.label`, or `HeaderActionPill` in a header that takes plain widgets); the selection bar floats on phones and stands under the header on desktop. Filter and sort are header actions: `glazeFilterAction`, `glazeSortAction`, or `pickGlazeListSort` from a ⋮ menu; the editor opens in the list's place inside the same sheet (`editing` + `editor*`). Sort and drag order persist through `PresetSortNotifier` with the list's own keys, and `manualOrderAfterDrag` re-anchors a drag made inside a folder or a filter. |
| A hand-rolled "active preset" chip and its picker | `MenuItem` row + `PresetSwitcher.show` (`preset_switcher.dart`) | The preset dropdown, from the LLM API screen. The row names the active preset; the sheet behind it picks another, sorts the list (`PresetSwitcherSort` over `lib/shared/state/preset_sort.dart` — alphabetical / date added / dragged-into-place) and keeps every action in an overflow menu: the list's own (new, import) in the header, a preset's own (export, delete) on its row. A screen using it never grows preset-management rows or loose action buttons of its own. The same rows stand as a column on desktop with `PresetSwitcherList(inSheet: false)` (Setup → Connection). |
| `TextField` | `GlazeTextField` (`glaze_text_field.dart`) standalone, `MenuFieldItem` inside a menu group, `GenericEditor` for a whole form | |
| A hand-built settings form | `GenericEditor` + `GenericEditorSection` / `GenericEditorField` (`generic_editor.dart`) | Declarative field list (`text` / `number` / `tags` / `textarea` / `select` / `switch` / `greeting_list` / `info`), renders as `MenuGroup`s, debounced save. |
| A full-screen text editor route | `FullscreenEditorScreen.show` (`fullscreen_editor.dart`) | |
| `SnackBar` | `GlazeToast.show` (`glaze_toast.dart`) | Overlay-based, so it survives a popped route. `showWithoutContext` exists for background work. A notice that stays until something is done draws its own content on `ToastSurface` (`SyncNoticePill`). |
| `AlertDialog` for a failure | `GlazeErrorDialog.show` (`glaze_error_dialog.dart`) or `GlazeErrorBlock` (`glaze_error_block.dart`) | Dialog when the error interrupts; inline block when the failure should stay on screen next to the action that caused it. |
| `AlertDialog` for a confirm | `GlazeBottomSheet.show` with `bigInfo` + destructive/cancel `items` | The app confirms in sheets, not dialogs. |
| `BottomNavigationBar` / `NavigationBar` | `GlassNavBar` (`glass_nav_bar.dart`) | Shell only. |
| A `Tooltip` explaining a term | `HelpTip` (`help_tip.dart`) | Opens the glossary at that term, and respects the `hideTooltips` setting. |
| `AnimatedDefaultTextStyle` on a counter | `RollingNumber` (`rolling_number.dart`) | |
| A raw `Scrollbar` / overscroll glow | Nothing — `GlazeScrollBehavior` (`stretch_overscroll.dart`) is applied app-wide | Do not re-add the framework stretch indicator: it renders through an offscreen layer, which kills every `BackdropFilter` inside the scroll view for the duration of the stretch. |

Supporting pieces you normally get for free (via the widgets above) but may
need directly: `GlazeBackground`, `TopEdgeBlur`, `NoiseOverlay`,
`GlowInkWell` / `GlowRippleOverlay`, `FilterSheet`, `ImageViewer`,
`FolderNameDialog`, `ConnectionSection` and friends, `GlazeSwitch` (the
accent-tinted switch `MenuSwitchItem` uses, for the rare toggle outside a menu
row), and the `InlineMd` renderers in `colored_markdown.dart`.

## Which sheet

Both are correct Glaze chrome; they solve different shapes.

**`GlazeBottomSheet.show`** — a menu or a short form. You hand it declarative
content (`items`, `cardItems`, `sessionItems`, `bigInfo`,
`input`) or a `child`, and it renders a glass sheet with a handle, an optional
title header, and its own scroll view. Height follows the content up to 95 %.

Because its body is a `SingleChildScrollView`, `child` is laid out with an
**unbounded height** — anything needing a bounded viewport (`Expanded`,
`TabBarView`, a nested `ListView`) does not belong here.

**`SheetView`** — a screen-like sheet. Draggable between ~85 % and full height,
its own header with back button, `actions`, and a `headerBottom` slot for a tab
strip; the body gets a bounded height and the header height is handed down as
`MediaQuery.padding.top`. Present it yourself:

```dart
showModalBottomSheet<void>(
  context: context,
  useRootNavigator: true,
  isScrollControlled: true,
  backgroundColor: Colors.transparent,
  builder: (_) => MySheet(...),
);
```

The same widget also renders as a full-screen route (it detects whether it is
inside a `ModalBottomSheetRoute`), which is why sheets and pushed sub-screens
share one class.

### On desktop

Nothing floats there. Which call to use:

- **`openDocked(context, 'view-id')`** or `goOrDock` for a page with an id in
  `dockedViews` (`shell/desktop/workspace/docked_pages_provider.dart`). It
  stands beside the Settings or preset list, beside the chat, or over the page
  it came from. It returns false on phones, where the caller opens the route or
  the sheet.
- **`showGlazeSheet` / `showGlazePage`** for everything else. On desktop they
  open as a page in place, with an arrow back.
  `windowFills: true` gives a page with a wide layout of its own all the room.
- **`showGlazeSheet(windowDialog: true)`** only for a quick pick that closes
  on choice: a fixed dialog in the middle of a dimmed page.

To leave from inside a screen, call `closeSheet(context)`: it works for a sheet,
a docked page and a route alike.

### The header

`SheetView` and `GlazeScaffold` draw the same flat header: page background, plain
arrow, actions in the normal text colour. A page's title is 22 and a sheet's 18,
so a title with a help button beside it is a `HeaderTitle` (`header_title.dart`),
which takes the size of the header it is in. Never style a title by hand.

On a page the body stops at 900 (`ContentWidth`), or at the width the desktop
layout gives a docked page (`PaneContent`), while the header runs across. A
screen with its own wide layout passes `maxBodyWidth: double.infinity`.

A settings page or an editor beside its list fills the room instead. Its groups
go into `GroupColumns` (`group_columns.dart`), which puts them in two columns
from 960 wide; `GroupColumns.inList` does so inside a `ListView` and leaves
phones alone. `firstColumn` says how many groups stand on the left where
balancing them by height would split what belongs together. Then add the page's id to `_fillingViews` in
`docked_page_frame.dart`. A preview that stays put while its settings scroll
uses `PreviewBesideGroups`.

### The header inset

`SheetView` reports its measured header height through
`MediaQuery.padding.top`, and paints a blurred, surface-tinted strip
(`TopEdgeBlur`) that tall over the top of the body. **A scrollable body must
consume that padding**, or its first card sits under the strip and reads as a
pale veil across the content:

```dart
ListView(
  padding: EdgeInsets.fromLTRB(
    0,
    MediaQuery.paddingOf(context).top + 12,
    0,
    MediaQuery.paddingOf(context).bottom + 24,
  ),
  ...
)
```

The bottom padding is the nav-bar / keyboard inset, delivered the same way so
list rows scroll *behind* the nav bar while the last row rests above it.

That inset is deliberately **stable**: the status-bar pad the sheet fades in as
it approaches fullscreen is applied as an outer inset, not folded into the
`MediaQuery`. A `MediaQuery` that moved with the sheet rebuilt every body that
reads it, once per frame of a resize — for a big eagerly-built form that is a
whole widget tree per frame. Keep it that way: nothing that animates belongs in
the inset the body reads.

### The keyboard

A `SheetView` answers the on-screen keyboard by **tracking the inset**: it grows
by exactly what the keyboard covers (never past fullscreen) and shrinks back as
the keyboard retracts, so the visible body stays the same size and the sheet
never runs a height animation of its own alongside the system's. Dragging the
sheet, or tapping the handle, hands that lift over to the sheet's own height —
from then on the gesture moves it 1:1 and the height survives the keyboard
going away.

Do not add a second keyboard response inside a body: `SheetView` already pads
the whole body above the keyboard, so a body that insets itself by
`MediaQuery.viewInsetsOf(context).bottom` double-counts it.

## Colours

- The built-in appearance uses `surface` for the page, `surfaceContainer`
  for cards, and `surfaceContainerHighest` for inset controls. Use
  `onSurface` and `onSurfaceVariant` for text on these neutrals.
- Use `primary` for accent text on neutral surfaces and `onPrimary` for
  labels on a filled accent. The theme adjusts the displayed accent to meet
  4.5:1 on the neutral surfaces without changing the saved swatch.
- Read the accent from `context.cs`, not from the theme preset: a character's
  profile and chat may be drawn in the accent of its portrait (`CharacterColors`).
  Something handed to the desktop page header is drawn outside that
  theme and has to bring its color along.
- Use the radius constants in `lib/shared/theme/ui_scale.dart` for
  controls (10), cards (16), and sheets (22). `GlassSurface` applies the
  preset's corner scale itself. Use `context.glazeBorderRadius` when painting
  a corner outside it.
- Always through `context.cs` (`ColorScheme`) or `context.colors`
  (`GlazeColors` theme extension) from `lib/shared/theme/app_colors.dart`.
- Never a literal that duplicates a token: `context.cs.outlineVariant`, not
  `Colors.white.withValues(alpha: 0.1)`; `context.cs.primary`, not a hex.
- Literal accent colours are acceptable for **semantic status** that has no
  token — green "active", orange "needs rebuild", amber "generating", red
  "destructive". Hoist them to file-level `const` rather than repeating the hex
  inline.
- `Colors.green` / `Colors.orange` / `Colors.redAccent` &co are Material's
  palette, not Glaze's. Prefer explicit `Color(0xFF…)` constants so the accent
  is deliberate and greppable.

## Performance notes

`GlassSurface` draws a solid fill in the built-in appearance, including
Material You. Transparent accent tints are composited onto the card color.
An imported glass theme can still create a `BackdropFilter` unless battery
saver is on.

- Fine for structural chrome: a hero card, a toolbar tile, a section container,
  an empty-state box — a handful per screen.
- **Not** fine per row of a long list. A blur pass on each of fifty cards (and
  three chips inside each) is a real frame cost. List rows in this codebase use
  `Material` + `InkWell` over a `DecoratedBox` instead — see `GlazeSessionRow`
  and `_CardRow` in `glaze_bottom_sheet.dart`.

Same reasoning applies to `NoiseOverlay` and `GlowRippleOverlay`: they are
already inside `GlassSurface`, so do not stack another copy on top.

`TopEdgeBlur` paints a scrim over the body in the built-in appearance.
With a glass theme and blur enabled, it captures the top strip when the
content changes. Use `--dart-define=NO_EDGE_BLUR=true` to compare scrolling
performance with the capture disabled.

## Adding to the kit

Follow `docs/CODE_STYLE.md` § *UI Files*: a private helper widget belongs next
to its screen. Promote it to `lib/shared/widgets/` only once a **second**
screen needs it. A widget used by one feature but shared by several files
inside it goes in that feature's own folder — e.g.
`lib/features/chat/widgets/memory/memory_books_controls.dart`.

When you do promote one, name it `glaze_*.dart` / `Glaze*` if it is a general
primitive, and give it a doc comment saying what it replaces and why.

## Related

- `docs/CODE_STYLE.md` — when to split a UI file, what to extract from it.
- `docs/ARCHITECTURE.md` § 7 — the theme-preset system `GlassSurface` reads.
- `CLAUDE.md` § Theme, § Navigation — colour/theme file locations and the
  explicit-back-button rule for sub-screens.
