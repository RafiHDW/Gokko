# Bug audit: chat, generation, prompt, memory, summaries

- **Date:** 2026-12-22, on `main` at `da248fb0`.
- **Scope:** Dart side of `lib/features/chat/`, `lib/core/llm/`, `lib/features/memory/`, and the Studio files. The WebView's JavaScript belongs to another audit.
- **Nature:** read-only. No app code or test was changed.

## How findings were checked

- **Confirmed (test)** — a temporary test reproduced it. Chat tests drove the real `ChatNotifier` against an in-memory database and a fake local model server; transport and memory tests called the real classes. All temporary tests were removed afterwards.
- **Confirmed (code)** — follows directly from the cited code, but was not run.
- **Suspected** — the code allows it; whether users hit it is not established.

Nothing was tested in the running app, on a phone, or against a real provider. Line numbers are from the commit above.

Sizes: **S** under half a day, **M** about a day, **L** several days.

## Summary

| # | What the user sees | Size | Status |
|---|---|---|---|
| 1 | Switching chats during a reply throws you back, or loses the reply | M | Fixed |
| 2 | A preset linked to a chat or character is shown but not used | S | Fixed |
| 3 | A network drop deletes the text already received | M | Fixed |
| 4 | Some characters randomly do not answer | S | Fixed |
| 5 | Deleting one old message switches off every later memory | M | Fixed |
| 6 | Rebuilding the chat mid-reply (author's note, rename, sync) loses the reply | M | Fixed |
| 7 | Garbled letters in Claude, Gemini and Responses replies | S | Fixed |
| 8 | Provider errors become empty or cut-off replies | M | Fixed |
| 9 | Deleting a message during a reply leaves the chat stuck | S | Fixed |
| 10 | Error bubbles are sent to the model as the character's words | S | Fixed |
| 11 | Memory settings do not reach other chats | M | Fixed |
| 12 | Scrolled-up history collapses when the reply ends | S | Fixed |
| 13 | The word "think" disappears from replies | S | Fixed |
| 14 | A failed "write for me" says nothing | S | Fixed |
| 15 | Auto-summary can bill again every turn without telling anyone | M | Fixed |
| 16 | An open Memory panel can bring back removed memories | M | Fixed |
| 17 | Auto memory drafts past the first batch wait forever | S | Fixed |
| 18 | Smaller items | S each | Fixed |
| 19 | About 25,000 lines of unreachable upstream code | L | Fixed, tables kept |

## Findings

### 1. Switching chats during a reply throws you back, or loses the reply

- **User sees:** They open another chat with the same character while a reply is streaming. When the reply ends, the screen jumps back to the first chat. If they send something in the second chat first, the first chat's reply is never saved, although the provider still generated it.
- **Trigger:** Send in chat A, use the session picker to open chat B, then wait, or send in B.
- **Cause:** `ChatNotifier` is keyed by character, not by chat, so both chats share one state and one generation slot. `ChatSessionController.switchSession` and `createNewSession` (`lib/features/chat/controllers/chat_session_controller.dart:29`, `:58`) replace the state but leave the running generation in charge. The pipeline then publishes its result without checking which chat is on screen (`lib/features/chat/services/generation_pipeline.dart:268`). A send in B takes a new generation id (`lib/features/chat/abort_handler.dart:61`), which makes A's result count as superseded. `setCancelToken` (`:82`) overwrites A's token without cancelling it.
- **Callers:** `lib/features/chat/services/drawer_item_launcher.dart:186`, `lib/features/chat/chat_screen.dart:342`, `lib/features/chat/chat_actions_service.dart:95`, `lib/features/plugins/runtime/api/chats_api.dart:215`.
- **Fix:** Stop the reply on switch and keep its partial text, using the same path as the Stop button. The nicer but larger option is to let it finish and save it to chat A without publishing it. Either way, guard every publish with a session id check, and cancel the old token when a new one is set.
- **Size:** M
- **Status:** Fixed on 2026-12-22. Opening another chat stops the reply and keeps its partial text in its own chat. Was: Confirmed (test). Both outcomes reproduced: the jump back, and chat A stored without its reply. The fake server saw no sign of A's request being closed, but that signal is weak.

### 2. A preset linked to a chat or character is shown but not used

- **User sees:** The chat shows preset "X" as active, and the token count uses X, but replies are generated with the global preset. Once a link exists, picking a preset in the chat's quick switcher changes only the display.
- **Trigger:** Link a preset to a chat or character that differs from the global one, then send.
- **Cause:** `PromptPayloadBuilder._resolveOrdinaryPreset` (`lib/core/llm/prompt_payload_builder.dart:554`) reads only the global active preset. The UI and `lib/core/llm/prompt_inputs_collector.dart` use `getEffectivePreset` (`lib/core/state/preset_resolution.dart:14`), which honours links. The quick switcher writes a chat link when one exists (`lib/features/chat/widgets/chat_quick_switchers.dart:89`). The preset's regexes have the same flaw (`lib/core/state/active_regex_provider.dart:41`), and `lib/features/chat/widgets/prompt_preview_screen.dart:133` previews through the wrong path too.
- **Fix:** Resolve through `getEffectivePreset` with the character and session ids in the builder, and make the active-regex provider take the chat into account. When the active preset was deleted, fall back instead of sending without one.
- **Size:** S (the regex provider needs a per-chat key, which is most of the work)
- **Status:** Fixed on 2026-12-22, including the regexes, the prompt preview and the deleted-preset fallback. Was: Confirmed (test) for the request. The UI resolved the linked preset while the request carried the global one's text. The regex and deleted-preset parts are Confirmed (code).

### 3. A network drop deletes the text already received

- **User sees:** A long reply is nearly done, the connection drops, and all of it is replaced by `HttpException: Connection closed while receiving data, uri = …`. The opposite also happens: a connection that closes cleanly too early leaves a cut-off reply that looks finished.
- **Trigger:** Lose the connection while a reply streams.
- **Cause:** The error handler in `lib/features/chat/services/stream_generation_service.dart:587-656` writes only the error text and ignores the text collected so far. Stop does keep partial text. For the clean close, `lib/core/llm/transport/openai_chat_transport.dart:415` treats a stream without `[DONE]` as complete.
- **Fix:** On error, save the partial text as the reply and show the error as a notice on it, with Continue and Regenerate available. Mark replies that ended without a finish signal as possibly incomplete. Replace raw exception text with a readable message.
- **Size:** M
- **Status:** Fixed on 2026-12-22. The text stays as the reply, with the error as a notice under it. A clean early close is marked as possibly incomplete. Was: Confirmed (test) for the dropped connection. The clean close was Confirmed (code).

### 4. Some characters randomly do not answer

- **User sees:** They send a message and nothing happens: no reply, no error, no spinner.
- **Trigger:** Chat with a card whose `talkativeness` extension is a number below 1.0. The value survives import, so such cards bring it with them. At 0.5, about half of all sends get no reply.
- **Cause:** `lib/features/chat/chat_provider.dart:735-745` rolls against `talkativeness` in ordinary one-to-one chats. SillyTavern uses that value for group chats only. A text value (`"0.5"`) is ignored here, so not every imported card is affected. The same branch also writes back an older copy of the chat state.
- **Fix:** Remove the roll. Keep the field on the card so exports stay compatible.
- **Size:** S
- **Status:** Fixed on 2026-12-22. The field stays on the card. Was: Confirmed (test). At 0.0 no request was sent and no message or error appeared.

### 5. Deleting one old message switches off every later memory

- **User sees:** They delete one message near the start of a long chat. The character then forgets everything summarized after that point. The dialog only warns about entries "tied to those messages".
- **Trigger:** Delete any message that is older than existing memory entries.
- **Cause:** `planDeleteMessages` (`lib/features/chat/chat_message_service.dart:163-168`) builds a set of all messages from the deleted one onward, and `commitDeleteMessages` passes that set to `memoryBookRepo.deleteForMessages` instead of the messages actually deleted. The repository (`lib/core/db/repositories/memory_book_repo.dart:485`) marks matching entries invalid, and removes older-format entries completely. The planner still counts invalid entries as covering their messages (`lib/core/llm/memory_draft_planner.dart:49-54`), so they are never summarized again. The wider set came with `b6ed14a8`, meant for the Ledger feature that has since been removed.
- **Fix:** Pass only the deleted ids to the memory book. Make the planner skip invalid entries when it works out coverage. Add a one-time repair, or a "restore" action, for entries already invalidated whose source messages still exist unchanged.
- **Size:** M with the repair, S without
- **Status:** Fixed on 2026-12-22. Memories already switched off come back when their chat is opened, if every source message is still there with the same text. Older-format entries were deleted outright and cannot be restored, and a pending draft that was marked for regeneration still has to be regenerated by hand. Was: Confirmed (test). In a 40-message chat, deleting message 3 took usable memories from 3 to 0.

### 6. Rebuilding the chat mid-reply loses the reply

- **User sees:** While a reply streams, they save or toggle the author's note, rename a chat, or delete another chat of that character. The typing bubble disappears and the reply never arrives.
- **Trigger:** Any of those actions during a reply. A cloud sync pull finishing during a reply does the same with no user action.
- **Cause:** These paths call `ref.invalidate(chatProvider(...))`, which rebuilds the notifier. The rebuilt state says nothing is generating, and the pipeline holds the old `Ref`, so its checks (`lib/features/chat/services/generation_pipeline.dart:210`) drop the finished reply silently.
- **Places:** `lib/features/chat/widgets/authors_note_sheet.dart:48`, `:171`; `lib/features/chat_history/chat_history_actions.dart:103`; `lib/features/chat_history/chat_history_provider.dart:260`; `lib/features/chat/chat_actions_service.dart:173`; `lib/features/cloud_sync/services/sync_controller.dart:383`.
- **Fix:** Update the open session in place for author's note and rename. For the rest, skip or delay the rebuild while the character is generating, and make the pipeline save the reply even when it can no longer publish it.
- **Size:** M
- **Status:** Fixed on 2026-12-22. Author's note and rename update the open chat in place, and any other rebuild leaves the reply running. Was: Confirmed (test) by invalidating the provider mid-reply: the finished reply was not on screen or in the database. The individual buttons were not clicked.

### 7. Garbled letters in Claude, Gemini and Responses replies

- **User sees:** `Пр��вет` instead of `Привет`, or `wait ��� no` instead of `wait — no`. Any non-English text, dash, curly quote or emoji can be hit, at random. The damage is saved in the chat.
- **Trigger:** Stream a reply over a Claude, Gemini or OpenAI Responses connection, and have a network chunk end inside a multi-byte character.
- **Cause:** Each chunk is decoded alone with `utf8.decode(chunk, allowMalformed: true)`: `lib/core/llm/transport/anthropic_chat_transport.dart:387`, `gemini_chat_transport.dart:305`, `openai_responses_transport.dart:195`. The ordinary OpenAI transport uses a streaming decoder and is fine.
- **Fix:** Use the streaming `utf8.decoder` in all three.
- **Size:** S
- **Status:** Fixed on 2026-12-22 for all three. Was: Confirmed (test) for Claude and Gemini. Responses is Confirmed (code): it is the same line.

### 8. Provider errors become empty or cut-off replies

- **User sees:** Hitting a rate limit gives an empty bubble. An overloaded Claude saves half a sentence as if it were the full reply. A prompt blocked by Gemini says only "Gemini stream produced no content".
- **Trigger:** The provider reports an error inside a stream that began with status 200.
- **Cause:**
  - OpenAI-style: an `{"error": …}` line has no `choices`, and the parser ignores it (`lib/core/llm/transport/openai_chat_transport.dart:366-384`).
  - Claude: the `error` event is thrown inside the stream listener (`anthropic_chat_transport.dart:446`), where nothing catches it. The text so far is then saved as complete.
  - Gemini: `promptFeedback.blockReason` is never read (`gemini_chat_transport.dart:371`).
  - Responses: failure events are not handled, so they end as "ended without output" (`openai_responses_transport.dart:217-232`).
  - `StreamGenerationService` does not check for an empty reply.
- **Fix:** Turn in-stream errors into the normal error path in each transport, with the provider's own message. Treat an empty reply as an error. Combine with finding 3 so partial text survives.
- **Size:** M
- **Status:** Fixed on 2026-12-22 in all four formats. Was: Confirmed (test) for OpenAI, Claude and Gemini. Responses was Confirmed (code).

### 9. Deleting a message during a reply leaves the chat stuck

- **User sees:** The reply is lost and the chat stays on "generating" until they press Stop.
- **Trigger:** The last message is deleted while the reply streams. The message menu hides Delete during a reply, but the multi-select toolbar does not check, and a confirm dialog opened earlier stays usable. Plugins can also do it.
- **Cause:** The save is refused because its anchor message is gone, which is correct. The pipeline then returns without clearing the generating state (`lib/features/chat/services/generation_pipeline.dart:206-208`, `:490`). `deleteMessages` (`lib/features/chat/controllers/chat_message_ops_controller.dart:352`) has no guard.
- **Fix:** Block deletes during a reply at the controller, or stop the reply first. Always clear the generating state when the save is refused, and tell the user.
- **Size:** S
- **Status:** Fixed on 2026-12-22. Deleting is refused with a message while a reply is written, and a refused save no longer leaves the chat stuck. Was: Confirmed (test) through the notifier. The toolbar route was read in code, not clicked.

### 10. Error bubbles are sent to the model as the character's words

- **User sees:** After an error, later replies can start talking about connections and exceptions. The error text also uses up context.
- **Trigger:** Get an error bubble, then send another message instead of regenerating.
- **Cause:** `lib/core/llm/history_assembler.dart:19` skips hidden and typing messages but not errors. The same goes for the lorebook scanner (`lib/core/llm/lorebook_scanner.dart:103`) and the memory planner (`lib/core/llm/memory_draft_planner.dart:31-35`). A memory draft that covers an error message then gets stuck on "needs regeneration". Summaries already leave errors out.
- **Fix:** Skip error messages in all three places through one shared "belongs in the prompt" check.
- **Size:** S
- **Status:** Fixed on 2026-12-22 with one shared check, `belongsInPrompt`. Continue on an error bubble now asks for the reply again. Was: Confirmed (test) for the request: it contained the exception text as an assistant turn. The other two are Confirmed (code).

### 11. Memory settings do not reach other chats

- **User sees:** They change a memory setting in one chat. The sheet shows the new value in every chat, but other chats keep using the old one.
- **Trigger:** Change, for example, the maximum number of injected memories, then open an older chat.
- **Cause:** Injection reads a per-chat copy of the settings (`lib/core/llm/memory_injection_service.dart:163-241`). The sheet edits the global settings and updates only the open chat's copy (`lib/features/memory/controllers/memory_book_controller.dart:279-296`). Automatic drafts use the copy (`lib/features/chat/services/stages/memory_draft_stage.dart:120`), manual ones the global values.
- **Fix:** Read the global settings everywhere and stop using the per-chat copy. Check first whether any per-chat override is meant to exist.
- **Size:** M
- **Status:** Fixed on 2026-12-22. The global settings apply everywhere. Only the on/off switch is also per chat, because a plugin may switch memory off in one chat. Was: Confirmed (test). With the global maximum set to 2, the older chat still injected 7.

### 12. Scrolled-up history collapses when the reply ends

- **User sees:** They scroll up to reread during a reply. When it finishes, the older messages they loaded vanish and the view jumps.
- **Trigger:** Load older messages in a long chat while a reply streams.
- **Cause:** The scroll window is captured once at the start (`lib/features/chat/services/stream_generation_service.dart:120`) and written back with the result. The reverse also exists: two recovery paths build a fresh state whose window starts at 0, which hands the whole chat to the WebView (`lib/features/chat/services/stages/regen_resolver.dart:166`, `lib/features/chat/services/generation_pipeline.dart:331`).
- **Fix:** Take the window from the current state when publishing, never from the captured one.
- **Size:** S
- **Status:** Fixed on 2026-12-22. Covers the two recovery paths as well. Was: Confirmed (test) for the collapse: the window went from 140 back to 180 in a 200-message chat. The recovery paths are Confirmed (code).

### 13. The word "think" disappears from replies

- **User sees:** "I don't know what to think" at the end of a line loses its last word. "rethink" at the end of a line becomes "re", joined to the next line.
- **Trigger:** Any reply where "think" is followed by a line break.
- **Cause:** The cleanup of leftover reasoning tags (`lib/features/chat/services/saved_message_writer.dart:395-420`) also removes the bare strings `think\n` and `think>`. It runs on every finished reply.
- **Fix:** Remove only complete tags. If broken tags must be handled, do it only at the very start of the reply.
- **Size:** S
- **Status:** Fixed on 2026-12-22. Only complete think tags and the configured reasoning tags are removed. Was: Confirmed (test). `rethink` + newline + `this` became `rethis`.

### 14. A failed "write for me" says nothing

- **User sees:** They ask the app to write their message, the button stops spinning, and nothing appears.
- **Trigger:** Use impersonation while the provider is unreachable or returns an error.
- **Cause:** `impersonate()` ignores the `failed` result from the service (`lib/features/chat/chat_provider.dart:1057`) and only logs exceptions (`:1069`).
- **Fix:** Show the usual error toast with the readable reason.
- **Size:** S
- **Status:** Fixed on 2026-12-22. Was: Confirmed (test). With the server down, the state returned to idle with no text and no error. That no toast appears is from code reading.

### 15. Auto-summary can bill again every turn without telling anyone

- **User sees:** Extra provider cost after each reply, while the summary never changes.
- **Trigger:** Auto-summary on, context past the threshold, and a summarizer that fails or returns text no shorter than its source.
- **Cause:** `lib/features/chat/services/stages/auto_summary_stage.dart:57-60` only logs the failure, so the next reply starts over. One round can be several calls, because a long result is sent back for shortening (`lib/features/chat/services/summary_generation_service.dart:343`, `:501`, `:567-577`).
- **Fix:** After a failure, wait until the chat has grown by a set amount before trying again, and show one notice with the reason.
- **Size:** M
- **Status:** Fixed on 2026-12-22. It waits 10, then 30 messages, stops after three failures in a row and says so once. Automatic drafts follow the same rule. Was: Confirmed (code). Real-world cost was not measured.

### 16. An open Memory panel can bring back removed memories

- **User sees:** Memories removed by deleting a message come back after an unrelated edit in the panel.
- **Trigger:** On desktop, keep the Memory panel open, delete a message or a reply variation, then add or edit an entry in the panel.
- **Cause:** `MemoryBookController.save()` (`lib/features/memory/controllers/memory_book_controller.dart:61`) writes its whole in-memory copy of the book. The panel reloads only when `memoryBookRevisionProvider` changes (`lib/features/chat/widgets/memory_books_tab.dart:298`), and message deletes never change it.
- **Fix:** Bump the revision on message and variation deletes. Better still, replace whole-book saves with per-entry repository updates.
- **Size:** M
- **Status:** Fixed on 2026-12-22. Was: Suspected; a test confirmed it.

### 17. Auto memory drafts past the first batch wait forever

- **User sees:** With automatic drafts on, some stretches of a long chat never get a memory unless generated by hand.
- **Trigger:** More new drafts in one turn than the batch size (3 by default), or a draft whose generation failed. Automatic drafts are off by default.
- **Cause:** `lib/features/chat/services/stages/memory_draft_stage.dart:95` takes the first batch from newly planned drafts only. The remainder is saved as pending, counts as covered, and is not picked up later.
- **Fix:** Fill each batch from existing pending drafts first, with a limit on retries.
- **Size:** S
- **Status:** Fixed on 2026-12-22. Was: Suspected; a test confirmed it.

### 18. Smaller items

Found by code reading. All seven are fixed; what was tested is in the pull requests.

1. Exporting a chat that is not open first switches the character to it (`lib/features/chat/chat_actions_service.dart:91-97`). During a reply this also triggers finding 1. Export should read from the database. **Fixed on 2026-12-22.**
2. If storing the user's message throws, the bubble stays on screen while the text also returns to the composer (`lib/features/chat/chat_provider.dart:657-676`). **Fixed on 2026-12-22.**
3. "Memory changed while preparing the request" (`lib/core/llm/prompt_payload_builder.dart:756`) becomes an error bubble. One silent retry would be better. **Fixed on 2026-12-22.**
4. Up to 64 full prompts are kept in memory for the whole run (`lib/features/chat/services/stream_generation_service.dart:48`, `:713`). Keep only the latest few, or a hash per message. **Fixed on 2026-12-22.** Prompts of the latest 4 chats are kept.
5. Macros are evaluated again for every history message on every turn (`lib/core/llm/history_assembler.dart:28`), so `{{random}}` or `{{roll}}` in an old message can change between turns. That also breaks prompt caching. **Fixed on 2026-12-22.** Each message now keeps one result. Date and time macros still follow the clock.
6. Every generation loads all presets, personas and lorebooks (`lib/core/llm/prompt_payload_builder.dart:220`, `:234`, `:556`). Load by id where possible. **Fixed on 2026-12-22.** Presets and personas load by id. Lorebooks are still all read, because activation has to look at each of them.
7. Post-turn memory work is documented as switched off but still writes to the database after each reply (`lib/core/llm/memory_post_turn_service.dart:32`). **Fixed on 2026-12-22.** The service is removed.

### 19. About 25,000 lines of unreachable upstream code

- **User sees:** Nothing directly. Maintainers pay: slower builds and searches, and rule documents that describe features the app no longer has.
- **Cause:** Studio, Ledger, the reply cleaner, the AI card rewriter and other upstream features were removed from the UI in `e3bafb6b`, but most of their code stayed. An import walk from `main.dart` found about 100 unreachable files with 27,029 lines. That includes some false positives, such as the Drift table files.
- **Largest parts:** `card_evolution_repo` (1,968 lines), `manual_rewrite_apply_repo` (950), `manual_rewrite_job_repo` (884), `post_cleaner_service` (819), `studio_message_builder` (813), all of `lib/core/llm/ledger/` and `lib/core/llm/cleaner/`, almost all of `lib/core/llm/studio/`, and most of `lib/core/services/card_rewriter/`.
- **Still running:** Deleting a message goes through the Ledger and card-evolution tables every time (`lib/features/chat/chat_message_service.dart:238-262`). Finding 5 comes from that leftover.
- **Outdated docs:** `docs/INVARIANTS.md` (image generation, Studio trackers, cleaner), `docs/rules/generation.md`, `docs/ARCHITECTURE.md`.
- **Fix:** Delete in steps, one feature per PR, with `flutter analyze` and the full test suite after each. Leave the database tables until last, because dropping them needs a migration and affects old backups and cloud sync. Update the docs in the same PRs.
- **Size:** L
- **Fixed:** an analyzer script followed every real reference from `main()`. The 108 files
  nothing reaches are gone, with about 350 unused functions and classes in files that
  stay, and the tests that covered only them. `toJson` methods were kept, because
  `jsonEncode` calls them unseen. The tables, their sync and backup, and the clean-up on
  message delete stay, so a library from Glaze keeps its data.

## Fix batches

Each batch can ship as one PR. The order puts quick, high-impact fixes first.

### Batch 1: quick wins (all S) — done

1. Finding 2: use the linked preset.
2. Finding 4: remove the talkativeness roll.
3. Finding 7: fix garbled letters.
4. Finding 10: keep error bubbles out of the prompt.
5. Finding 13: stop deleting "think".

### Batch 2: never lose a reply — done

1. Finding 1: switching chats.
2. Finding 6: rebuilds during a reply.
3. Finding 9: deleting during a reply.
4. Finding 12: scroll window.
5. Finding 18.1: export without switching chats.

These share the generation pipeline, so do them together and add tests for "leave, rebuild or delete during a reply".

### Batch 3: honest errors — done

1. Finding 3: keep partial text. Done.
2. Finding 8: show the provider's error. Done.
3. Finding 14: impersonation errors. Done.
4. Finding 18.2: failed save of the user's message. Done.
5. Finding 18.3: retry when memory changed. Done.

### Batch 4: memory and summaries — done

1. Finding 5: later memories, with the repair. Done with batch 1.
2. Finding 11: settings. Done.
3. Finding 15: auto-summary back-off. Done.
4. Finding 16: stale panel. Done.
5. Finding 17: waiting drafts. Done.

### Batch 5: less waste — done

1. Finding 18.4: prompt copies in memory. Done.
2. Finding 18.5: macros in old messages. Done.
3. Finding 18.6: loading everything per reply. Done.
4. Finding 18.7: idle database write. Done.

### Batch 6: dead code — done, except the tables

1. Card rewriter and card evolution code.
2. Ledger, including its work on message delete.
3. Cleaner and Studio runtime.
4. Leftover chat widgets, stages and providers.
5. Docs, then tables with a migration.

## Checked, no problem found

- Edit, swipe, delete and draft writes are ordered through one queue.
- Stopping a send before or during its save.
- A failed Continue keeps the original message.
- Streaming updates to the WebView are merged per frame and do not pile up.
- Summary blocks are checked for staleness before they are saved.

These were read in code, not stress-tested.

## Not checked

- The running app, real phones, Android and iOS backgrounding, and real providers.
- Measured performance: chat open time, scrolling, rebuild cost during streaming.
- WebView JavaScript (separate audit).
- OpenRouter transport and prompt post-processing, and retry behaviour of the helper-model client.
- Most of `prompt_builder.dart`, lorebook matching, and history trimming on very small context windows.
- Chat history list and its actions, apart from the paths in finding 6.
- The composer, and the UI of the memory and summary sheets.
- Studio internals, beyond whether the code can be reached.
- `flutter analyze` and the full test suite, because this change only adds a document.
