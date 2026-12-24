// The computer's screen, shown and controlled with RustDesk's own web client
// inside the app. The connected Hermes gives the RustDesk ID (the
// `koso_remote_pc` plugin). The RustDesk password is typed in RustDesk's page
// and never passes through this app's code. The same plugin gives the mouse
// controls (`controls.js`) and what goes with Revit (`revit.js`), which run in
// the page once it has loaded; see [NgRemotePcAssist] for what they may ask.
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_wkwebview/webview_flutter_wkwebview.dart';

import '../../core/services/connection_manager.dart';
import '../../core/services/gateway_wake_word.dart';
import '../../core/services/voice_composer_adapter.dart';
import '../data/chat_controller.dart';
import '../data/remote_pc_assist.dart';
import '../nextgen_l10n.dart';
import '../nextgen_preferences.dart';
import '../theme/nextgen_theme.dart';
import 'model_sheet.dart';
import 'nextgen_scope.dart';
import 'remote_pc_panel.dart';

/// RustDesk's web client, opening the computer with [id].
Uri remotePcAddress(String id) => Uri.parse('https://rustdesk.com/web/#/$id');

/// [color] for the page's style sheet.
String remotePcColor(Color color) =>
    '#${(color.toARGB32() & 0xffffff).toRadixString(16).padLeft(6, '0')}';

/// Whether the page itself may move to [url]: only within RustDesk's site.
bool remotePcAllows(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null) return false;
  if (uri.scheme == 'about' || uri.scheme == 'blob') return true;
  return uri.scheme == 'https' &&
      (uri.host == 'rustdesk.com' || uri.host.endsWith('.rustdesk.com'));
}

/// Whether [url] is RustDesk's web client, where the mouse controls may run.
bool remotePcIsClient(String url) {
  final uri = Uri.tryParse(url);
  return uri != null &&
      uri.scheme == 'https' &&
      uri.host == 'rustdesk.com' &&
      uri.path.startsWith('/web');
}

class NgRemotePcPage extends StatefulWidget {
  const NgRemotePcPage({
    super.key,
    this.chat,
    this.newChat,
    this.openChat,
    this.debugStatus,
    this.debugView,
    this.debugVoice,
    this.debugAssist,
    this.debugToPage,
  });

  /// The chat he came from; without one, [newChat] makes it for his first
  /// words.
  final NgChatController? chat;

  /// Null leaves the page without the agent: only the screen.
  final NgChatController Function()? newChat;

  /// Shows a stored chat in the app, once this page is closed.
  final void Function(String session)? openChat;

  /// Replaces the question to Hermes (tests).
  @visibleForTesting
  final Future<RemotePcStatus> Function()? debugStatus;

  /// Replaces the web view (tests have none).
  @visibleForTesting
  final Widget Function(Uri address)? debugView;

  /// Replaces the microphone, and hands out what the web page would talk to.
  @visibleForTesting
  final VoiceComposerAdapter Function()? debugVoice;
  @visibleForTesting
  final void Function(NgRemotePcAssist assist)? debugAssist;
  @visibleForTesting
  final void Function(Map<String, Object?> message)? debugToPage;

  @override
  State<NgRemotePcPage> createState() => _NgRemotePcPageState();
}

class _NgRemotePcPageState extends State<NgRemotePcPage> {
  WebViewController? _controller;
  Uri? _address;

  /// The mouse controls; null leaves RustDesk's own.
  String? _controls;
  String? _error;
  bool _started = false;
  int _attempt = 0;

  NgRemotePcAssist? _assist;
  NgChatController Function()? _newChat;
  late NgChatController? _chat = widget.chat;
  bool _panel = false;

