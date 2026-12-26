# Test groups

Run only the groups a change touches, plus the smoke test (new chat, send, reply), which goes with every UI run:

    Tools/test-groups.sh --changed          # groups for uncommitted changes (and since HEAD)
    Tools/test-groups.sh --changed main     # groups for everything since main
    Tools/test-groups.sh ratings folders    # named groups
    Tools/test-groups.sh --list             # groups, their unit suites and UI tests
    --unit-only / --ui-only                 # one kind only

Each group is one feature with a few unit suites (`groups[...]` in `Tools/test-groups.sh`) and a few UI tests
(`UI_GROUPS` in `Tools/ui_tests.py`, also `python3 Tools/ui_tests.py --group a,b`):

| Group | UI tests |
|---|---|
| smoke | new chat, send, reply |
| chat-turns | title stays after a second turn; fork and delete a message |
| composer | text typed right after Return is kept; a message sent while a reply streams is queued |
| multi-model | two models answer side by side |
| stop | Stop keeps the partial reply; Continue Response |
| regenerate | the Retry menu; suggested changes, variants and version arrows |
| edit | edit a question (Save only); edit a reply |
| ratings | thumbs up toggles; the rating form |
| ask-user | ask-the-user waits, versions stay reachable |
| rendering-markdown | Markdown and code |
| rendering-visuals | math, diagram and image full screen; the HTML preview |
| spotlight | no Search row; a chat found in Spotlight by its text opens when picked |
| sidebar-rows | sections and dates; unread dot; rows stay apart; pin and unpin |
| folders | create, move, rename, delete; folder chats in Recents and search |
| settings | the plugins panes in Settings |
| long | the long-thread test, only when named |

Unit-only groups: machines, reply-content, plugins, workspace, sign-in-session, network, themes (the app's color themes and the app icons to pick).

`group_for` in the script maps a changed source file to its groups (for example MessageRow → ratings and edit,
ChatController → chat-turns and stop, ModelPicker/MultiReplyView → multi-model, Sidebar/SidebarView → sidebar-rows); a file in no group runs the smoke test only. A changed test file runs its own suite.

The whole suite (`python3 Tools/ui_tests.py` plus all unit tests) runs only when asked for, not before each install.

`Tools/ui_tests.py` builds build/dd's Debug app first (stopping if it doesn't build; `--no-build` when the caller just
built it, as `test-groups.sh` does) and prints the build under test: HEAD, whether Linda/ has uncommitted changes,
when the binary was built and its pid. It stops when a source file is newer than the binary.

`Tools/desktop_live_test.py` is in no group and nothing here starts it: it takes over this Mac's real pointer and
keyboard to test desktop control (Take Over, Hand Back, the screen's window, Stop) through Tether, inside a scratch
TextEdit document. Run it by hand, on purpose; its header says what it does to the Mac.
