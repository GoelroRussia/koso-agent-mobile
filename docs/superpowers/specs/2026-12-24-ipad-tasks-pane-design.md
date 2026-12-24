# iPad: the "Công việc" + "Lệnh MCP" pane of the PC app

**Intent.** See on the iPad what the agents on the PC are working on and which MCP commands they sent, as the PC app's own panes show it, and jump into a chat from there.

**Layout**
- Wide window (the breakpoint that docks the sidebar, `isExpandedWindow`): a 340 px column right of the chat, opened and closed by a button in the chat's top bar (`ng-tasks-pane-toggle`) or the sidebar tile, closed by its own X.
- Narrow window: the same pane as a full page, from a fixed "Công việc" tile under the sidebar's tile grid (`NgDestination.tasks`).
- One column, two tabs: "Công việc" | "Lệnh MCP".

**Công việc.** Cards as on the PC: state dot, title, `[profile]`, done/total with a bar, the line under the title (waiting question, current step with its ticking duration, where it stopped, when it finished), ordered waiting > running > stopped > done, "Ẩn chat đã xong" hides done chats older than 24 h, then the background processes, subagents and next cron runs. A tap shows the detail: progress, the todo list with when each item got its status, the newest request and the steps done for it, the chat's background work; "Mở chat ↗" opens the chat (its newest stored session) in the app, only in its own profile; the back arrow returns to the cards.

**Lệnh MCP.** "Hôm nay: N lệnh · M lỗi", then the commands grouped by the user's request in the order of each request's newest command (a chat's newest request open, older ones folded; a tap folds/unfolds). Each command: label (· action), "ghi" for a write, ok/error/running mark, program + year, time and how long it took, the error. A tap shows command, file, parameters, result and "Mở chat".

**Data.** Read-only GETs to the koso-bim plugin on the PC's Hermes dashboard: `/api/plugins/koso-bim/tasks/overview[?session=S]` and `/api/plugins/koso-bim/mcp/log`. 404 = "Máy chủ chưa có plugin koso-bim"; `{"ok": false}` or a network error = the PC's retry text. No PC change.

**Refresh.** Every 5 s, only the tab on screen, only while the pane is built, its route is on top and the app is in sight. Durations are counted on the PC's clock (`now` of the answer).

**Not mirrored.** The PC's "Chat này" mode and the `session.active_list` RPC (the iPad has no focused PC chat; the overview's own waiting state is used), the MCP program filter chips and "Chỉ chat này".

**Constraints.** All texts Vietnamese (the tile label is the `ng_tasks_pane` string, Vietnamese in every locale). No new packages. Test data is synthetic.

## Widget links

Each row of the home-screen widget opens its item in the app (the URLs are fixed by the widget):
- `hermes://open/koso/tasks?session=<chat tip id>&chat_profile=<profile>`
- `hermes://open/koso/mcp?call=<call id>&session=<chat tip id>&chat_profile=<profile>`

**Router.** `open` links with path `/koso/tasks` or `/koso/mcp` also pass `chat_profile` (`^[A-Za-z0-9._-]{0,64}$`, "" = the server's default profile) and `call` (digits, at most 12). `session` is checked as for every link. A bad value ignores the whole link; on other paths the two params are dropped. No side effects, nothing is sent.

**Main page.** `/koso/tasks`: a chat of the window's own profile ("" / absent / "default" alike) opens as "Mở chat" does (after the session list is loaded on a cold start; on a narrow window the Công việc page closes over it). Another profile's chat: the pane (column on wide, page on narrow) opens on Công việc with that chat's detail and the other-profile toast; an unknown chat leaves the card list, no toast. `/koso/mcp`: the pane opens on Lệnh MCP with that command's group unfolded, its detail open and scrolled into view; an unknown id leaves just the tab.

**Pane.** `NgTasksPaneController` (owned by the main page) hands an `NgTasksPaneTarget` (tab + chat or call) to the pane, whether it is already built or built next. The pane shows the item at once when its data has it, otherwise on its next answer; an answer without it ends the wait.
