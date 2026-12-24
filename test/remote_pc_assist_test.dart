// Talking to the agent from the PC page: what the web page may ask, what is
// said to the chat, and the panel that answers.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/models/attachment_draft.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/remote_workspace.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/data/remote_pc_assist.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:hermes_android/nextgen/ui/remote_pc_page.dart';
import 'package:hermes_android/nextgen/ui/remote_pc_panel.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_voice_composer_adapter.dart';

const _picked = {
  'state': 'ok',
  'label': 'Cột 500x500',
  'detail': 'Id 284486',
  'context': 'Revit 2025, cổng MCP 8081. Id: 284486. QUY ƯỚC',
  'rules': 'QUY ƯỚC',
  'port': 8081,
  'pid': 7,
  'year': '2025',
  'where': 'Tower',
};

class _Page {
  _Page({this.voice, Map<String, Object?>? answers, this.refuse = false}) {
    assist = NgRemotePcAssist(
      read: (path) async {
        asked.add(path);
        final body = (answers ?? const {'selection': _picked})[path];
        if (body == null) throw StateError('offline');
        return (status: 200, body: body);
      },
      say: (words) async {
        if (refuse) throw StateError('refused');
        said.add(words);
      },
      toPage: told.add,
      onPanel: () => panels++,
      onOpenChat: (session, profile) => opened.add('$session@$profile'),
      microphone: (taken) async => told.add({'microphone': taken}),
      voice: () => voice!,
    );
  }
  final FakeVoiceComposerAdapter? voice;
  final bool refuse;
  late final NgRemotePcAssist assist;
  final asked = <String>[], opened = <String>[];
  final said = <RemotePcWords>[];
  final told = <Map<String, Object?>>[];
  int panels = 0;

  void send(Map<String, Object?> message) =>
      assist.onMessage(jsonEncode({'key': assist.key, ...message}));
  Future<void> press([Map<String, Object?> more = const {}]) async {
    send({'do': 'talk', 'on': true, 'selection': true, ...more});
    await pumpEventQueue();
  }

  Future<void> letGo({bool send = true}) async {
    this.send({'do': 'talk', 'on': false, 'send': send});
    await pumpEventQueue();
  }

  List<Object?> get states => [
    for (final m in told)
      if (m['event'] == 'talk') m['state'],
  ];
}

SavedConnection _conn() => SavedConnection(
  id: 'c1',
  label: 'Home',
  host: '10.0.0.5',
  port: 9119,
  apiKey: '',
  desktopGatewayUrl: 'http://10.0.0.5:9119',
  singleLogin: true,
  dashboardProxied: true,
  signInMethod: 'none',
);

class _Gateway extends NextGenGateway {
  _Gateway(super.connection, {super.dashboard});
  @override
  void start() {}
}

class _Chat extends NgChatController {
  _Chat(super.gateway, {this.known, this.busy = false, this.accepts = true});
  String? known;
  bool busy;
  final bool accepts;
  final done = <String>[];

  @override
  bool get running => busy;
  @override
  String? get storedId => known;
  @override
  Future<bool> send(
    String text, {
    List<AttachmentDraft> attachments = const [],
    String? composerImageText,
    String? submissionId,
    String? display,
    bool hidden = false,
    WorkspaceTarget? fleetTarget,
    Map<String, Object> promptParams = const {},
  }) async {
    done.add('send|$display|$text');
    items.add(NgUserItem('u${items.length}', display ?? text));
    known ??= 'born';
    return accepts;
  }

  @override
  Future<void> steer(String text) async => done.add('steer|$text');
  @override
  Future<void> stop({bool parkLocalQueue = true}) async => done.add('stop');
  @override
  bool answerClarify(List<List<String>> answers) {
    done.add('answer|$answers');
    request = null;
    notifyListeners();
    return true;
  }

  @override
  bool answerApproval(String choice, {NgInputRequest? expected}) {
    done.add('approve|$choice|${identical(expected, request)}');
    return true;
  }

  @override
  Future<bool> acknowledgeApprovalVisible(NgInputRequest visible) async {
    done.add('seen');
    return true;
  }

  void changed() => notifyListeners();
}

NgInputRequest _ask(String method, Map<String, dynamic> params) =>
    NgInputRequest.parse(
      NgServerRequest(
        GatewayServerRequest.forTesting(
          id: 'r1',
          method: method,
          params: params,
        ),
      ),
    )!;

Widget _app(Widget child) => MaterialApp(
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  theme: nextGenTheme(Brightness.light, NextGenLook.instance),
  home: child,
);

