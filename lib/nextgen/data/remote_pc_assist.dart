// Talking to the agent from the PC page.
//
// The buttons are drawn in RustDesk's page by the `koso_remote_pc` plugin
// (`revit.js`), which only asks; this decides. That page is a third party's
// site, so it is not trusted: a message without this visit's key is dropped, it
// can read nothing but the plugin's own answers, and the words that reach a chat
// come from the microphone and the text about Revit from the plugin, never from
// the page. Approvals are answered in the app's own panel only.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../../core/services/android_voice_composer_adapter.dart';
import '../../core/services/voice_composer_adapter.dart';
import 'chat_controller.dart';

/// Added when the PC cannot give its own rules: the question before a change
/// must never depend on that answer.
const _ownRules =
    '[Nói từ iPad, có thể nghe nhầm. Trước khi SỬA model Revit phải gọi tool '
    'clarify, nêu rõ sửa gì, lựa chọn "Duyệt" và "Không"; được Duyệt mới sửa.]';

/// What he said, with what he was pointing at.
@immutable
class RemotePcWords {
  const RemotePcWords(
    this.spoken, {
    this.about = '',
    this.context = '',
    this.revit,
    this.step,
    this.question,
  });

  final String spoken;

  /// What is selected, or the step: the line above his words in the chat.
  final String about;

  /// For the agent: the file, the elements' ids, the rules of the PC page.
  final String context;

  /// The Revit it is about (`port`, `pid`, `where`, `year`).
  final Map<String, dynamic>? revit;

  /// The replayed step it is about.
  final int? step;

  /// What the agent was waiting on when he began to speak. Only that can be
  /// answered by his words; he has not heard of anything later.
  final Object? question;

  RemotePcWords said(String words, {Object? question}) => RemotePcWords(
    words,
    about: about,
    context: context,
    revit: revit,
    step: step,
    question: question,
  );

  String get shown => about.isEmpty ? spoken : '$about\n$spoken';
  String get sent => context.isEmpty ? shown : '$shown\n\n$context';

  /// The name of a chat that begins with these words. The server would also
  /// read the rules that go with them.
  String get title {
    final line = spoken.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (line.length <= 60) return line;
    final space = line.lastIndexOf(' ', 59);
    return '${line.substring(0, space > 20 ? space : 59)}…';
  }
}

/// The same question, also when a reconnect brought it again.
bool _sameQuestion(Object? heard, NgInputRequest now) =>
    identical(heard, now) ||
    heard is NgInputRequest &&
        heard.request.id == now.request.id &&
        heard.questions.length == 1 &&
        heard.questions.single.question == now.questions.single.question;

/// Gives his words to [chat]: they answer the one question he was asked, guide
/// a running turn, or start one. [bind] ties a stored chat to the Revit he
/// pointed at. Throws when they did not arrive.
Future<void> remotePcDeliver(
  NgChatController chat,
  RemotePcWords words, {
  required Future<void> Function(
    String session,
    Map<String, dynamic> revit, {
    required bool running,
  })
  bind,
}) async {
  final waiting = chat.request;
  if (words.step == null &&
      waiting != null &&
      waiting.kind == NgRequestKind.clarify &&
      waiting.questions.length == 1 &&
      _sameQuestion(words.question, waiting)) {
    final arrived = chat.answerClarify([
      [words.spoken],
    ]);
    if (!arrived) throw StateError(chat.error ?? '');
    return;
  }
  final revit = words.revit;
  final known = chat.storedId;
  if (revit != null && known != null) {
    // A running turn keeps the Revit it works in (the plugin sees to that), or
    // the rest of its commands would move too. The words name this one.
    await bind(known, revit, running: chat.running);
  }
  if (chat.running) {
    if (chat.runtimeId == null) {
      // Its session is still being made: guidance would be dropped.
      if (!chat.draftOwnerCurrent) throw StateError('');
      return chat.enqueue(words.sent);
    }
    await chat.steer(words.sent);
    final sent = words.sent.trim();
    final failure = chat.items
        .whereType<NgUserItem>()
        .where((item) => item.text == sent)
        .lastOrNull
        ?.failure;
    if (failure != null) throw StateError(failure);
    return;
  }
  if (known == null) chat.firstTitle = words.title;
  if (!await chat.send(words.sent, display: words.shown)) {
    throw StateError(chat.error ?? '');
  }
  // A new chat has its id only now. The agent's first look at Revit comes
  // after its first answer, so this is in time.
  final stored = chat.storedId;
  if (revit != null && known == null && stored != null) {
    await bind(stored, revit, running: false);
  }
}

