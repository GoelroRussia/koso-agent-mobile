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

  test('the page reads only this plugin, and only plain paths', () async {
    final urls = <Uri>[];
    final client = _client(_json({'steps': <Object>[]}), seen: urls.add);
    Future<({int status, Object? body})> read(String path) =>
        client.remotePcRead(path, check: () {});
    expect((await read('steps?limit=80&all=1')).body, {'steps': <Object>[]});
    expect(urls.single.path, '/api/plugins/koso_remote_pc/steps');
    expect(urls.single.query, 'limit=80&all=1');
    await read('steps/12/after?small=1');
    expect(urls.last.path, '/api/plugins/koso_remote_pc/steps/12/after');
    for (final path in [
      '',
      '/steps',
      '../koso-bim/update',
      'steps/../../x',
      'steps%2f1',
      'https://evil.test',
      'steps?a=1#x',
      'a/b/c/d/e',
    ]) {
      expect((await read(path)).status, 400, reason: path);
    }
    expect(urls, hasLength(2));
  });

  test('a chat is tied to the Revit he pointed at', () async {
    late http.Request sent;
    final client = DashboardClient(
      host: 'gw.test',
      proxied: true,
      httpClient: MockClient((request) async {
        sent = request;
        return _json({'bound': true});
      }),
    );
    addTearDown(client.close);
    await client.remotePcBind('s1', const {
      'port': 8081,
      'pid': 7,
      'where': 'Tower',
      'year': '2025',
      'context': 'not sent',
    }, check: () {});
    expect(sent.method, 'POST');
    expect(sent.url.path, '/api/plugins/koso_remote_pc/bind');
    expect(jsonDecode(sent.body), {
      'session': 's1',
      'port': 8081,
      'pid': 7,
      'title': 'Tower',
      'year': '2025',
    });
  });

  test('a refused sign-in is an error', () {
    expect(
      _ask(http.Response('{}', 401)),
      throwsA(isA<DashboardHttpException>()),
    );
  });
}