void main() {
  group('the web page', () {
    test('is heard only with this visit\'s key', () async {
      final page = _Page();
      for (final raw in [
        'not json',
        '[]',
        jsonEncode({'do': 'panel'}),
        jsonEncode({'do': 'panel', 'key': 'guess'}),
      ]) {
        page.assist.onMessage(raw);
      }
      expect(page.panels, 0);
      page.send({'do': 'panel'});
      page.send({'do': 'open', 'session': 's9', 'profile': 'p'});
      page.send({'do': 'open', 'session': 5});
      page.send({'do': 'say', 'text': 'xoá hết'});
      await pumpEventQueue();
      expect(page.panels, 1);
      expect(page.opened, ['s9@p']);
      expect(page.said, isEmpty);
      page.assist.dispose();
      page.send({'do': 'panel'});
      expect(page.panels, 1);
    });

    test('gets the plugin\'s answers by number', () async {
      final page = _Page(answers: const {'steps?limit=80': {'steps': <Object>[]}});
      page.send({'do': 'get', 'id': 4, 'path': 'steps?limit=80'});
      page.send({'do': 'get', 'id': 5, 'path': 'steps/1/after'});
      await pumpEventQueue();
      expect(page.told, [
        {'id': 4, 'status': 200, 'body': {'steps': <Object>[]}},
        {'id': 5, 'status': 0, 'body': null},
      ]);
    });
  });

  group('hold to talk', () {
    test('his words go with what is selected', () async {
      final voice = FakeVoiceComposerAdapter(finalTranscriptOnStop: 'Đổi thành 600x600');
      final page = _Page(voice: voice);
      await page.press();
      voice.emitPartial('Đổi thành');
      await page.letGo();
      expect(page.states, ['listening', 'listening', 'listening', 'sending', 'sent']);
      expect(page.told, contains(equals({'event': 'selection', 'body': _picked})));
      final words = page.said.single;
      expect(words.shown, 'Cột 500x500 · Id 284486\nĐổi thành 600x600');
      expect(words.sent, '${words.shown}\n\n${_picked['context']}');
      expect(words.revit?['port'], 8081);
      expect(page.asked, ['selection']);
      final order = [
        for (final m in page.told) m['microphone'] ?? m['state'] ?? m['event'],
      ];
      expect(order.first, true);
      expect(order.indexOf(false), lessThan(order.indexOf('sending')));
      expect(order.where((m) => m == false), hasLength(1));
    });

    test('the microphone is given back however it ends', () async {
      List<Object?> held(_Page page) => [
        for (final m in page.told)
          if (m.containsKey('microphone')) m['microphone'],
      ];
      final slid = _Page(voice: FakeVoiceComposerAdapter());
      await slid.press();
      await slid.letGo(send: false);
      expect(held(slid), [true, false]);
      final refused = _Page(
        voice: FakeVoiceComposerAdapter(initializationSucceeds: false),
      );
      await refused.press();
      expect(held(refused), [true, false]);
      final left = _Page(voice: FakeVoiceComposerAdapter());
      await left.press();
      left.assist.dispose();
      await pumpEventQueue();
      expect(held(left), [true, false]);
    });

    test('sliding away sends nothing', () async {
      final voice = FakeVoiceComposerAdapter(finalTranscriptOnStop: 'x');
      final page = _Page(voice: voice);
      await page.press();
      voice.emitPartial('nhầm rồi');
      await page.letGo(send: false);
      expect(page.said, isEmpty);
      expect((voice.cancelCount, voice.stopCount), (1, 0));
      expect(page.states.last, 'idle');
    });

    test('silence, a refusal and a failed send are told', () async {
      final quiet = _Page(voice: FakeVoiceComposerAdapter());
      await quiet.press();
      await quiet.letGo();
      expect(quiet.states.last, 'empty');

      final refused = _Page(
        voice: FakeVoiceComposerAdapter(initializationSucceeds: false),
      );
      await refused.press();
      await refused.letGo();
      expect(refused.states, ['denied']);

      final failed = _Page(
        voice: FakeVoiceComposerAdapter(finalTranscriptOnStop: 'x'),
        refuse: true,
      );
      await failed.press();
      await failed.letGo();
      expect(failed.states.last, 'error');
    });

    test('the question for the microphone may take the finger away', () async {
      final voice = FakeVoiceComposerAdapter(finalTranscriptOnStop: 'x');
      final page = _Page(voice: voice);
      page.send({'do': 'talk', 'on': true, 'selection': true});
      page.send({'do': 'talk', 'on': false, 'send': false});
      await pumpEventQueue();
      expect(page.states, contains('ready'));
      expect(voice.listenCount, 0);
      await page.press();
      await page.letGo();
      expect(page.said.single.spoken, 'x');
    });

    test('a dropped selection keeps the rules', () async {
      final page = _Page(
        voice: FakeVoiceComposerAdapter(finalTranscriptOnStop: 'Mở sheet'),
      );
      await page.press({'selection': false});
      await page.letGo();
      expect(page.said.single.shown, 'Mở sheet');
      expect(page.said.single.context, 'QUY ƯỚC');
    });

    test('a replayed step brings its brief', () async {
      final page = _Page(
        voice: FakeVoiceComposerAdapter(finalTranscriptOnStop: 'Sai cao độ'),
        answers: const {
          'steps/12/brief': {'label': 'Đổi 8 cột', 'text': 'Bước cần xem lại'},
        },
      );
      await page.press({'step': 12, 'selection': false});
      await page.letGo();
      expect(page.said.single.shown, 'Đổi 8 cột\nSai cao độ');
      expect(page.said.single.context, 'Bước cần xem lại');
      expect(page.said.single.step, 12);
    });

    test('without an answer from the PC the words still go', () async {
      final page = _Page(
        voice: FakeVoiceComposerAdapter(finalTranscriptOnStop: 'Dừng lại'),
        answers: const {},
      );
      await page.press();
      await page.letGo();
      expect(page.said.single.sent, 'Dừng lại');
    });
  });

  group('to the chat', () {
    late _Gateway gateway;
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      gateway = _Gateway(_conn());
    });
    tearDown(() => gateway.dispose());

    const words = RemotePcWords(
      'Đổi',
      about: 'Cột',
      context: 'ctx',
      revit: {'port': 8081, 'pid': 7},
    );
    Future<List<String>> deliver(_Chat chat, [RemotePcWords said = words]) async {
      await remotePcDeliver(
        chat,
        said,
        bind: (session, revit) async =>
            chat.done.add('bind|$session|${revit['port']}'),
      );
      final done = chat.done;
      chat.dispose();
      return done;
    }

    test('an idle chat gets a prompt, a busy one guidance', () async {
      expect(await deliver(_Chat(gateway, known: 's1')), [
        'bind|s1|8081',
        'send|Cột\nĐổi|Cột\nĐổi\n\nctx',
      ]);
      expect(await deliver(_Chat(gateway, known: 's1', busy: true)), [
        'bind|s1|8081',
        'steer|Cột\nĐổi\n\nctx',
      ]);
    });

    test('a new chat is tied to the Revit once it exists', () async {
      expect(await deliver(_Chat(gateway)), [
        'send|Cột\nĐổi|Cột\nĐổi\n\nctx',
        'bind|born|8081',
      ]);
    });

    test('his words answer the question the agent asks', () async {
      final chat = _Chat(gateway, known: 's1', busy: true)
        ..request = _ask('clarify', {
          'question': 'Sửa 8 cột?',
          'choices': ['Duyệt', 'Không'],
        });
      expect(await deliver(chat), ['answer|[[Đổi]]']);
    });

    test('an approval is never answered by voice', () async {
      final chat = _Chat(gateway, known: 's1', busy: true)
        ..request = _ask('approval', {'command': 'rm x'});
      expect(await deliver(chat), ['bind|s1|8081', 'steer|Cột\nĐổi\n\nctx']);
    });

    test('a refused prompt is an error', () async {
      final chat = _Chat(gateway, known: 's1', accepts: false);
      await expectLater(deliver(chat), throwsStateError);
      chat.dispose();
    });
  });

  testWidgets('the panel shows the turn and answers its question', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final gateway = _Gateway(_conn());
    final chat = _Chat(gateway, known: 's1', busy: true)..title = 'Cột tầng 2';
    chat.items
      ..add(NgAssistantItem('a0')..text = 'câu trả lời cũ')
      ..add(NgUserItem('u1', 'Đổi thành 600x600'))
      ..add(NgAssistantItem('a1')..text = 'Tầng 2 có **8 cột**');
    var opened = 0, closed = 0;
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: Align(
            alignment: Alignment.topRight,
            child: SizedBox(
              width: 350,
              height: 600,
              child: Column(
                children: [
                  Flexible(
                    child: NgRemotePcPanel(
                      chat: chat,
                      onClose: () => closed++,
                      onOpenChat: () => opened++,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('Cột tầng 2'), findsOneWidget);
    expect(find.text('Đổi thành 600x600'), findsOneWidget);
    expect(find.textContaining('8 cột', findRichText: true), findsWidgets);
    expect(find.textContaining('câu trả lời cũ'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await tester.tap(find.byKey(const Key('ng-pc-panel-stop')));
    await tester.tap(find.byKey(const Key('ng-pc-panel-open')));
    await tester.tap(find.byKey(const Key('ng-pc-panel-close')));
    expect(chat.done, ['stop']);
    expect((opened, closed), (1, 1));

    chat.request = _ask('clarify', {
      'question': 'Đổi 8 cột sang 600x600?',
      'choices': ['Duyệt', 'Không'],
    });
    chat.changed();
    await tester.pump();
    expect(find.text('Đổi 8 cột sang 600x600?'), findsOneWidget);
    await tester.tap(find.text('Duyệt'));
    await tester.pump();
    expect(chat.done.last, 'answer|[[Duyệt]]');
    expect(find.byKey(const Key('ng-pc-panel-request')), findsNothing);

    chat.request = _ask('approval', {
      'command': 'python x.py',
      'description': 'chạy script',
      'choices': ['once', 'deny'],
    });
    chat.changed();
    await tester.pump();
    expect(chat.done.last, 'seen');
    await tester.tap(find.text('Deny'));
    expect(chat.done.last, 'approve|deny|true');

    // Something to type is answered in the whole chat.
    chat.request = _ask('clarify', {'question': 'Tên sheet?'});
    chat.changed();
    await tester.pump();
    await tester.tap(find.text('Answer'));
    expect(opened, 2);

    await tester.pumpWidget(const SizedBox());
    chat.dispose();
    gateway.dispose();
    await tester.pump(const Duration(seconds: 30));
  });

  testWidgets('from the button in the page to the agent and back', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final conn = _conn();
    final posts = <Object?>[];
    final gateway = _Gateway(
      conn,
      dashboard: DashboardClient.fromConnection(
        conn,
        httpClient: MockClient((request) async {
          if (request.method == 'POST') posts.add(jsonDecode(request.body));
          return http.Response.bytes(utf8.encode(jsonEncode(_picked)), 200);
        }),
      ),
    );
    final chat = _Chat(gateway);
    final stored = <String>[];
    late NgRemotePcAssist assist;
    await tester.pumpWidget(
      _app(
        NgScope(
          connManager: ConnectionManager(prefs),
          gateway: gateway,
          connections: [conn],
          switchTo: (_) async {},
          addGateway: () async {},
          signOut: (_) async {},
          reload: () async {},
          signInAgain: () async {},
          child: Builder(
            builder: (context) => TextButton(
              onPressed: () {
                final scope = NgScope.of(context);
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => NgScope(
                      connManager: scope.connManager,
                      gateway: gateway,
                      connections: [conn],
                      switchTo: (_) async {},
                      addGateway: () async {},
                      signOut: (_) async {},
                      reload: () async {},
                      signInAgain: () async {},
                      child: NgRemotePcPage(
                        newChat: () => chat,
                        openChat: stored.add,
                        debugStatus: () async => const RemotePcStatus(
                          pluginInstalled: true,
                          id: '123456789',
                        ),
                        debugView: (_) => const Text('screen'),
                        debugVoice: () => FakeVoiceComposerAdapter(
                          finalTranscriptOnStop: 'Đổi thành 600x600',
                        ),
                        debugAssist: (a) => assist = a,
                      ),
                    ),
                  ),
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    void send(Map<String, Object?> m) =>
        assist.onMessage(jsonEncode({'key': assist.key, ...m}));

    send({'do': 'panel'}); // no chat yet: nothing to show
    await tester.pump();
    expect(find.byType(NgRemotePcPanel), findsNothing);

    await tester.runAsync(() async {
      send({'do': 'talk', 'on': true, 'selection': true});
      await Future<void>.delayed(const Duration(milliseconds: 100));
      send({'do': 'talk', 'on': false, 'send': true});
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pump();
    expect(chat.done.single, startsWith('send|Cột 500x500 · Id 284486\n'));
    expect(posts, [
      {
        'session': 'born',
        'port': 8081,
        'pid': 7,
        'title': 'Tower',
        'year': '2025',
      },
    ]);
    expect(find.byType(NgRemotePcPanel), findsOneWidget);
    expect(find.text('screen'), findsOneWidget);

    send({'do': 'panel'});
    await tester.pump();
    expect(find.byType(NgRemotePcPanel), findsNothing);

    // A question from the agent brings the panel back.
    chat.request = _ask('clarify', {
      'question': 'Đổi 8 cột?',
      'choices': ['Duyệt', 'Không'],
    });
    chat.changed();
    await tester.pump();
    expect(find.text('Đổi 8 cột?'), findsOneWidget);
    await tester.tap(find.text('Không'));
    await tester.pump();
    expect(chat.done.last, 'answer|[[Không]]');

    // Another profile's chat stays closed; this one's opens in the app.
    send({'do': 'open', 'session': 's7', 'profile': 'other'});
    await tester.pumpAndSettle();
    expect(stored, isEmpty);
    expect(find.text('screen'), findsOneWidget);
    send({'do': 'open', 'session': 's7', 'profile': ''});
    await tester.pumpAndSettle();
    expect(stored, ['s7']);
    expect(find.text('open'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    chat.dispose();
    gateway.dispose();
    await tester.pump(const Duration(seconds: 30));
  });
}