/// One press of the talk button.
class _Hold {
  _Hold(this.number, this.about, this.question);

  /// The page's number for it, named in every answer about it.
  final int number;
  final Future<RemotePcWords> about;

  /// What the agent was waiting on at that moment.
  final Object? question;
  String heard = '';

  /// It has the microphone.
  bool live = false;
  bool over = false;
}

class NgRemotePcAssist {
  NgRemotePcAssist({
    required this.read,
    required this.say,
    required this.toPage,
    required this.onPanel,
    required this.onOpenChat,
    this.onBar,
    this.question,
    this.touched,
    this.microphone,
    VoiceComposerAdapter Function()? voice,
    this.localeId = 'vi_VN',
  }) : _makeVoice = voice ?? createVoiceComposerAdapter;

  /// GETs one of the plugin's routes.
  final Future<({int status, Object? body})> Function(String path) read;

  /// Gives the words to the chat; throws when they did not arrive. Also called
  /// after [dispose], for words he let go before he left.
  final Future<void> Function(RemotePcWords words) say;
  final void Function(Map<String, Object?> message) toPage;
  final VoidCallback onPanel;
  final void Function(String session, String profile) onOpenChat;

  /// The page's own bar shows in the place of the title row, or is gone again.
  final void Function(bool shown)? onBar;

  /// What the agent waits on now.
  final Object? Function()? question;

  /// Whether a finger is, or just was, on the page. The page alone cannot open
  /// the microphone.
  final bool Function()? touched;

  /// Takes the microphone from whatever else listens in the app (the wake
  /// word), and gives it back.
  final Future<void> Function(bool taken)? microphone;
  final String localeId;

  final VoiceComposerAdapter Function() _makeVoice;
  VoiceComposerAdapter? _voice;

  /// Named by every message of the page's own script.
  final String key = const Uuid().v4();

  bool _closed = false;
  bool _asked = false;
  _Hold? _hold;
  Timer? _lift;

  /// The microphone serves one press at a time: the next one waits here for
  /// the last words of the one before.
  Future<void>? _free;

  /// So do the sentences, or a later one could arrive first.
  Future<void>? _sent;

  void dispose() {
    _closed = true;
    _lift?.cancel();
    unawaited(_finish(false));
    unawaited(_release());
  }

  /// Not before the last words of a press he already let go.
  Future<void> _release() async {
    await _free;
    _voice?.dispose();
    _giveBack();
  }

  bool _taken = false;
  void _giveBack() {
    if (!_taken) return;
    _taken = false;
    unawaited(microphone?.call(false));
  }

  void onMessage(String raw) {
    if (_closed) return;
    final Object? m;
    try {
      m = jsonDecode(raw);
    } on FormatException {
      return;
    }
    if (m is! Map || m['key'] != key) return;
    switch (m['do']) {
      case 'get':
        final id = m['id'], path = m['path'];
        if (id is int && path is String) unawaited(_answer(id, path));
      case 'talk':
        final number = m['n'], step = m['step'];
        if (number is! int) return;
        if (m['on'] == true) {
          unawaited(
            _listen(number, step is int ? step : null, m['selection'] == true),
          );
        } else if (_hold?.number == number) {
          unawaited(_finish(m['send'] == true));
        }
      case 'panel':
        onPanel();
      case 'bar':
        onBar?.call(m['on'] == true);
      case 'open':
        final session = m['session'], profile = m['profile'];
        if (session is String && session.isNotEmpty) {
          onOpenChat(session, profile is String ? profile : '');
        }
    }
  }

  void tell(Map<String, Object?> message) {
    if (!_closed) toPage(message);
  }

  void _talk(int number, String state, [String text = '', String why = '']) =>
      tell({
        'event': 'talk',
        'n': number,
        'state': state,
        'text': text,
        if (why.isNotEmpty) 'why': why,
      });

  Future<void> _answer(int id, String path) async {
    var status = 0;
    Object? body;
    try {
      final got = await read(path);
      status = got.status;
      body = got.body;
    } catch (e) {
      debugPrint('PC page: $path: $e');
    }
    tell({'id': id, 'status': status, 'body': body});
  }

  // ── Hold to talk ─────────────────────────────────────────────────────

  Future<Map<String, dynamic>?> _ask(String path) async {
    try {
      final got = await read(path).timeout(const Duration(seconds: 8));
      final body = got.body;
      if (got.status == 200 && body is Map<String, dynamic>) return body;
    } catch (e) {
      debugPrint('PC page: $path: $e');
    }
    return null;
  }

