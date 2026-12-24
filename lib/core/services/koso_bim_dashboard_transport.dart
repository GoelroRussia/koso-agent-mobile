part of 'connection_manager.dart';

// Read-only `/api/plugins/koso-bim` routes of the PC's dashboard that feed the
// "Công việc" and "Lệnh MCP" pane: the working chats with their todo lists,
// and the journal of the MCP commands agents sent.

/// The server has no koso-bim plugin (its routes answer 404).
final class KosoBimMissing implements Exception {
  const KosoBimMissing();

  @override
  String toString() => 'Máy chủ chưa có plugin koso-bim';
}

/// A route answered `{"ok": false, "message": ...}` or an unexpected body.
final class KosoBimFailure implements Exception {
  const KosoBimFailure(this.message);

  final String message;

  @override
  String toString() => message;
}

extension KosoBimDashboardTransport on DashboardClient {
  /// GET /tasks/overview: every working chat as a card; with [session], also
  /// that chat's `detail`.
  Future<Map<String, dynamic>> kosoTasksOverview({
    String session = '',
    required void Function() check,
  }) => _kosoBimRead(const ['tasks', 'overview'], session, 'chats', check);

  /// GET /mcp/log: the MCP commands, newest first, with today's counts.
  Future<Map<String, dynamic>> kosoMcpLog({
    String session = '',
    required void Function() check,
  }) => _kosoBimRead(const ['mcp', 'log'], session, 'calls', check);

  Future<Map<String, dynamic>> _kosoBimRead(
    List<String> route,
    String session,
    String list,
    void Function() check,
  ) async {
    final base = Uri.parse(_baseUrl);
    final uri = base.replace(
      pathSegments: [
        ...base.pathSegments.where((s) => s.isNotEmpty),
        'api',
        'plugins',
        'koso-bim',
        ...route,
      ],
      queryParameters: session.isEmpty ? null : {'session': session},
    );
    final res = await _hostBrowserSend(
      'GET',
      uri,
      maxBytes: 8 * 1024 * 1024,
      check: check,
    );
    if (res.status == 404) throw const KosoBimMissing();
    if (res.status != 200) throw DashboardHttpException(res.status);
    final data = jsonDecode(utf8.decode(res.body));
    if (data is! Map<String, dynamic>) throw const KosoBimFailure('');
    if (data['ok'] != true || data[list] is! List) {
      final message = data['message'];
      throw KosoBimFailure(message is String ? message : '');
    }
    return data;
  }
}
