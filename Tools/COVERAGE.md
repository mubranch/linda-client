# Mac UI test coverage

What `Tools/ui_tests.py` covers on the real Mac app, and what is still untested. After a change, run only the
tests that touch it (`-k name`) plus the unit tests; run the whole suite once at the end of a round. Pick new
work from "Not yet covered" rather than repeating covered scenarios.

| Feature | Test | Last result |
| --- | --- | --- |
| New chat, send, reply | test_new_chat_send_reply | pass (2026-12-17) |
| Title kept after a second turn | test_title_stays_after_second_turn | pass (2026-12-17) |
| Text typed right after Return kept | test_followup_typed_right_after_return_is_kept | pass (2026-12-17) |
| Sending while a reply streams queues | test_send_while_streaming_queues | pass (2026-12-17) |
| Retry menu options, Try Again adds a version | test_retry_menu_options | pass (2026-12-17) |
| Thumbs up/down | test_thumbs_up_toggles | pass (2026-12-17) |
| Rating form after a thumb: scores allowed by the thumb, its reasons, comment, Save, kept after reopening; a changed thumb clears the reason; Close | test_rating_form | pass (2026-12-17) |
| Continue Response | test_continue_response | pass (2026-12-17) |
| Edit a question, Save only | test_edit_question_save_only | pass (2026-12-17) |
| Edit a reply, Save | test_edit_reply_save | pass (2026-12-17) |
| Sidebar as a standard list: Folders section with + and ⋯, date sections Today first, no sort choices, list options in the date headers' menu | test_sidebar_folders_chats_dates | pass (2026-12-17) |
| Sidebar spinner while replying on the right, unread dot before the title, cleared on open | test_sidebar_unread_dot_on_the_right | pass (2026-12-17) |
| Sidebar rows and headers never overlap and each header shows once while chats are saved, renamed, deleted and a folder made | test_sidebar_rows_stay_apart_while_chats_change | pass (2026-12-17) |
| Sidebar rows keep one row view each while sections fold and open as chats are saved and renamed | test_sidebar_rows_stay_apart_while_sections_fold | pass (2026-12-18) |
| No Search row; a chat is in Spotlight by its message's text and opens when picked | test_spotlight_finds_and_opens_a_chat | not run yet (written 2026-12-24) |
| Plugins in Settings: Prompts, Skills, Tools; for admins Functions and Integrations; no Plugins row in the sidebar | test_settings_has_the_plugins_panes | pass (2026-12-17) |
| Chats in folders in Recents | test_folder_chats_in_recents_and_search | pass (2026-12-17) |
| Folders: create, Move to Folder, inside, Remove offered, rename, delete | test_folders_create_move_rename_delete | pass (2026-12-17) |
| Markdown (headings, emphasis, nested lists, tasks, code in a list, nested quote, footnote, aligned table with code, code block) renders; code full screen | test_rendering_markdown | pass (2026-12-17) |
| KaTeX block, Mermaid, image render; each opens full screen and shows; HTML preview panel on a white page | test_rendering_visuals, test_rendering_html | pass (2026-12-17) |
| Pin from the context menu (under Pinned, off the chat list), Unpin back | test_pin_and_unpin | pass (2026-12-17) |
| Suggest a change, More Concise, Add Details each add a version; arrows step through and stop at both ends | test_regenerate_variants_and_version_arrows | pass (2026-12-17) |
| Two models ticked in the model menu answer side by side, one reply each under the question; the conversation goes on from the last model's reply and picking a column goes on from it; the reopened chat asks both again | test_two_models_answer_side_by_side (+ MultiModelTests) | pass (2026-12-17) |
| A version that asks (ask_user) reads "Waiting for your answer" with no spinner; the earlier version reachable with the arrows and the card back on return; Cancel closes it with no approval dot left | test_ask_user_waits_and_versions_stay_reachable | pass (2026-12-17) |
| Stop mid-stream keeps the partial reply, which stops growing and is still there on reopening | test_stop_keeps_partial_reply | pass (2026-12-17) |
| Fork from Here opens a copy up to that reply; Delete Message removes the reply, also after reopening | test_fork_and_delete_message | pass (2026-12-17) |
| Long threads (3 x 11 turns): never blank while streaming or scrolled, all messages show, reopen | test_long_threads (`--long`) | pass (2026-12-17) |

## Not yet covered

- Whether a suggested change or More Concise / Add Details reaches the model (only the new versions are checked)
- Multi-model side-by-side replies (not built yet)
- Rendering checked by eye only, not asserted: which text is bold or struck, a link's click target, the copy button's clipboard,
  the full-screen HTML preview, a Chart.js chart in an HTML preview (needs the CDN)
- Drag a chat onto a folder (the hook can't drag; Move to Folder is covered)

## Differences from Open WebUI 0.14 (by design)

- Headings are body-size and told apart by weight (the Sized Headings setting is off by default); the web sizes them.
- An HTML code block shows its code with a Preview button that opens the side panel; the web opens its artifacts panel.

## Housekeeping

- Each test's chats are deleted when it ends; the run ends with a sweep of chats made since it started whose first
  question starts with "UITest" (generated titles drop the prefix).

## Hook limits

- Linda runs in the background during tests and can't be activated, so the sidebar list doesn't select rows on
  synthetic clicks; a click on a chat row or a destination (New, Search, Plugins) selects the list row directly,
  and the section and folder disclosure triangles use hook commands (`expandFolder`, `expandSidebarSections`).
- Scroll with `wheel` (real scroll-wheel events); `scroll` moves the clip view directly, which SwiftUI's scroll
  position can undo.
