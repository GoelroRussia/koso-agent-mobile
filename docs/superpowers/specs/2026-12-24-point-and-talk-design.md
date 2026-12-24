# PC page: point at Revit and talk, and the replay

**Intent.** On the PC page the owner points at an element in Revit and says what to do with it, instead of describing it. And he can look back at what agents did to a model, step by step, and object to one step.

**Goals**
- A chip shows what is selected in the Revit on top. Hold "Giữ để nói", speak, let go: the words go to the chat he came from (or a new one) with the file, the port and the element ids. Slide up to cancel.
- The reply streams in a panel beside the picture (above it when the iPad is upright), never over it: on iOS a touch on something above a web view can reach the page too (flutter#179916), and here that is a click on the PC. The panel's native part cannot be added to the upstream app, so `pointer_interceptor` is no option; approvals and the agent's questions are answered there. Holding the button while the agent asks one question answers it; a question that comes while he speaks is not answered by those words.
- "Tua lại": every command an agent sent to Revit, from any chat or profile, with a picture before and after, a divider to compare, and "hold to ask for a fix" that names the step and both pictures. A command that exports views (often from a temporary view it undoes) shows those pictures first and Revit's window as the last tab: the window then shows something else. Such commands are listed even when they only read.

**Non-goals.** Drawing on the picture, a list of element parameters in the chip, pictures of a minimised Revit, undo.

**How it is split.** Everything that may need tuning is in the plugin `koso_remote_pc` and needs no new app: `revit.js` (buttons, chip, replay), `revit_pick.py` (selection, the text and the rules the agent gets), `revit_steps.py` (pictures), `revit_screen.py` (windows, capture). The app has only what must be native: microphone, chat, approvals (`remote_pc_assist.dart`, `remote_pc_panel.dart`).

**Trust.** The buttons live in RustDesk's page, a third party's site. The app gives it one channel (`KosoApp`): messages need a key made for the visit; it can GET this plugin's routes, say whether its bar shows, and nothing else; it cannot supply words, context or an approval. An older app has no channel and `revit.js` then adds nothing.

**Measured on 2026-12-24**
- `PrintWindow` waits while the target's UI thread is busy (no answer in 1 s). `BitBlt` from the window's own surface took 2-41 ms, busy or not, and then shows the state before the command. A minimised window has no picture.
- `send_code_to_revit` keeps its code in one shared slot without a lock: two callers at once can get each other's code and result. Nothing here uses it. `get_selected_elements` has its own lock, but opens an error box in Revit when no document is open, so it is asked only when the window title names a view.
- koso-bim's journal gets a row when a command leaves and completes it with the answer, for every chat. Watching that file cannot delay or block a command; a `pre_tool_call` hook could (a slow one blocks the tool).
- With `approvals.mode: off` Hermes also grants approvals a plugin asks for.

**Asking before a change.** Because of the last point the question is the agent's own (`clarify`, "Duyệt" / "Không"), required by the rules sent with every request. That is an instruction, not a lock: agents mostly reach Revit from scripts, which a look at the command cannot recognise. A lock belongs in koso's `revit_mcp.call()`, which every script passes through.

**Limits kept.** 600 newest pictures (about 120 MB) in `<KO.SO home>/.koso-pc-steps`; one process records at a time (a named mutex). After a busy answer Revit is left alone for 10 s. Exported pictures are the files that appeared, while the command ran, in a folder its answer or its code names; the first 12 are copied without their empty margin, because agents export into a scratch folder that is emptied after a day.
