// The computer's screen, shown and controlled with RustDesk's own web client
// inside the app. The connected Hermes gives the RustDesk ID (the
// `koso_remote_pc` plugin). The RustDesk password is typed in RustDesk's page
// and never passes through this app's code. The same plugin gives the mouse
// controls (`controls.js`), which run in the page once it has loaded.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_wkwebview/webview_flutter_wkwebview.dart';

import '../../core/services/connection_manager.dart';
import '../nextgen_l10n.dart';
import '../theme/nextgen_theme.dart';
import 'nextgen_scope.dart';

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
  const NgRemotePcPage({super.key, this.debugStatus, this.debugView});

  /// Replaces the question to Hermes (tests).
  @visibleForTesting
  final Future<RemotePcStatus> Function()? debugStatus;

  /// Replaces the web view (tests have none).
  @visibleForTesting
  final Widget Function(Uri address)? debugView;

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
  void dispose() {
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
            unawaited(
              controller.runJavaScript(script).catchError((Object e) {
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
    if (fake != null) return fake(address);
    final controller = _controller;
    if (controller == null) {
      return _RemotePcMessage(
        text: address.host,
        action: ngL.ng_sign_in_use_default_browser,
        onAction: () =>
            launchUrl(address, mode: LaunchMode.externalApplication),
      );
    }
    return WebViewWidget(
      controller: controller,
      // Every drag, long press and pinch belongs to the remote screen.
      gestureRecognizers: {
        Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new),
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