  /// Without an answer from the PC his words still go, with [_ownRules].
  Future<RemotePcWords> _pointedAt(int? step, bool selection) async {
    if (step != null) {
      final brief = await _ask('steps/$step/brief');
      return RemotePcWords(
        '',
        about: '${brief?['label'] ?? '#$step'}',
        context: '${brief?['text'] ?? _ownRules}',
        step: step,
      );
    }
    final found = await _ask('selection');
    if (found == null) return const RemotePcWords('', context: _ownRules);
    if (selection) tell({'event': 'selection', 'body': found});
    return RemotePcWords(
      '',
      about: selection && found['state'] == 'ok'
          ? '${found['label']} · ${found['detail']}'
          : '',
      context: '${found[selection ? 'context' : 'rules'] ?? _ownRules}',
      revit: found['port'] is int && found['pid'] is int ? found : null,
    );
  }

  /// The app sees a touch before the page does; the wait is for when it does
  /// not.
  Future<bool> _fingerDown() async {
    final touched = this.touched;
    if (touched == null || touched()) return true;
    await Future<void>.delayed(const Duration(milliseconds: 250));
    return touched();
  }

  Future<void> _listen(int number, int? step, bool selection) async {
    if (_hold != null) return _talk(number, 'untouched');
    final hold = _hold = _Hold(
      number,
      _pointedAt(step, selection),
      question?.call(),
    );
    final voice = _voice ??= _makeVoice();
    try {
      final finger = await _fingerDown();
      await _free;
      if (hold.over) return;
      if (!finger) return _drop(hold, 'untouched');
      _taken = true;
      await microphone?.call(true);
      final allowed = await voice.initialize(
        onStatus: (_) {},
        onError: (why) {
          debugPrint('PC page: speech: $why');
          // It has stopped by itself; what it heard so far still counts.
          final now = _hold;
          if (now != null && now.live) {
            _talk(now.number, 'ended', now.heard, why);
          }
        },
      );
      final first = !_asked;
      _asked = true;
      if (hold.over) {
        // The question for the microphone took the finger off the button.
        if (first && allowed) _talk(number, 'ready');
        return;
      }
      if (!allowed) return _drop(hold, 'denied');
      hold.live = true;
      await voice.listen(
        localeId: localeId,
        onResult: ({required transcript, required isFinal}) {
          if (transcript.trim().isNotEmpty) hold.heard = transcript;
          // A long silence or a minute ends it under his finger: say so.
          if (!hold.over) {
            _talk(number, isFinal ? 'ended' : 'listening', hold.heard);
          }
        },
      );
      // Only now does it hear him.
      if (!hold.over && hold.heard.isEmpty) _talk(number, 'listening');
    } catch (e) {
      if (!hold.over) _drop(hold, 'error', _reason(e));
    }
  }

  void _drop(_Hold hold, String why, [String text = '']) {
    hold.over = true;
    _hold = null;
    _giveBack();
    _talk(hold.number, why, text);
  }

  static String _reason(Object e) => e is StateError ? e.message : '$e';

  Future<void> _finish(bool send) async {
    final hold = _hold;
    final voice = _voice;
    if (hold == null || voice == null) return;
    hold.over = true;
    _hold = null;
    if (hold.live) {
      // A stop waits for the last words. If it fails, what was heard remains.
      _free = (send ? voice.stop() : voice.cancel()).then<void>(
        (_) {},
        onError: (Object e) => debugPrint('PC page: microphone: $e'),
      );
    }
    await _free;
    if (_hold == null) _giveBack();
    if (!send) return _talk(hold.number, 'idle');
    final spoken = hold.heard.trim();
    if (spoken.isEmpty) return _talk(hold.number, 'empty');
    _talk(hold.number, 'sending', spoken);
    final before = _sent;
    final done = Completer<void>();
    _sent = done.future;
    try {
      final at = await hold.about;
      await before;
      await say(at.said(spoken, question: hold.question));
      _talk(hold.number, 'sent', spoken);
    } catch (e) {
      _talk(hold.number, 'error', _reason(e));
    } finally {
      done.complete();
    }
  }

  /// Every finger left the screen. The page says so as well; should it not,
  /// the microphone closes anyway.
  void lifted() {
    final hold = _hold;
    if (hold == null) return;
    _lift?.cancel();
    _lift = Timer(const Duration(seconds: 2), () {
      if (identical(_hold, hold)) unawaited(_finish(false));
    });
  }
}
