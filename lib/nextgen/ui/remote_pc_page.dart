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
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_wkwebview/webview_flutter_wkwebview.dart';

import '../../core/services/connection_manager.dart';
import '../../core/services/gateway_wake_word.dart';
import '../../core/services/voice_composer_adapter.dart';
import '../data/chat_controller.dart';
import '../data/remote_pc_assist.dart';
import '../nextgen_l10n.dart';
import '../theme/nextgen_theme.dart';
import 'nextgen_scope.dart';
import 'remote_pc_panel.dart';

/// RustDesk's web client, opening the computer with [id].
Uri remotePcAddress(String id) => Uri.parse('https://rustdesk.com/web/#/$id');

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
    if (_started) return;
    _started = true;
    unawaited(_load());
  }

  @override
  void initState() {
    super.initState();
    if (widget.newChat == null) return;
    _chat?.addListener(_onChat);
    _onChat();
    _assist = NgRemotePcAssist(
      read: (path) => _dashboard.remotePcRead(path, check: _checkOpen),
      say: _say,
      toPage: _toPage,
      onPanel: _togglePanel,
      onOpenChat: _openStored,
      microphone: _takeMicrophone,
      voice: widget.debugVoice,
    );
    widget.debugAssist?.call(_assist!);
  }

  /// Kept, because giving it back may come when this page is already gone.
  GatewayWakeWordController? _wake;
  Future<void> _takeMicrophone(bool taken) async {
    if (!taken) return _wake?.setPausedForVoice(false);
    _checkOpen();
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
    _panel = true;
    if (_started && mounted) setState(() {});
  }

  void _checkOpen() {
    if (!mounted) throw StateError('closed');
  }

  DashboardClient get _dashboard {
    _checkOpen();
    return NgScope.of(context).gateway.dashboard;
  }

  void _toPage(Map<String, Object?> message) {
    final controller = _controller;
    if (controller == null) return;
    unawaited(
      controller
          .runJavaScript('window.__kosoPc?.fromApp?.(${jsonEncode(message)});0')
          .catchError((Object e) => debugPrint('PC page: $e')),
    );
  }

  Future<void> _say(RemotePcWords words) async {
    _checkOpen();
    final open = _chat;
    final chat = open == null || open.isDisposed ? widget.newChat!() : open;
    if (!identical(chat, open)) {
      open?.removeListener(_onChat);
      chat.addListener(_onChat);
    }
    setState(() {
      _chat = chat;
      _panel = true;
    });
    await remotePcDeliver(
      chat,
      words,
      bind: (session, revit) async {
        try {
          await _dashboard.remotePcBind(session, revit, check: _checkOpen);
        } catch (e) {
          // The agent still knows the port from the words themselves.
          debugPrint('PC page: bind: $e');
        }
      },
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
    Navigator.of(context).pop();
    open(session);
  }

  @override
  void dispose() {
    _assist?.dispose();
    _chat?.removeListener(_onChat);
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
          onPageFinished: (url) {
            final script = _controls;
            if (script == null || !remotePcIsClient(url)) return;
            final key = assist == null
                ? ''
                : 'window.__kosoKey=${jsonEncode(assist.key)};\n';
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
    return Scaffold(
      backgroundColor: c.background,
      // RustDesk moves its own view above the keyboard.
      resizeToAvoidBottomInset: false,
      appBar: AppBar(
        toolbarHeight: 44,
        backgroundColor: c.background,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        leading: IconButton(
          key: const Key('ng-remote-pc-close'),
          icon: const Icon(Icons.close),
          tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(
          ngL.ng_remote_pc,
          style: NgType.heading.copyWith(color: c.text),
        ),
        actions: [
          IconButton(
            key: const Key('ng-remote-pc-reload'),
            icon: const Icon(Icons.refresh),
            tooltip: ngL.ng_retry,
            onPressed: _load,
          ),
        ],
      ),
      body: SafeArea(top: false, child: _body(c)),
    );
  }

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
    if (fake != null) return _withPanel(fake(address));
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
      WebViewWidget(
        controller: controller,
        // Every drag, long press and pinch belongs to the remote screen.
        gestureRecognizers: {
          Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new),
        },
      ),
    );
  }

  /// The view keeps its place in the tree, or it would start again.
  Widget _withPanel(Widget view) {
    final chat = _chat;
    return LayoutBuilder(
      builder: (context, box) => Stack(
        children: [
          Positioned.fill(child: view),
          if (_panel && chat != null && !chat.isDisposed)
            Positioned(
              top: 12,
              right: 12,
              width: math.min(350, box.maxWidth - 24),
              child: ConstrainedBox(
                // The bar with the buttons stays free below it.
                constraints: BoxConstraints(
                  maxHeight: math.max(160, box.maxHeight - 110),
                ),
                child: NgRemotePcPanel(
                  chat: chat,
                  onClose: () => setState(() => _panel = false),
                  onOpenChat: () => Navigator.of(context).pop(),
                ),
              ),
            ),
        ],
      ),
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
