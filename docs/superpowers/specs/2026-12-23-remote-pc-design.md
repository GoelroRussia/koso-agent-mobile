# PC tile: see and control the computer with RustDesk

**Intent.** Watch what the agent does on the PC and fix small things by hand, without leaving KOSO AGENT.

**Goals**
- A fixed "PC" tile right after Settings. The grid becomes 4 x 2: Scheduled, Insights, Capabilities, Agents / Discover, More, Settings, PC.
- Tapping it opens RustDesk's official web client (`https://rustdesk.com/web/#/<ID>`) in a full-screen page inside the app, with close and reload.
- The PC's RustDesk ID is read from the connected Hermes by the `koso_remote_pc` plugin. Nothing to type.

**Non-goals.** Bundling the RustDesk core (AGPL), pausing the agent while the user controls the PC, Android packaging, self-hosting RustDesk.

**Constraints**
- The RustDesk password is typed in RustDesk's page only. The app and the plugin never read, store or send it.
- The plugin has one read-only route behind the dashboard's own sign-in, and runs only `rustdesk --get-id`.
- No RustDesk ID is committed: the repository is public.
- Native code is reused from the upstream IPA, so plugin versions in `pubspec.lock` must not change.

**Approaches.** (A) VNC through Hermes' Bot Desktop: no new service, but a Hermes change. (B) RustDesk core in the app: AGPL and a Rust build. (C) RustDesk web client in a web view: chosen; needs internet and rustdesk.com.
