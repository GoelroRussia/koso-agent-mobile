part of 'connection_manager.dart';

/// Closed `/api/plugins/koso_remote_pc` transport: the RustDesk ID of the
/// computer Hermes runs on, and the mouse controls for its screen
/// (`hermes_plugins/koso_remote_pc`).
final _rustDeskId = RegExp(r'^[A-Za-z0-9_-]{6,32}$');
final _remotePcPath = RegExp(
  r'^[a-z0-9_-]{1,40}(/[a-z0-9_-]{1,40}){0,3}(\?[a-z0-9_=&-]{1,80})?$',
);

@immutable
final class RemotePcStatus {
  const RemotePcStatus({required this.pluginInstalled, this.id = ''});

  static const noPlugin = RemotePcStatus(pluginInstalled: false);

  /// False when the server has no `koso_remote_pc` plugin.
  final bool pluginInstalled;

  /// Empty when RustDesk is absent there or has no ID yet.
  final String id;
}

extension RemotePcDashboardTransport on DashboardClient {
  /// The answer is the computer's, not a profile's: no `profile` is sent, so
  /// the server's launch profile alone decides whether the plugin is on.
  Future<RemotePcStatus> remotePcStatus({
    required void Function() check,
  }) async {
    final res = await _hostBrowserSend(
      'GET',
      _remotePcUri('status'),
      maxBytes: 16 * 1024,
      check: check,
    );
    if (res.status == 404) return RemotePcStatus.noPlugin;
    if (res.status != 200) throw DashboardHttpException(res.status);
    final data = jsonDecode(utf8.decode(res.body));
    if (data is! Map || data['engine'] != 'rustdesk') {
      return RemotePcStatus.noPlugin;
    }
    final id = data['id'];
    return RemotePcStatus(
      pluginInstalled: true,
      id: id is String && _rustDeskId.hasMatch(id) ? id : '',
    );
  }

  /// The script of the mouse controls. Null when the plugin is too old to have
  /// them: RustDesk's own controls remain.
  Future<String?> remotePcControls({required void Function() check}) async {
    final res = await _hostBrowserSend(
      'GET',
      _remotePcUri('controls'),
      maxBytes: 256 * 1024,
      check: check,
    );
    if (res.status == 404) return null;
    if (res.status != 200) throw DashboardHttpException(res.status);
    final data = jsonDecode(utf8.decode(res.body));
    if (data is! Map || data['engine'] != 'rustdesk') return null;
    final script = data['script'];
    return script is String && script.isNotEmpty ? script : null;
  }

  /// One of the plugin's answers for the PC page: what is selected in Revit,
  /// the replay's steps and pictures. [path] comes from a web page, so it can
  /// only name a route of this plugin, and only to read it.
  Future<({int status, Object? body})> remotePcRead(
    String path, {
    required void Function() check,
  }) async {
    if (!_remotePcPath.hasMatch(path)) return (status: 400, body: null);
    final [route, ...rest] = path.split('?');
    final res = await _hostBrowserSend(
      'GET',
      _remotePcUri(route, rest.isEmpty ? null : rest.single),
      maxBytes: 4 * 1024 * 1024,
      check: check,
    );
    return (
      status: res.status,
      body: res.status == 200 ? jsonDecode(utf8.decode(res.body)) : null,
    );
  }

  /// The chat [session] works in this Revit (from a `selection` answer). While
  /// it is [running] the plugin leaves the Revit it already works in.
  Future<void> remotePcBind(
    String session,
    Map<String, dynamic> revit, {
    required void Function() check,
    bool running = false,
  }) async {
    final res = await _hostBrowserSend(
      'POST',
      _remotePcUri('bind'),
      body: {
        'session': session,
        'port': revit['port'],
        'pid': revit['pid'],
        'title': revit['where'] ?? '',
        'year': revit['year'] ?? '',
        if (running) 'running': true,
      },
      maxBytes: 16 * 1024,
      check: check,
    );
    if (res.status != 200) throw DashboardHttpException(res.status);
  }

  Uri _remotePcUri(String route, [String? query]) {
    final base = Uri.parse(_baseUrl);
    return base.replace(
      pathSegments: [
        ...base.pathSegments.where((s) => s.isNotEmpty),
        'api',
        'plugins',
        'koso_remote_pc',
        ...route.split('/'),
      ],
      query: query,
    );
  }
}
