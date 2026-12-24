// The read-only `/api/plugins/koso-bim` routes of the "Công việc" pane.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

DashboardClient _client(http.Response answer, {void Function(Uri)? seen}) {
  final client = DashboardClient(
    host: 'gw.test',
    proxied: true,
    httpClient: MockClient((request) async {
      seen?.call(request.url);
      return answer;
    }),
  );
  addTearDown(client.close);
  return client;
}

http.Response _json(Object body) => http.Response(
  jsonEncode(body),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

void main() {
  test('reads the overview, with the detail of one chat', () async {
    final urls = <Uri>[];
    final client = _client(
      _json({
        'ok': true,
        'now': 100.0,
        'chats': [
          {'id': 'chat-a', 'title': 'Việc mẫu'},
        ],
      }),
      seen: urls.add,
    );
    final all = await client.kosoTasksOverview(check: () {});
    expect(urls.last.path, '/api/plugins/koso-bim/tasks/overview');
    expect(urls.last.queryParameters, isEmpty);
    expect((all['chats'] as List).single['title'], 'Việc mẫu');
    await client.kosoTasksOverview(session: 'chat-a', check: () {});
    expect(urls.last.queryParameters, {'session': 'chat-a'});
  });

  test('reads the MCP journal', () async {
    late Uri url;
    final log = await _client(
      _json({
        'ok': true,
        'now': 100.0,
        'calls': <Object>[],
        'focus': '',
        'today': {'count': 0, 'errors': 0},
      }),
      seen: (u) => url = u,
    ).kosoMcpLog(check: () {});
    expect(url.path, '/api/plugins/koso-bim/mcp/log');
    expect(log['today'], {'count': 0, 'errors': 0});
  });

  test('a server without the plugin says so in Vietnamese', () async {
    final client = _client(http.Response('{"detail":"Not Found"}', 404));
    await expectLater(
      client.kosoTasksOverview(check: () {}),
      throwsA(isA<KosoBimMissing>()),
    );
    expect('${const KosoBimMissing()}', 'Máy chủ chưa có plugin koso-bim');
  });

  test('a failed read keeps the route\'s message', () async {
    final client = _client(_json({'ok': false, 'message': 'db locked'}));
    await expectLater(
      client.kosoMcpLog(check: () {}),
      throwsA(
        isA<KosoBimFailure>().having((e) => e.message, 'message', 'db locked'),
      ),
    );
    // ok without the list, or not an object at all
    await expectLater(
      _client(_json({'ok': true})).kosoTasksOverview(check: () {}),
      throwsA(isA<KosoBimFailure>()),
    );
    await expectLater(
      _client(_json([1, 2])).kosoTasksOverview(check: () {}),
      throwsA(isA<KosoBimFailure>()),
    );
  });

  test('a refused sign-in is an error', () async {
    await expectLater(
      _client(http.Response('{}', 401)).kosoMcpLog(check: () {}),
      throwsA(isA<DashboardHttpException>()),
    );
  });
}
