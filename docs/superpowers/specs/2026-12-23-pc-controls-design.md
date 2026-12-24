# PC page: AnyDesk-style mouse controls

**Intent.** RustDesk's own touch controls are hard to use on the iPad. The owner wants the PC page to handle like AnyDesk.

**Goals**
- Touchpad mode (default): 1-finger drag moves the cursor, tap = left click, double tap = double click, hold = right click, 2-finger tap = right click, tap then hold and drag = drag, 3-finger tap = middle click, 3-finger swipe = wheel, 2-finger drag = scroll (moves the picture when zoomed), pinch = zoom.
- Touch mode: a tap clicks where the finger is; a 1-finger drag drags; a 2-finger tap clicks right between the fingers. Beside the picture nothing is clicked.
- A bar in a row of its own at the top, never over the picture: Touchpad/Touch, keyboard, what `revit.js` adds, display 1|2, RustDesk's menu. (2026-12-24, the owner: "hang it in the place of the PC row, so that it does not cover the screen"; he struck out Left/Middle/Right, Ctrl/Shift/Alt and Esc. With a fixed place the grip and the collapse button went too.) In the app from 5.5.7-PC6 the title row disappears while the bar shows, and the app's own Close and Reload stand at the bar's ends, so there is a way out of a page that hangs. Older apps keep their title row and the bar is below it.
- The picture is right below the bar; what is left of the page is under it, where the chip of `revit.js` shows.
- The layer shows only after the first picture, so RustDesk's password page is untouched.
- The layer is served by the `koso_remote_pc` plugin, so later tuning needs no new IPA.

**Non-goals.** Changing RustDesk, extra keys (a real keyboard sends them, Esc and Ctrl too), pausing the agent, Android packaging.

**Constraints**
- Uses only page globals of RustDesk's web client: `setByName`, `onVideoFrame`, `onRgba`, `onCursorData`, `onGlobalEvent`, `curConn`. If any is missing, or the plugin is old, RustDesk's own controls stay.
- The layer never reads RustDesk's password field and sends nothing outside the page.
- No button may stay pressed on the PC after the layer hides, the page closes or the app goes to the background.

**Approaches.** (A) Turn on RustDesk's own mouse mode: free, but no hold buttons or modifiers. (B) Synthetic touches into RustDesk's canvas: zoom and cursor stay RustDesk's. (C) Own layer that draws the frames and sends mouse commands: chosen; depends on RustDesk's page globals, so it falls back when they change.

**Builder's calls.** At fit there is nothing to pan, so a 2-finger drag scrolls there. The layer lives in an iframe because RustDesk listens for keys on the whole document. The keyboard sends the difference of a text field, which also covers Vietnamese Telex.
