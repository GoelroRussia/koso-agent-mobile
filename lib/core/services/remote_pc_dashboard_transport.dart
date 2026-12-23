part of 'connection_manager.dart';

/// Closed `/api/plugins/koso_remote_pc` transport: the RustDesk ID of the
/// computer Hermes runs on (`hermes_plugins/koso_remote_pc`).
final _rustDeskId = RegExp(r'^[A-Za-z0-9_-]{6,32}$');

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
    final base = Uri.parse(_baseUrl);
    final res = await _hostBrowserSend(
      'GET',
      base.replace(
        pathSegments: [
          ...base.pathSegments.where((s) => s.isNotEmpty),
          'api',
          'plugins',
          'koso_remote_pc',
          'status',
        ],
      ),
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
}
