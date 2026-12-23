// The closed `/api/plugins/koso_remote_pc` transport.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

DashboardClient _client(http.Response answer, {void Function(Uri)? seen}) {
  final client = DashboardClient(
    host: 'gw.test',
    proxied: true,
    gatewayProfile: 'work',
    httpClient: MockClient((request) async {
      seen?.call(request.url);
      return answer;
    }),
  );
  addTearDown(client.close);
  return client;
}

Future<RemotePcStatus> _ask(
  http.Response answer, {
  void Function(Uri)? seen,
}) => _client(answer, seen: seen).remotePcStatus(check: () {});

http.Response _json(Object body) => http.Response(jsonEncode(body), 200);

void main() {
  test('reads the ID and leaves the profile to the server', () async {
    late Uri url;
    final status = await _ask(
      _json({'engine': 'rustdesk', 'installed': true, 'id': '123456789'}),
      seen: (u) => url = u,
    );
    expect(url.path, '/api/plugins/koso_remote_pc/status');
    expect(url.queryParameters, isEmpty);
    expect(status.pluginInstalled, isTrue);
    expect(status.id, '123456789');
  });

  test('no plugin, or another service on the route', () async {
    final missing = await _ask(http.Response('{"detail":"Not Found"}', 404));
    expect(missing.pluginInstalled, isFalse);
    expect((await _ask(_json({'ok': true}))).pluginInstalled, isFalse);
  });

  test('an ID that could change the address is dropped', () async {
    for (final id in ['', '1/../2345678', '123456789?password=x', 123456789]) {
      final status = await _ask(_json({'engine': 'rustdesk', 'id': id}));
      expect(status.pluginInstalled, isTrue);
      expect(status.id, isEmpty, reason: '$id');
    }
  });

  test('the mouse controls, or null from an older plugin', () async {
    late Uri url;
    Future<String?> ask(http.Response answer) => _client(
      answer,
      seen: (u) => url = u,
    ).remotePcControls(check: () {});
    expect(await ask(_json({'engine': 'rustdesk', 'script': '0;'})), '0;');
    expect(url.path, '/api/plugins/koso_remote_pc/controls');
    expect(await ask(http.Response('{"detail":"Not Found"}', 404)), isNull);
    expect(await ask(_json({'script': '0;'})), isNull);
    expect(await ask(_json({'engine': 'rustdesk', 'script': 1})), isNull);
  });

  test('a refused sign-in is an error', () {
    expect(
      _ask(http.Response('{}', 401)),
      throwsA(isA<DashboardHttpException>()),
    );
  });
}
