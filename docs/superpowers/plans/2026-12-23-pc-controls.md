# PC controls Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: superpowers:executing-plans. Steps use checkbox (`- [ ]`) syntax.

**Goal:** AnyDesk-style mouse controls on the PC page.
**Architecture:** `controls.js` (pure gesture/text/view core + iframe layer) is served by the plugin at `/controls`; the app fetches it with the ID and runs it when RustDesk's page has loaded.
**Tech Stack:** plain JS (no build), FastAPI, Flutter webview_flutter 4.14.1.
**Spec:** docs/superpowers/specs/2026-12-23-pc-controls-design.md

## Global Constraints
- `pubspec.lock` plugin versions must not change. No RustDesk ID in the repository.
- Missing globals or an old plugin (404) leave RustDesk's own controls.
- Nothing stays pressed after hide, page close or background.

## Review Focus
1. A finger is cancelled by iOS (call, notification) during a drag: the button is released.
2. RustDesk asks something mid-session (UAC, reconnect): the layer steps aside.
3. The second display has negative coordinates: clicks land there.
4. Telex rewrites the last letters: the PC gets the same final word.
5. A second finger lands during a drag: the drag continues, no zoom.

### Task 1: controls.js core and layer
**Files:** Create `hermes_plugins/koso_remote_pc/dashboard/controls.js`; Test `js_tests/koso_remote_pc_controls.test.mjs`
**Interfaces:** Produces (CommonJS, for tests) `createGestures({mode,held,canPan,later,cancel,out})` with `down/move/up/cancel`; `textDiff(prev,next) -> {back,add}`; `createView()`; in a page it installs once as `window.__kosoPc`.
- [ ] Tests for every gesture in the spec, Review Focus 1, 3, 4, 5; run `node --test "js_tests/*.mjs"` and see them fail
- [ ] Implement; run again, all pass; commit
### Task 2: plugin route
**Files:** Modify `plugin_api.py`, `manifest.json`, `plugin.yaml` (1.1.0); Test `python_tests/test_koso_remote_pc_plugin.py`
**Interfaces:** Produces `GET /controls -> {"api":1,"engine":"rustdesk","script":<controls.js>}`; 404 when the file is unreadable. Read per request.
- [ ] Failing test, implement, pass, commit
### Task 3: app
**Files:** Modify `remote_pc_dashboard_transport.dart`, `remote_pc_page.dart`; Test the two existing Dart tests
**Interfaces:** Produces `Future<String?> remotePcControls({required void Function() check})`: null on 404 or a foreign answer.
- [ ] A failed fetch never blocks the page; the script runs only after a page on rustdesk.com has finished; commit
### Task 4: prove and ship
- [ ] Fake session in Chromium and WebKit with real touch events; one live session with this PC; final review; plugin installed; IPA built and checked