  /// Phones and tablets have a web view here; a computer opens its browser.
  static bool get _hasWebView =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_assist != null) {
      _dashboard = NgScope.of(context).gateway.dashboard;
      _prefs = NgScope.of(context).prefs;
    }
    if (_bar) _paintBar();
    if (_started) return;
    _started = true;
    unawaited(_load());
  }

  @override
  void initState() {
    super.initState();
    _newChat = widget.newChat;
    if (_newChat == null) return;
    _chat?.addListener(_onChat);
    _onChat();
    _assist = NgRemotePcAssist(
      // Not cut short when the page closes: words he let go still need it.
      read: (path) => _dashboard.remotePcRead(path, check: () {}),
      say: _say,
      toPage: _toPage,
      question: () => _chat?.request,
      touched: () => !_everTouched || _down.isNotEmpty || _justTouched,
      onPanel: _togglePanel,
      onOpenChat: _openStored,
      onBar: _onBar,
      microphone: _takeMicrophone,
      voice: widget.debugVoice,
    );
    widget.debugAssist?.call(_assist!);
  }

  /// The plugin's bar is at the top of the web view and stands in for the title
  /// row. Its two ends are free for [_close] and [_reload]: those stay the
  /// app's own, so that there is a way out of a page that no longer answers.
  bool _bar = false;
  void _onBar(bool shown) {
    if (!mounted) return;
    if (shown != _bar) setState(() => _bar = shown);
    if (shown) _paintBar();
  }

  void _paintBar() {
    final c = NgColors.of(context);
    _toPage({
      'event': 'colors',
      'back': remotePcColor(c.background),
      'ink': remotePcColor(c.text),
    });
  }

  /// Kept, because giving it back may come when this page is already gone.
  GatewayWakeWordController? _wake;
  Future<void> _takeMicrophone(bool taken) async {
    if (!taken) return _wake?.setPausedForVoice(false);
    if (!mounted) return;
    final wake = _wake = NgScope.of(context).gateway.wakeWord;
    await wake.pauseForVoice();
  }

  NgInputRequest? _waiting;

  /// The agent waits on him: that must be in sight, also for a turn that began
  /// before he came here.
  void _onChat() {
    final request = _chat?.request;
    if (identical(request, _waiting)) return;
    _waiting = request;
    if (request == null || _panel) return;
    // Opening it makes the picture smaller. Not under a finger that drags
    // something in Revit: it opens as soon as that lifts.
    if (_down.isEmpty) return _openPanel();
    _openLater?.cancel();
    _openLater = Timer(const Duration(seconds: 5), _openPanel);
  }

  Timer? _openLater;
  void _openPanel() {
    _openLater?.cancel();
    _openLater = null;
    _panel = true;
    if (_started && mounted) setState(() {});
  }

  // Touches on the web view, as the app itself sees them.
  final _down = <int>{};
  bool _everTouched = false;
  bool _justTouched = false;
  Timer? _touchedFor;

  void _onDown(PointerDownEvent e) {
    _down.add(e.pointer);
    _everTouched = _justTouched = true;
    _touchedFor?.cancel();
    _touchedFor = Timer(
      const Duration(milliseconds: 1500),
      () => _justTouched = false,
    );
  }

  void _onUp(PointerEvent e) {
    _down.remove(e.pointer);
    if (_down.isNotEmpty) return;
    if (_openLater != null) _openPanel();
    if (e is PointerUpEvent) _assist?.lifted();
  }

  late DashboardClient _dashboard;
  late SharedPreferences _prefs;

  /// Back to the app. Twice in a row would close the app's own page too.
  bool _leave() {
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return false;
    Navigator.of(context).pop();
    return true;
  }

  void _toPage(Map<String, Object?> message) {
    widget.debugToPage?.call(message);
    final controller = _controller;
    if (controller == null) return;
    unawaited(
      controller
          .runJavaScript('window.__kosoPc?.fromApp?.(${jsonEncode(message)});0')
          .catchError((Object e) => debugPrint('PC page: $e')),
    );
  }

  /// Also after this page closed, for words he let go before that.
  Future<void> _say(RemotePcWords words) async {
    final open = _chat;
    final chat = _chat = open == null || open.isDisposed ? _newChat!() : open;
    if (mounted) {
      if (!identical(chat, open)) {
        open?.removeListener(_onChat);
        chat.addListener(_onChat);
      }
      setState(() => _panel = true);
    }
    await _lastModel(chat);
    await remotePcDeliver(
      chat,
      words,
      bind: (session, revit, {required running}) async {
        try {
          await _dashboard.remotePcBind(
            session,
            revit,
            check: () {},
            running: running,
          );
        } catch (e) {
          // The agent still knows the port from the words themselves.
          debugPrint('PC page: bind: $e');
        }
      },
    );
  }

  /// A new chat takes the model he chose last. The server's own default can be
  /// a small free one, and he would not notice before it answers.
  Future<void> _lastModel(NgChatController chat) async {
    if (!chat.isNew || chat.model != null) return;
    final last = NextGenPreferences.recentModels(_prefs).firstOrNull ?? '';
    final slash = last.indexOf('/');
    if (slash < 1) return;
    await chat.setModel(
      provider: last.substring(0, slash),
      model: last.substring(slash + 1),
    );
  }

  Timer? _letGo;

  /// The list lies over the page. On iOS a touch on it can reach the page as
  /// well, where it is a click on the computer: the page takes none meanwhile.
  Future<void> _pickModel() async {
    final chat = _chat;
    if (chat == null || chat.isDisposed) return;
    _letGo?.cancel();
    _toPage({'event': 'hold', 'on': true});
    await showNgModelSheet(context, chat);
    if (!mounted) return;
    _letGo = Timer(
      const Duration(milliseconds: 500),
      () => _toPage({'event': 'hold', 'on': false}),
    );
  }

  void _togglePanel() {
    if (!mounted) return;
    if (_chat == null) return _toPage({'event': 'nochat'});
    setState(() => _panel = !_panel);
  }

  /// The chat a replayed step came from. It opens only in its own profile.
  void _openStored(String session, String profile) {
    final open = widget.openChat;
    if (!mounted || open == null) return;
    String named(String? p) => p == null || p == 'default' ? '' : p;
    if (named(profile) != named(NgScope.of(context).gateway.profile)) {
      return _toPage({'event': 'elsewhere', 'profile': profile});
    }
    if (_leave()) open(session);
  }

  @override
  void dispose() {
    _assist?.dispose();
    _chat?.removeListener(_onChat);
    _openLater?.cancel();
    _touchedFor?.cancel();
    _letGo?.cancel();
    // Leaves the RustDesk session at once instead of when the view is freed.
    final controller = _controller;
    if (controller != null) {
      unawaited(
        controller.loadRequest(Uri.parse('about:blank')).catchError((_) {}),
      );
    }
    super.dispose();
  }

  Future<RemotePcStatus> _ask() {
    final fake = widget.debugStatus;
    if (fake != null) return fake();
    return NgScope.of(context).gateway.dashboard.remotePcStatus(
      check: () {
        if (!mounted) throw StateError('closed');
      },
    );
  }

  /// Never an error: without the controls the screen still works.
  Future<String?> _askControls() async {
    if (widget.debugStatus != null) return null;
    try {
      return await NgScope.of(context).gateway.dashboard.remotePcControls(
        check: () {
          if (!mounted) throw StateError('closed');
        },
      );
    } catch (e) {
      debugPrint('PC controls: $e');
      return null;
    }
  }

  Future<void> _load() async {
    final attempt = ++_attempt;
    setState(() {
      _error = null;
      _address = null;
      _bar = false;
    });
    String? error;
    Uri? address;
    String? controls;
    try {
      final status = await _ask();
      if (!status.pluginInstalled) {
        error = ngL.ng_remote_pc_no_plugin;
      } else if (status.id.isEmpty) {
        error = ngL.ng_remote_pc_no_rustdesk;
      } else {
        address = remotePcAddress(status.id);
        controls = await _askControls();
      }
    } catch (e) {
      error = '$e';
    }
    if (!mounted || attempt != _attempt) return;
    _controls = controls;
    if (address != null && widget.debugView == null && _hasWebView) {
      _open(address);
    }
    setState(() {
      _error = error;
      _address = address;
    });
  }

  void _open(Uri address) {
    final existing = _controller;
    if (existing != null) {
      // The address differs only after `#`, which alone reloads nothing.
      unawaited(
        existing
            .loadRequest(Uri.parse('about:blank'))
            .then((_) => existing.loadRequest(address)),
      );
      return;
    }
    final controller = defaultTargetPlatform == TargetPlatform.iOS
        ? WebViewController.fromPlatformCreationParams(
            WebKitWebViewControllerCreationParams(
              allowsInlineMediaPlayback: true,
              mediaTypesRequiringUserAction: const <PlaybackMediaTypes>{},
            ),
          )
        : WebViewController();
    unawaited(controller.setJavaScriptMode(JavaScriptMode.unrestricted));
    final assist = _assist;
    if (assist != null) {
      // Before the page loads, or the page does not have it.
      unawaited(
        controller.addJavaScriptChannel(
          'KosoApp',
          onMessageReceived: (message) => assist.onMessage(message.message),
        ),
      );
    }
    unawaited(
      controller.setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) =>
              !request.isMainFrame || remotePcAllows(request.url)
              ? NavigationDecision.navigate
              : NavigationDecision.prevent,
          onPageStarted: (_) => _onBar(false),
          onPageFinished: (url) {
            final script = _controls;
            if (script == null || !remotePcIsClient(url)) return;
            final key = assist == null
                ? ''
                : 'window.__kosoKey=${jsonEncode(assist.key)};'
                      'window.__kosoApi=3;\n';
            unawaited(
              controller.runJavaScript('$key$script').catchError((Object e) {
                debugPrint('PC controls: $e');
              }),
            );
          },
          onWebResourceError: (error) {
            if (mounted && (error.isForMainFrame ?? false)) {
              setState(() => _error = error.description);
            }
          },
        ),
      ),
    );
    unawaited(controller.loadRequest(address));
    _controller = controller;
  }

  @override
  Widget build(BuildContext context) {
    final c = NgColors.of(context);
    final bare = _bar && _error == null && _address != null;
    return Scaffold(
      backgroundColor: c.background,
      // RustDesk moves its own view above the keyboard.
      resizeToAvoidBottomInset: false,
      // Without a height it still colours the status bar.
      appBar: AppBar(
        toolbarHeight: bare ? 0 : 44,
        backgroundColor: c.background,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        automaticallyImplyLeading: false,
        leading: bare ? null : _close(c),
        title: bare
            ? null
            : Text(
                ngL.ng_remote_pc,
                style: NgType.heading.copyWith(color: c.text),
              ),
        actions: bare ? null : [_reload(c)],
      ),
      body: SafeArea(top: false, child: _body(c)),
    );
  }

  Widget _close(NgColors c) => IconButton(
    key: const Key('ng-remote-pc-close'),
    icon: const Icon(Icons.close),
    color: c.text,
    tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
    onPressed: _leave,
  );

  Widget _reload(NgColors c) => IconButton(
    key: const Key('ng-remote-pc-reload'),
    icon: const Icon(Icons.refresh),
    color: c.text,
    tooltip: ngL.ng_retry,
    onPressed: _load,
  );

  Widget _body(NgColors c) {
    final error = _error;
    if (error != null) {
      return _RemotePcMessage(
        text: error,
        action: ngL.ng_retry,
        onAction: _load,
      );
    }
    final address = _address;
    if (address == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final fake = widget.debugView;
    if (fake != null) return _withPanel(c, fake(address));
    final controller = _controller;
    if (controller == null) {
      return _RemotePcMessage(
        text: address.host,
        action: ngL.ng_sign_in_use_default_browser,
        onAction: () =>
            launchUrl(address, mode: LaunchMode.externalApplication),
      );
    }
    return _withPanel(
      c,
      WebViewWidget(
        controller: controller,
        // Every drag, long press and pinch belongs to the remote screen.
        gestureRecognizers: {
          Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new),
        },
      ),
    );
  }

  /// The panel is beside the view, never over it: on iOS a touch on something
  /// above a web view can reach the page as well (flutter#179916), and here
  /// that is a click on the computer. The view keeps its place in the tree, or
  /// it would start again.
  Widget _withPanel(NgColors c, Widget view) {
    final chat = _chat;
    final open = _panel && chat != null && !chat.isDisposed;
    return LayoutBuilder(
      builder: (context, box) {
        // Upright, the computer's wide picture leaves room above it.
        final wide = box.maxWidth > box.maxHeight;
        final side = open && wide ? math.min(350.0, box.maxWidth * .45) : 0.0;
        final above = open && !wide ? math.min(320.0, box.maxHeight / 2) : 0.0;
        return Stack(
          children: [
            Positioned(
              key: const Key('ng-remote-pc-view'),
              left: 0,
              top: above,
              right: side,
              bottom: 0,
              child: Listener(
                onPointerDown: _onDown,
                onPointerUp: _onUp,
                onPointerCancel: _onUp,
                child: view,
              ),
            ),
            if (open)
              Positioned(
                top: 0,
                right: 0,
                width: wide ? side : box.maxWidth,
                height: wide ? box.maxHeight : above,
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: NgRemotePcPanel(
                      chat: chat,
                      onModel: _pickModel,
                      onClose: () => setState(() => _panel = false),
                      onOpenChat: _leave,
                    ),
                  ),
                ),
              ),
            // These do lie over the view, but on the free ends of its bar: a
            // touch that reaches the page as well finds nothing there.
            if (_bar) ...[
              Positioned(
                key: const Key('ng-remote-pc-bar-left'),
                top: above,
                left: 0,
                width: 52,
                height: 48,
                child: _close(c),
              ),
              Positioned(
                key: const Key('ng-remote-pc-bar-right'),
                top: above,
                right: side,
                width: 52,
                height: 48,
                child: _reload(c),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _RemotePcMessage extends StatelessWidget {
  const _RemotePcMessage({
    required this.text,
    required this.action,
    required this.onAction,
  });
  final String text;
  final String action;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            text,
            textAlign: TextAlign.center,
            style: NgType.bodySmall.copyWith(color: NgColors.of(context).text2),
          ),
          const SizedBox(height: 16),
          TextButton(onPressed: onAction, child: Text(action)),
        ],
      ),
    ),
  );
}
