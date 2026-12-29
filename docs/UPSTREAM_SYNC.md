# Glaze-R upstream sync log

Use the [implementation plan](plans/GLAZE_R_UPSTREAM.md) for the next task and handoff. This log tracks individual changes across releases. A reviewed change can still be pending.

**Reviewed through 2026-12-29** · [Glaze main at 2a48296e](https://github.com/hydall/Glaze/commit/2a48296e) · PRs #928–#984 (51 merged, 4 closed without merge). Compared with Gokko `main` after [#176](https://github.com/RafiHDW/Gokko/pull/176).

Earlier pass: through 2026-12-14 · [Glaze main at f84e68de](https://github.com/hydall/Glaze/commit/f84e68de846f49cc5fca6f7886db15feb0d2110c) · PRs #896–#923 (25 merged, 3 closed without merge). The shared ancestor was #893. Glaze-R already adapted #895. The comparison used [Glaze-R after K7](https://github.com/RafiHDW/Gokko/pull/34) at `8e8d045d`.

## Decisions

Port means start from the upstream patch. Adapt means retain selected behavior in the fork. Covered points to a replacement. Watch records an unresolved idea. A dash in the commit column means the PR did not merge. The last column tracks work in Glaze-R.

| Glaze PR | Main commit | Decision | Batch | Scope or reason | Glaze-R status |
|---|---|---|---|---|---|
| [#895](https://github.com/hydall/Glaze/pull/895) | fe3480e9 | Adapt | Baseline | Chat time while open, excluding the removed extension scheduler | Merged [#11](https://github.com/RafiHDW/Gokko/pull/11) |
| [#896](https://github.com/hydall/Glaze/pull/896) | ff4571ad | Skip | — | Image generation was removed | — |
| [#897](https://github.com/hydall/Glaze/pull/897) | 3d769bb4 | Port | U1a | Keep the caret visible without Android window jumps | Merged at `3ab9344f` in [Glaze-R #36](https://github.com/RafiHDW/Gokko/pull/36) |
| [#898](https://github.com/hydall/Glaze/pull/898) | 83c35164 | Port | U2a | Offer Hub notifications for file imports | Merged at `1564c6bd` in [Glaze-R #40](https://github.com/RafiHDW/Gokko/pull/40) |
| [#899](https://github.com/hydall/Glaze/pull/899) | f9411c25 | Port | U2a | Clarify update consent after #898 | Merged at `1564c6bd` in [Glaze-R #40](https://github.com/RafiHDW/Gokko/pull/40) |
| [#900](https://github.com/hydall/Glaze/pull/900) | d43f3c3b | Port | U1b | Fit memory to the visible history window | Merged at `d9a1473c` in [Glaze-R #37](https://github.com/RafiHDW/Gokko/pull/37) |
| [#901](https://github.com/hydall/Glaze/pull/901) | 82db7e1d | Port | U1a | Keep the editor full height after #897 | Merged at `3ab9344f` in [Glaze-R #36](https://github.com/RafiHDW/Gokko/pull/36) |
| [#902](https://github.com/hydall/Glaze/pull/902) | d320c68a | Adapt | K8 | Lorebook search, settings and multi-select without vectors | Merged at `7f02712e` in [#46](https://github.com/RafiHDW/Gokko/pull/46) |
| [#903](https://github.com/hydall/Glaze/pull/903) | 60dfa63c | Adapt | K8 | Theme folders, filters, search and multi-select | Merged at `7f02712e` in [#46](https://github.com/RafiHDW/Gokko/pull/46) |
| [#904](https://github.com/hydall/Glaze/pull/904) | 6d8c74f6 | Adapt | U4a | Sync usage totals and add a device picker | Merged at `c51ad52e` in [Glaze-R #45](https://github.com/RafiHDW/Gokko/pull/45) |
| [#905](https://github.com/hydall/Glaze/pull/905) | 5eae0da6 | Port | U1c | Explain Chub access restrictions | Merged at `13f085ae` in [Glaze-R #38](https://github.com/RafiHDW/Gokko/pull/38) |
| [#906](https://github.com/hydall/Glaze/pull/906) | 45ee928c | Port | U1a | Copy stored text before display transformations | Merged at `3ab9344f` in [Glaze-R #36](https://github.com/RafiHDW/Gokko/pull/36) |
| [#907](https://github.com/hydall/Glaze/pull/907) | 3ae54f73 | Port | U2b | Resolve plugin assets in CSS | Merged at `e50ba2cd` in [Glaze-R #41](https://github.com/RafiHDW/Gokko/pull/41) |
| [#908](https://github.com/hydall/Glaze/pull/908) | 31a0c5dc | Port | U1b | Respect Unicode mode in regex scripts and lore keys | Merged at `d9a1473c` in [Glaze-R #37](https://github.com/RafiHDW/Gokko/pull/37) |
| [#909](https://github.com/hydall/Glaze/pull/909) | 8b77b75e | Port | U2b | Deliver plugin events on the shared page | Merged at `e50ba2cd` in [Glaze-R #41](https://github.com/RafiHDW/Gokko/pull/41) |
| [#910](https://github.com/hydall/Glaze/pull/910) | d84ec427 | Port | U2b | Pass measured safe insets to panels | Merged at `e50ba2cd` in [Glaze-R #41](https://github.com/RafiHDW/Gokko/pull/41) |
| [#911](https://github.com/hydall/Glaze/pull/911) | — | Covered | U3a | Closed, conditional macro support included in #914 | Merged through Glaze-R #42 at `1f5cd5cd` |
| [#912](https://github.com/hydall/Glaze/pull/912) | 839c0f7f | Adapt | U3b | Allow bounded plugin context after history | Merged at `3600b2f0` in [Glaze-R #43](https://github.com/RafiHDW/Gokko/pull/43) |
| [#913](https://github.com/hydall/Glaze/pull/913) | f0bca7ef | Adapt | K8 | Show detected network hosts and review permissions | Merged at `7f02712e` in [#46](https://github.com/RafiHDW/Gokko/pull/46) |
| [#914](https://github.com/hydall/Glaze/pull/914) | 66705786 | Adapt | U3a | SillyTavern variables, operators and conditional whitespace | Merged at `1f5cd5cd` in [Glaze-R #42](https://github.com/RafiHDW/Gokko/pull/42) |
| [#915](https://github.com/hydall/Glaze/pull/915) | 12cb47bd | Adapt | K8 | Update original contributor credits in About | Merged at `7f02712e` in [#46](https://github.com/RafiHDW/Gokko/pull/46) |
| [#916](https://github.com/hydall/Glaze/pull/916) | 35a64ffa | Skip | — | Upstream website credits only | — |
| [#917](https://github.com/hydall/Glaze/pull/917) | cf62ca29 | Port | U2b | Preserve custom Tavo event payloads | Merged at `e50ba2cd` in [Glaze-R #41](https://github.com/RafiHDW/Gokko/pull/41) |
| [#918](https://github.com/hydall/Glaze/pull/918) | — | Covered | U2b | Closed, replaced by #922 | — |
| [#919](https://github.com/hydall/Glaze/pull/919) | 65652ab9 | Adapt | U4b | Fit names in the redesigned grid and profile | Merged at `fd735b52` in [Glaze-R #44](https://github.com/RafiHDW/Gokko/pull/44) |
| [#920](https://github.com/hydall/Glaze/pull/920) | 8ab0ff96 | Port | U1d | Show edits immediately and recover failed writes | Merged at `4950b849` in [Glaze-R #39](https://github.com/RafiHDW/Gokko/pull/39) |
| [#921](https://github.com/hydall/Glaze/pull/921) | — | Covered | C1 | Closed without merge, replaced by #928 | Merged at `eb3d2a7d` in [#178](https://github.com/RafiHDW/Gokko/pull/178) |
| [#922](https://github.com/hydall/Glaze/pull/922) | 74aed38d | Port | U2b | Handle fractional viewport widths after #917 | Merged at `e50ba2cd` in [Glaze-R #41](https://github.com/RafiHDW/Gokko/pull/41) |
| [#923](https://github.com/hydall/Glaze/pull/923) | 8de35403 | Port | U1c | Read Janitor lore from the latest user turn | Merged at `13f085ae` in [Glaze-R #38](https://github.com/RafiHDW/Gokko/pull/38) |
| [#928](https://github.com/hydall/Glaze/pull/928) | e362d6a6 | Port | C1 | Keep the chat still while the edit caret is dragged; also settles #921 | Merged at `eb3d2a7d` in [#178](https://github.com/RafiHDW/Gokko/pull/178) |
| [#930](https://github.com/hydall/Glaze/pull/930) | fcf3d665 | Port | C1 | Keep the chat still when a sheet over it opens the keyboard | Merged at `eb3d2a7d` in [#178](https://github.com/RafiHDW/Gokko/pull/178) |
| [#931](https://github.com/hydall/Glaze/pull/931) | 38561fee | Port | C2 | Keep "send empty blocks" from imported presets; scroll while a block is dragged | Merged at `56b4c037` in [#180](https://github.com/RafiHDW/Gokko/pull/180) |
| [#932](https://github.com/hydall/Glaze/pull/932) | a4c3d977 | Skip | — | Too minor | — |
| [#934](https://github.com/hydall/Glaze/pull/934) | 4f27837b | Port | C3 | Follow 307/308 redirects that stay on the same server | Merged at `f1d0edeb` in [#179](https://github.com/RafiHDW/Gokko/pull/179) |
| [#935](https://github.com/hydall/Glaze/pull/935) | e158e723 | Skip | — | Too minor | — |
| [#936](https://github.com/hydall/Glaze/pull/936) | 8d895a76 | Port | C1 | Back clears the message selection first; show extra request parameters | Merged at `eb3d2a7d` in [#178](https://github.com/RafiHDW/Gokko/pull/178), Merged at `f1d0edeb` in [#179](https://github.com/RafiHDW/Gokko/pull/179) |
| [#937](https://github.com/hydall/Glaze/pull/937) | 0d6b1e02 | Port | C2 | Count only enabled regex scripts | Merged at `56b4c037` in [#180](https://github.com/RafiHDW/Gokko/pull/180) |
| [#938](https://github.com/hydall/Glaze/pull/938) | 755cb239 | Adapt | C4 | Gather plugin buttons under one, drawn in the theme's colours; no ExtBlocks page | Shared plugin button on `feat/shared-plugin-button`, waiting for a look at the pictures |
| [#939](https://github.com/hydall/Glaze/pull/939) | e5db50d0 | Watch | — | Show public Janitor lorebooks open when there are no closed ones; minor | — |
| [#940](https://github.com/hydall/Glaze/pull/940) | d67e4e7e | Covered | — | Send button taps already register at the edge | — |
| [#941](https://github.com/hydall/Glaze/pull/941) | — | Covered | C4 | Closed, replaced by #944 | — |
| [#942](https://github.com/hydall/Glaze/pull/942) | c76118b7 | Port | C4 | Show plugins every lorebook a chat uses | Merged at `1357b883` in [#182](https://github.com/RafiHDW/Gokko/pull/182) |
| [#943](https://github.com/hydall/Glaze/pull/943) | f887dc11 | Adapt | C3 | Say which field a refused request got wrong; without Naistera's limit for negative prompts | Merged at `f1d0edeb` in [#179](https://github.com/RafiHDW/Gokko/pull/179) |
| [#944](https://github.com/hydall/Glaze/pull/944) | b97f4d1a | Adapt | C4 | Share Tavo plugin variables with the chat, without ExtBlocks | Merged at `076fdedf` in [#183](https://github.com/RafiHDW/Gokko/pull/183) |
| [#945](https://github.com/hydall/Glaze/pull/945) | c36ef200 | Adapt | C4 | Follow-up to #942 and #944 | Merged at `1357b883` in [#182](https://github.com/RafiHDW/Gokko/pull/182), Merged at `076fdedf` in [#183](https://github.com/RafiHDW/Gokko/pull/183) |
| [#946](https://github.com/hydall/Glaze/pull/946) | 54b71c4d | Covered | — | Tapping a notification of the open chat already leaves it as it is | — |
| [#947](https://github.com/hydall/Glaze/pull/947) | d4e23967 | Port | C4 | Keep Tavo plugins' big global variables | Merged at `076fdedf` in [#183](https://github.com/RafiHDW/Gokko/pull/183) |
| [#948](https://github.com/hydall/Glaze/pull/948) | e6e450fa | Skip | — | ExtBlocks was removed | — |
| [#949](https://github.com/hydall/Glaze/pull/949) | ac7a25d1 | Covered | — | The chat already follows the UI font file | — |
| [#950](https://github.com/hydall/Glaze/pull/950) | eafae289 | Port | C5 | Do not report the restart after an update as a crash | Merged at `9f8b1da8` in [#185](https://github.com/RafiHDW/Gokko/pull/185) |
| [#951](https://github.com/hydall/Glaze/pull/951) | 9e989aef | Port | C1 | Drop a stale keyboard gap; keep the chat still while selecting in an edit | Merged at `eb3d2a7d` in [#178](https://github.com/RafiHDW/Gokko/pull/178) |
| [#952](https://github.com/hydall/Glaze/pull/952) | a7afc0a5 | Covered | — | Dialogue colouring already has a switch | — |
| [#953](https://github.com/hydall/Glaze/pull/953) | ed1c8512 | Adapt | C4 | Switches for the shared plugin button | Shared plugin button on `feat/shared-plugin-button`, waiting for a look at the pictures |
| [#954](https://github.com/hydall/Glaze/pull/954) | 296aa8bb | Watch | — | Provider picker with Google Vertex; the main providers are covered, Vertex is not | — |
| [#955](https://github.com/hydall/Glaze/pull/955) | 21a556aa | Port | C6 | Keep tags out of the words NovelAI draws | Merged at `734137e5` in [#184](https://github.com/RafiHDW/Gokko/pull/184) |
| [#956](https://github.com/hydall/Glaze/pull/956) | 1b243407 | Skip | — | Embeddings were removed | — |
| [#957](https://github.com/hydall/Glaze/pull/957) | c7becf7b | Skip | — | Embeddings were removed | — |
| [#958](https://github.com/hydall/Glaze/pull/958) | d4001117 | Covered | — | The Pictures services already handle the main point | — |
| [#959](https://github.com/hydall/Glaze/pull/959) | 1c1456c2 | Skip | — | Extra tuning options | — |
| [#960](https://github.com/hydall/Glaze/pull/960) | fa3f85fd | Adapt | C6 | Send NovelAI every character apart from the scene | Merged at `734137e5` in [#184](https://github.com/RafiHDW/Gokko/pull/184) |
| [#961](https://github.com/hydall/Glaze/pull/961) | e4ace233 | Covered | — | Gokko has its own "Never spend Anlas" | — |
| [#962](https://github.com/hydall/Glaze/pull/962) | b7fc8eac | Port | C5 | Keep large restores within memory and storage | Merged at `cc802cf7` in [#181](https://github.com/RafiHDW/Gokko/pull/181) |
| [#963](https://github.com/hydall/Glaze/pull/963) | 19d4e4eb | Covered | — | The Pictures services already handle the main point, or are not affected | — |
| [#964](https://github.com/hydall/Glaze/pull/964) | 2168698b | Watch | — | References per character and persona; Gokko sends only the avatar | — |
| [#965](https://github.com/hydall/Glaze/pull/965) | 6e3f839e | Port | C1 | Regex depth in the chat; taps and links inside regex cards | Merged at `adabdf2f` in [#177](https://github.com/RafiHDW/Gokko/pull/177) |
| [#966](https://github.com/hydall/Glaze/pull/966) | bf8dd186 | Port | C5 | Dead sheet buttons over the chat and a stuck keyboard on iOS | Merged at `6aa0bc48` in [#186](https://github.com/RafiHDW/Gokko/pull/186) |
| [#967](https://github.com/hydall/Glaze/pull/967) | 05df3d15 | Covered | — | The Pictures services already handle the main point, or are not affected | — |
| [#968](https://github.com/hydall/Glaze/pull/968) | 37ee733e | Skip | — | Named picture presets | — |
| [#969](https://github.com/hydall/Glaze/pull/969) | 4dc12d18 | Adapt | C4 | Keep plugin buttons under the shared one | Shared plugin button on `feat/shared-plugin-button`, waiting for a look at the pictures |
| [#970](https://github.com/hydall/Glaze/pull/970) | — | Covered | — | Closed, folded into other picture PRs; not needed here | — |
| [#971](https://github.com/hydall/Glaze/pull/971) | 8873bc89 | Covered | — | The Pictures services already handle the main point, or are not affected | — |
| [#972](https://github.com/hydall/Glaze/pull/972) | 62873d86 | Covered | — | The Pictures services already handle the main point, or are not affected | — |
| [#973](https://github.com/hydall/Glaze/pull/973) | 570efc38 | Watch | — | Follow-up to #964 | — |
| [#974](https://github.com/hydall/Glaze/pull/974) | c116a55f | Covered | — | The Pictures services already handle the main point, or are not affected | — |
| [#975](https://github.com/hydall/Glaze/pull/975) | f4d96225 | Skip | — | ExtBlocks was removed | — |
| [#976](https://github.com/hydall/Glaze/pull/976) | — | Skip | — | Closed; one more provider, not needed | — |
| [#977](https://github.com/hydall/Glaze/pull/977) | be336411 | Covered | — | The Pictures services already handle the main point, or are not affected | — |
| [#978](https://github.com/hydall/Glaze/pull/978) | 973241cd | Skip | — | Extra tuning options | — |
| [#979](https://github.com/hydall/Glaze/pull/979) | f33c644a | Covered | — | The Pictures services already handle the main point, or are not affected | — |
| [#980](https://github.com/hydall/Glaze/pull/980) | — | Covered | — | Closed, replaced by #984 | — |
| [#981](https://github.com/hydall/Glaze/pull/981) | 102d6466 | Covered | — | The Pictures services already handle the main point, or are not affected | — |
| [#982](https://github.com/hydall/Glaze/pull/982) | 7a33cbb1 | Adapt | C6 | Try the other ways a custom address takes the avatar | Merged at `734137e5` in [#184](https://github.com/RafiHDW/Gokko/pull/184) |
| [#983](https://github.com/hydall/Glaze/pull/983) | 678ee237 | Skip | — | Comic pages | — |
| [#984](https://github.com/hydall/Glaze/pull/984) | bf8a64d2 | Covered | — | The Pictures services already handle the main point, or are not affected | — |

## Next review

1. Fetch both main branches. Compare the last reviewed commit with the new upstream tip using `git log --first-parent --oneline 2a48296e..upstream/main`. Move this checkpoint with every pass.
2. Check [all PR states](https://github.com/hydall/Glaze/pulls?q=is%3Apr+sort%3Aupdated-desc) since the review, including older PRs that merged late, reopened or were replaced. Check direct commits too. PR numbers alone miss those changes.
3. Compare each change with current Glaze-R behavior, open PRs and prior ports. Squash merges change commit IDs. Record the reason for skipped changes and link replacements.
4. Append new rows, update reopened items and advance the review date and commit together. Keep pending and deferred rows until resolved. Schedule new work separately from the current batch.
5. For active ports record the branch or linked Glaze-R PR. Confirm the squash merge on origin before recording Merged. Reconcile any stale rows in the next PR and preserve the original source links.
