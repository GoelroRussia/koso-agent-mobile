// Talking to the agent from the PC page: what the web page may ask, what is
// said to the chat, and the panel that answers.
import 'dart:async';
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

/// Its last words come when the test gives them.
class _SlowVoice extends FakeVoiceComposerAdapter {
  final stops = <Completer<String>>[];

  @override
  Future<void> stop() async {
    stopCount += 1;
    final words = Completer<String>();
    stops.add(words);
    emitFinal(await words.future);
  }
}

/// iOS asks him first whether the app may listen.
class _AskingVoice extends FakeVoiceComposerAdapter {
  _AskingVoice() : super(finalTranscriptOnStop: 'x');
  final answered = Completer<void>();

  @override
  Future<bool> initialize({
    required void Function(String) onStatus,
    required void Function(String) onError,
  }) async {
    await answered.future;
    return super.initialize(onStatus: onStatus, onError: onError);
  }
}

class _Page {
  _Page({
    this.voice,
    Map<String, Object?>? answers,
    this.refuse = false,
    bool Function()? touched,
    Object? Function()? question,
    Future<void>? firstTakes,
  }) {
    assist = NgRemotePcAssist(
      read: (path) async {
        asked.add(path);
        final body = (answers ?? const {'selection': _picked})[path];
        if (body == null) throw StateError('offline');
        return (status: 200, body: body);
      },
      say: (words) async {
        if (tries++ == 0) await firstTakes;
        if (refuse) throw StateError('refused');
        said.add(words);
      },
      toPage: told.add,
      onPanel: () => panels++,
      onOpenChat: (session, profile) => opened.add('$session@$profile'),
      onBar: bars.add,
      question: question,
      touched: touched,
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
  final bars = <bool>[];
  int panels = 0, tries = 0, number = 0;

  void send(Map<String, Object?> message) =>
      assist.onMessage(jsonEncode({'key': assist.key, ...message}));
  Future<void> press([Map<String, Object?> more = const {}]) async {
    send({
      'do': 'talk',
      'n': ++number,
      'on': true,
      'selection': true,
      ...more,
    });
    await pumpEventQueue();
  }

  Future<void> letGo({bool send = true}) async {
    this.send({'do': 'talk', 'n': number, 'on': false, 'send': send});
    await pumpEventQueue();
  }

  List<Object?> get states => [
    for (final m in told)
      if (m['event'] == 'talk') m['state'],
  ];

  /// Taken and given back, in order.
  List<Object?> get microphone => [
    for (final m in told)
      if (m.containsKey('microphone')) m['microphone'],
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

  /// The running turn's session, and why it refuses guidance.
  String? live = 'live';
  String? refusal;
  final done = <String>[];

  @override
  bool get running => busy;
  @override
  String? get storedId => known;
  @override
  String? get runtimeId => live;
  @override
  bool get draftOwnerCurrent => true;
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
  Future<void> steer(String text) async {
    done.add('steer|$text');
    items.add(
      NgUserItem('u${items.length}', text.trim(), steered: true)
        ..failure = refusal,
    );
  }

  @override
  void enqueue(
    String text, {
    List<AttachmentDraft> attachments = const [],
    String? composerImageText,
  }) => done.add('queue|$text');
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

  @override
  Future<NgModelSwitchResult> setModel({
    required String provider,
    required String model,
    bool confirm = false,
  }) async {
    done.add('model|$provider|$model');
    this.model = model;
    return const NgModelSwitchDone();
  }

  void changed() => notifyListeners();
}

NgInputRequest _ask(
  String method,
  Map<String, dynamic> params, {
  String id = 'r1',
}) => NgInputRequest.parse(
  NgServerRequest(
    GatewayServerRequest.forTesting(id: id, method: method, params: params),
  ),
)!;

NgInputRequest _mayI([String id = 'r1']) => _ask('clarify', {
  'question': 'Đổi 8 cột?',
  'choices': ['Duyệt', 'Không'],
}, id: id);

/// Stands for the web view, which must never start again.
class _Screen extends StatefulWidget {
  const _Screen();
  static int born = 0;

  @override
  State<_Screen> createState() => _ScreenState();
}

class _ScreenState extends State<_Screen> {
  @override
  void initState() {
    super.initState();
    _Screen.born++;
  }

  @override
  Widget build(BuildContext context) =>
      const SizedBox.expand(child: Text('screen'));
}

/// The PC page, opened from a page of the app.
class _Opened {
  _Opened(this.tester);
  final WidgetTester tester;
  final posts = <Object?>[];
  final stored = <String>[];
  final told = <Map<String, Object?>>[];
  late final _Gateway gateway;
  late final _Chat chat;
  late NgRemotePcAssist assist;

  void send(Map<String, Object?> m) =>
      assist.onMessage(jsonEncode({'key': assist.key, ...m}));

  Finder get panel => find.byType(NgRemotePcPanel);

  Future<void> end() async {
    await tester.pumpWidget(const SizedBox());
    chat.dispose();
    gateway.dispose();
    await tester.pump(const Duration(seconds: 30));
  }
}

Future<_Opened> _openPage(
  WidgetTester tester, {
  required FakeVoiceComposerAdapter voice,
  bool fromChat = false,
  List<String> recentModels = const [],
}) async {
  SharedPreferences.setMockInitialValues({
    NextGenPreferences.recentModelsKey: recentModels,
  });
  final prefs = await SharedPreferences.getInstance();
  final page = _Opened(tester);
  final conn = _conn();
  page.gateway = _Gateway(
    conn,
    dashboard: DashboardClient.fromConnection(
      conn,
      httpClient: MockClient((request) async {
        if (request.method == 'POST') page.posts.add(jsonDecode(request.body));
        return http.Response.bytes(utf8.encode(jsonEncode(_picked)), 200);
      }),
    ),
  );
  page.chat = _Chat(page.gateway, known: fromChat ? 's1' : null);
  Widget scoped(Widget child) => NgScope(
    connManager: ConnectionManager(prefs),
    gateway: page.gateway,
    connections: [conn],
    switchTo: (_) async {},
    addGateway: () async {},
    signOut: (_) async {},
    reload: () async {},
    signInAgain: () async {},
    child: child,
  );
  await tester.pumpWidget(
    _app(
      Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => scoped(
                NgRemotePcPage(
                  chat: fromChat ? page.chat : null,
                  newChat: () => page.chat,
                  openChat: page.stored.add,
                  debugStatus: () async =>
                      const RemotePcStatus(pluginInstalled: true, id: '123456789'),
                  debugView: (_) => const _Screen(),
                  debugVoice: () => voice,
                  debugAssist: (a) => page.assist = a,
                  debugToPage: page.told.add,
                ),
              ),
            ),
          ),
          child: const Text('open'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return page;
}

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
      page.send({'do': 'bar', 'on': true});
      page.send({'do': 'bar', 'on': 'x'});
      expect(page.bars, [true, false]);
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
      final voice = FakeVoiceComposerAdapter(
        finalTranscriptOnStop: 'Đổi thành 600x600',
      );
      final page = _Page(voice: voice);
      await page.press();
      voice.emitPartial('Đổi thành');
      await page.letGo();
      expect(page.states, ['listening', 'listening', 'sending', 'sent']);
      expect(page.told.where((m) => m['event'] == 'talk').map((m) => m['n']), [
        1,
        1,
        1,
        1,
      ]);
      expect(
        page.told,
        contains(equals({'event': 'selection', 'body': _picked})),
      );
      final words = page.said.single;
      expect(words.shown, 'Cột 500x500 · Id 284486\nĐổi thành 600x600');
      expect(words.sent, '${words.shown}\n\n${_picked['context']}');
      expect(words.revit?['port'], 8081);
      expect(page.asked, ['selection']);
      final order = [
        for (final m in page.told) m['microphone'] ?? m['state'] ?? m['event'],
      ];
      expect(order.indexOf(true), lessThan(order.indexOf('listening')));
      expect(order.indexOf(false), lessThan(order.indexOf('sending')));
      expect(page.microphone, [true, false]);
    });

    test('the microphone is given back however it ends', () async {
      final slid = _Page(voice: FakeVoiceComposerAdapter());
      await slid.press();
      await slid.letGo(send: false);
      expect(slid.microphone, [true, false]);
      final refused = _Page(
        voice: FakeVoiceComposerAdapter(initializationSucceeds: false),
      );
      await refused.press();
      expect(refused.microphone, [true, false]);
      final left = _Page(voice: FakeVoiceComposerAdapter());
      await left.press();
      left.assist.dispose();
      await pumpEventQueue();
      expect(left.microphone, [true, false]);
      expect((left.voice!.cancelCount, left.voice!.disposeCount), (1, 1));
    });

    test('pressing again loses neither sentence', () async {
      final voice = _SlowVoice();
      final page = _Page(voice: voice);
      await page.press();
      await page.letGo();
      await page.press();
      expect(voice.listenCount, 1); // the first one's last words come first
      voice.stops[0].complete('một');
      await pumpEventQueue();
      expect(page.said.single.spoken, 'một');
      expect(voice.listenCount, 2);
      expect(page.microphone, [true, true]);
      await page.letGo();
      voice.stops[1].complete('hai');
      await pumpEventQueue();
      expect(page.said.map((w) => w.spoken), ['một', 'hai']);
      expect(page.microphone, [true, true, false]);
    });

    test('a slip while the last words still come cuts nothing', () async {
      final voice = _SlowVoice();
      final page = _Page(voice: voice);
      await page.press();
      await page.letGo();
      await page.press();
      await page.letGo(send: false);
      expect(voice.cancelCount, 0);
      voice.stops.single.complete('một');
      await pumpEventQueue();
      expect(page.said.single.spoken, 'một');
      expect(voice.listenCount, 1);
      expect(page.microphone, [true, false]);
    });

    test('sentences arrive in the order he said them', () async {
      final gate = Completer<void>();
      final voice = FakeVoiceComposerAdapter(finalTranscriptOnStop: 'một');
      final page = _Page(voice: voice, firstTakes: gate.future);
      await page.press();
      await page.letGo();
      voice.finalTranscriptOnStop = 'hai';
      await page.press();
      await page.letGo();
      expect(page.said, isEmpty);
      gate.complete();
      await pumpEventQueue();
      expect(page.said.map((w) => w.spoken), ['một', 'hai']);
    });

    test('words he let go before he left still arrive', () async {
      final voice = _SlowVoice();
      final page = _Page(voice: voice);
      await page.press();
      await page.letGo();
      page.assist.dispose();
      final told = page.states.length;
      voice.stops.single.complete('Dời dầm xuống 50');
      await pumpEventQueue();
      expect(page.said.single.spoken, 'Dời dầm xuống 50');
      expect(page.states, hasLength(told)); // the page is gone
      expect(voice.disposeCount, 1);
      expect(page.microphone, [true, false]);
    });

    test('the page cannot open the microphone without a finger', () async {
      final voice = FakeVoiceComposerAdapter();
      var finger = false;
      final page = _Page(voice: voice, touched: () => finger);
      await page.press();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(voice.listenCount, 0);
      expect(page.states, ['untouched']);
      finger = true;
      await page.press();
      expect(voice.listenCount, 1);
    });

    test('an end under his finger is told, and its words still go', () async {
      final voice = FakeVoiceComposerAdapter();
      final page = _Page(voice: voice);
      await page.press();
      voice.emitFinal('nửa câu');
      expect(page.states.last, 'ended');
      voice.emitFinal(''); // an empty end does not take them away
      voice.emitError('error_network');
      expect(page.told.last['why'], 'error_network');
      await page.letGo();
      expect(page.said.single.spoken, 'nửa câu');
    });

    test('they answer only what the agent had asked by then', () async {
      Object? waiting = 'the first question';
      final page = _Page(
        voice: FakeVoiceComposerAdapter(finalTranscriptOnStop: 'ok'),
        question: () => waiting,
      );
      await page.press();
      waiting = 'a later one';
      await page.letGo();
      expect(page.said.single.question, 'the first question');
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
      expect(failed.told.last['text'], 'refused');
    });

    test('the question for the microphone may take the finger away', () async {
      final voice = _AskingVoice();
      final page = _Page(voice: voice);
      await page.press();
      await page.letGo(send: false);
      voice.answered.complete();
      await pumpEventQueue();
      expect(page.states, ['idle', 'ready']);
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

    test('without an answer from the PC the words and the rule go', () async {
      final page = _Page(
        voice: FakeVoiceComposerAdapter(finalTranscriptOnStop: 'Dừng lại'),
        answers: const {},
      );
      await page.press();
      await page.letGo();
      expect(page.said.single.shown, 'Dừng lại');
      expect(page.said.single.sent, contains('clarify'));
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
    const guided = ['bind|s1|8081|running', 'steer|Cột\nĐổi\n\nctx'];
    Future<List<String>> deliver(_Chat chat, [RemotePcWords said = words]) async {
      try {
        await remotePcDeliver(
          chat,
          said,
          bind: (session, revit, {required bool running}) async => chat.done.add(
            'bind|$session|${revit['port']}${running ? '|running' : ''}',
          ),
        );
      } finally {
        chat.dispose();
      }
      return chat.done;
    }

    test('an idle chat gets a prompt, a busy one guidance', () async {
      expect(await deliver(_Chat(gateway, known: 's1')), [
        'bind|s1|8081',
        'send|Cột\nĐổi|Cột\nĐổi\n\nctx',
      ]);
      expect(await deliver(_Chat(gateway, known: 's1', busy: true)), guided);
    });

    test('a turn whose session is still being made gets them next', () async {
      final chat = _Chat(gateway, busy: true)..live = null;
      expect(await deliver(chat), ['queue|Cột\nĐổi\n\nctx']);
    });

    test('a new chat is tied to the Revit once it exists', () async {
      expect(await deliver(_Chat(gateway)), [
        'send|Cột\nĐổi|Cột\nĐổi\n\nctx',
        'bind|born|8081',
      ]);
    });

    test('a new chat is named after his words, not the rules', () async {
      Future<String?> named(String spoken, {String? known}) async {
        final chat = _Chat(gateway, known: known);
        await deliver(chat, RemotePcWords(spoken, about: 'Cột', context: 'ctx'));
        return chat.firstTitle;
      }

      expect(await named(' Đổi  cột này\nthành 600 '), 'Đổi cột này thành 600');
      expect(await named('Đổi', known: 's1'), isNull);
      final long = (await named('đổi cột này thành loại khác ' * 5))!;
      expect(long.length, lessThanOrEqualTo(60));
      expect(long, endsWith(' loại…'));
    });

    test('his words answer the question he was asked', () async {
      for (final heard in [_mayI(), null]) {
        final chat = _Chat(gateway, known: 's1', busy: true)..request = _mayI();
        // Null here: the very object; the other came again with a reconnect.
        expect(
          await deliver(
            chat,
            words.said('Đổi', question: heard ?? chat.request),
          ),
          ['answer|[[Đổi]]'],
        );
      }
    });

    test('but not one that came while he spoke', () async {
      for (final heard in [null, _mayI('r0')]) {
        final chat = _Chat(gateway, known: 's1', busy: true)..request = _mayI();
        expect(await deliver(chat, words.said('Đổi', question: heard)), guided);
      }
    });

    test('an approval is never answered by voice', () async {
      final chat = _Chat(gateway, known: 's1', busy: true)
        ..request = _ask('approval', {'command': 'rm x'});
      expect(
        await deliver(chat, words.said('Đổi', question: chat.request)),
        guided,
      );
    });

    test('what did not arrive is an error', () async {
      await expectLater(
        deliver(_Chat(gateway, known: 's1', accepts: false)),
        throwsStateError,
      );
      await expectLater(
        deliver(
          _Chat(gateway, known: 's1', busy: true)..refusal = 'turn changed',
        ),
        throwsA(
          isA<StateError>().having((e) => e.message, 'why', 'turn changed'),
        ),
      );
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
    var opened = 0, closed = 0, models = 0;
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
                      onModel: () => models++,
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
    const settled = Duration(milliseconds: 700);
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

    // Who answers him: a new chat has the server's default until it is made.
    expect(find.text('Default model'), findsOneWidget);
    chat.model = 'upstage/solar-mini-4-5:free';
    chat.changed();
    await tester.pump();
    await tester.tap(find.text('solar-mini-4-5:free'));
    expect(models, 1);

    chat.request = _mayI();
    chat.changed();
    await tester.pump();
    expect(find.text('Đổi 8 cột?'), findsOneWidget);
    await tester.tap(find.text('Duyệt')); // a tap meant for what was there before
    await tester.pump();
    expect(chat.done, ['stop']);
    await tester.pump(settled);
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
    await tester.pump(settled);
    await tester.tap(find.text('Deny'));
    expect(chat.done.last, 'approve|deny|true');

    // Something to type is answered in the whole chat.
    chat.request = _ask('clarify', {'question': 'Tên sheet?'});
    chat.changed();
    await tester.pump();
    await tester.pump(settled);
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
    final page = await _openPage(
      tester,
      voice: FakeVoiceComposerAdapter(
        finalTranscriptOnStop: 'Đổi thành 600x600',
      ),
    );
    final chat = page.chat;

    page.send({'do': 'panel'}); // no chat yet: nothing to show
    await tester.pump();
    expect(page.panel, findsNothing);

    await tester.runAsync(() async {
      page.send({'do': 'talk', 'n': 1, 'on': true, 'selection': true});
      await Future<void>.delayed(const Duration(milliseconds: 100));
      page.send({'do': 'talk', 'n': 1, 'on': false, 'send': true});
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pump();
    expect(chat.done.single, startsWith('send|Cột 500x500 · Id 284486\n'));
    expect(page.posts, [
      {
        'session': 'born',
        'port': 8081,
        'pid': 7,
        'title': 'Tower',
        'year': '2025',
      },
    ]);
    expect(page.panel, findsOneWidget);
    expect(find.text('screen'), findsOneWidget);

    page.send({'do': 'panel'});
    await tester.pump();
    expect(page.panel, findsNothing);

    // A question from the agent brings the panel back.
    chat.request = _mayI();
    chat.changed();
    await tester.pump();
    expect(find.text('Đổi 8 cột?'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 700));
    await tester.tap(find.text('Không'));
    await tester.pump();
    expect(chat.done.last, 'answer|[[Không]]');

    // Another profile's chat stays closed; this one's opens in the app, and
    // asking twice does not close the app's own page as well.
    page.send({'do': 'open', 'session': 's7', 'profile': 'other'});
    await tester.pumpAndSettle();
    expect(page.stored, isEmpty);
    expect(find.text('screen'), findsOneWidget);
    page.send({'do': 'open', 'session': 's7', 'profile': ''});
    page.send({'do': 'open', 'session': 's7', 'profile': ''});
    await tester.pumpAndSettle();
    expect(page.stored, ['s7']);
    expect(find.text('open'), findsOneWidget);
    await page.end();
  });

  testWidgets('a new chat takes the model he chose last', (tester) async {
    Future<List<String>> say(_Opened page) async {
      await tester.runAsync(() async {
        page.send({'do': 'talk', 'n': 1, 'on': true, 'selection': true});
        await Future<void>.delayed(const Duration(milliseconds: 100));
        page.send({'do': 'talk', 'n': 1, 'on': false, 'send': true});
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await tester.pump();
      final done = [...page.chat.done];
      await page.end();
      return done;
    }

    for (final (recent, fromChat, first) in [
      (['anthropic/claude-opus-5-5', 'nous/x'], false, 'model|anthropic|claude-opus-5-5'),
      (['nous/upstage/solar:free'], false, 'model|nous|upstage/solar:free'),
      (<String>[], false, 'send|'),
      // A chat he already has keeps its own.
      (['anthropic/claude-opus-5-5'], true, 'send|'),
    ]) {
      final page = await _openPage(
        tester,
        voice: FakeVoiceComposerAdapter(finalTranscriptOnStop: 'Đổi'),
        fromChat: fromChat,
        recentModels: recent,
      );
      final done = await say(page);
      expect(done.first, startsWith(first));
      expect(done.last, startsWith('send|'));
    }
  });

  testWidgets('the page takes no touch while the list of models is over it', (
    tester,
  ) async {
    final page = await _openPage(
      tester,
      voice: FakeVoiceComposerAdapter(),
      fromChat: true,
    );
    List<Object?> holds() => [
      for (final m in page.told)
        if (m['event'] == 'hold') m['on'],
    ];
    page.send({'do': 'panel'});
    await tester.pump();
    await tester.tap(find.byKey(const Key('ng-pc-panel-model')));
    await tester.pump();
    expect(holds(), [true]);
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(BottomSheet), findsOneWidget);

    await tester.tapAt(const Offset(5, 5)); // beside the list: it closes
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(BottomSheet), findsNothing);
    expect(holds(), [true]); // that touch may still be on its way
    await tester.pump(const Duration(milliseconds: 600));
    expect(holds(), [true, false]);
    await page.end();
  });

  testWidgets('words he let go arrive although he closed the page', (
    tester,
  ) async {
    final voice = _SlowVoice();
    final page = await _openPage(tester, voice: voice);
    await tester.runAsync(() async {
      page.send({'do': 'talk', 'n': 1, 'on': true, 'selection': true});
      await Future<void>.delayed(const Duration(milliseconds: 100));
      page.send({'do': 'talk', 'n': 1, 'on': false, 'send': true});
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.tap(find.byKey(const Key('ng-remote-pc-close')));
    await tester.pumpAndSettle();
    expect(find.text('screen'), findsNothing);
    expect(page.chat.done, isEmpty);
    await tester.runAsync(() async {
      voice.stops.single.complete('Đổi thành 600x600');
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pump();
    expect(page.chat.done.single, startsWith('send|Cột 500x500'));
    expect(page.posts, hasLength(1));
    expect(voice.disposeCount, 1);
    await page.end();
  });

  testWidgets('the chat never lies over the computer\'s picture', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1194, 834);
    _Screen.born = 0;
    final page = await _openPage(
      tester,
      voice: FakeVoiceComposerAdapter(),
      fromChat: true,
    );
    Rect picture() => tester.getRect(find.byType(_Screen));
    for (final (size, beside) in [
      (const Size(1194, 834), 844.0),
      (const Size(834, 1194), 834.0),
      (const Size(390, 800), 390.0),
    ]) {
      tester.view.physicalSize = size;
      await tester.pump();
      expect(picture().width, size.width);
      final whole = picture();
      page.send({'do': 'panel'});
      await tester.pump();
      expect(page.panel, findsOneWidget);
      expect(picture().overlaps(tester.getRect(page.panel)), isFalse);
      expect(picture().width, beside);
      page.send({'do': 'panel'});
      await tester.pump();
      expect(page.panel, findsNothing);
      expect(picture(), whole);
    }
    expect(_Screen.born, 1);
    await page.end();
  });

  testWidgets('the page\'s bar takes the place of the title row', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1180, 820);
    _Screen.born = 0;
    final page = await _openPage(
      tester,
      voice: FakeVoiceComposerAdapter(),
      fromChat: true,
    );
    final close = find.byKey(const Key('ng-remote-pc-close'));
    final reload = find.byKey(const Key('ng-remote-pc-reload'));
    Rect picture() => tester.getRect(find.byType(_Screen));
    Future<void> bar(bool on) async {
      page.send({'do': 'bar', 'on': on});
      await tester.pump();
    }

    expect(find.text('PC'), findsOneWidget);
    expect(picture(), const Rect.fromLTRB(0, 44, 1180, 820));

    // The view gets the row; Close and Reload stay at its ends.
    await bar(true);
    expect(find.text('PC'), findsNothing);
    expect(picture(), const Rect.fromLTRB(0, 0, 1180, 820));
    expect(tester.getRect(close), const Rect.fromLTRB(0, 0, 52, 48));
    expect(tester.getRect(reload), const Rect.fromLTRB(1128, 0, 1180, 48));

    // Beside the chat, and below it when upright, they stay with the bar.
    for (final size in [const Size(1180, 820), const Size(820, 1180)]) {
      tester.view.physicalSize = size;
      page.send({'do': 'panel'});
      await tester.pump();
      expect(page.panel, findsOneWidget);
      expect(tester.getRect(close).topLeft, picture().topLeft);
      expect(tester.getRect(reload).topRight, picture().topRight);
      expect(tester.getRect(reload).overlaps(tester.getRect(page.panel)), isFalse);
      page.send({'do': 'panel'});
      await tester.pump();
    }
    tester.view.physicalSize = const Size(1180, 820);

    // RustDesk's own page has no bar.
    await bar(false);
    expect(find.text('PC'), findsOneWidget);
    expect(picture(), const Rect.fromLTRB(0, 44, 1180, 820));
    expect(_Screen.born, 1);

    // Nor has a page that is only being loaded.
    await bar(true);
    await tester.tap(reload);
    await tester.pumpAndSettle();
    expect(find.text('PC'), findsOneWidget);
    await bar(true);
    await tester.tap(close);
    await tester.pumpAndSettle();
    expect(find.text('screen'), findsNothing);
    expect(find.text('open'), findsOneWidget);
    await page.end();
  });

  testWidgets('the microphone follows the finger, not the page', (
    tester,
  ) async {
    final voice = FakeVoiceComposerAdapter();
    final page = await _openPage(tester, voice: voice, fromChat: true);
    final screen = find.text('screen');
    await tester.tap(screen); // he has used the page
    await tester.pump(const Duration(seconds: 2));
    page.send({'do': 'talk', 'n': 1, 'on': true});
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(voice.listenCount, 0);

    // A finger opens it. Lifted, it closes even if the page says nothing.
    final finger = await tester.startGesture(tester.getCenter(screen));
    page.send({'do': 'talk', 'n': 2, 'on': true});
    await tester.pump();
    await tester.pump();
    expect(voice.listenCount, 1);

    // The panel would move the picture under that finger: it waits.
    page.chat.request = _mayI();
    page.chat.changed();
    await tester.pump();
    expect(page.panel, findsNothing);
    await finger.up();
    await tester.pump();
    expect(page.panel, findsOneWidget);
    expect(voice.cancelCount, 0);
    await tester.pump(const Duration(seconds: 3));
    expect(voice.cancelCount, 1);
    await page.end();
  });
}
