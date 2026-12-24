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

/// What he said, with what he was pointing at.
@immutable
class RemotePcWords {
  const RemotePcWords(
    this.spoken, {
    this.about = '',
    this.context = '',
    this.revit,
    this.step,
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

  RemotePcWords said(String words) => RemotePcWords(
    words,
    about: about,
    context: context,
    revit: revit,
    step: step,
  );

  String get shown => about.isEmpty ? spoken : '$about\n$spoken';
  String get sent => context.isEmpty ? shown : '$shown\n\n$context';
}

/// Gives his words to [chat]: they answer the one question the agent waits
/// on, guide a running turn, or start one. [bind] ties a stored chat to the
/// Revit he pointed at. Throws when they did not arrive.
Future<void> remotePcDeliver(
  NgChatController chat,
  RemotePcWords words, {
  required Future<void> Function(String session, Map<String, dynamic> revit)
  bind,
}) async {
  final waiting = chat.request;
  if (words.step == null &&
      waiting != null &&
      waiting.kind == NgRequestKind.clarify &&
      waiting.questions.length == 1) {
    final arrived = chat.answerClarify([
      [words.spoken],
    ]);
    if (!arrived) throw StateError(chat.error ?? '');
    return;
  }
  final revit = words.revit;
  final known = chat.storedId;
  if (revit != null && known != null) await bind(known, revit);
  if (chat.running) return chat.steer(words.sent);
  if (!await chat.send(words.sent, display: words.shown)) {
    throw StateError(chat.error ?? '');
  }
  // A new chat has its id only now. The agent's first look at Revit comes
  // after its first answer, so this is in time.
  final stored = chat.storedId;
  if (revit != null && known == null && stored != null) {
    await bind(stored, revit);
  }
}

class NgRemotePcAssist {
  NgRemotePcAssist({
    required this.read,
    required this.say,
    required this.toPage,
    required this.onPanel,
    required this.onOpenChat,
    this.microphone,
    VoiceComposerAdapter Function()? voice,
    this.localeId = 'vi_VN',
  }) : _makeVoice = voice ?? createVoiceComposerAdapter;

  /// GETs one of the plugin's routes.
  final Future<({int status, Object? body})> Function(String path) read;

  /// Gives the words to the chat; throws when they did not arrive.
  final Future<void> Function(RemotePcWords words) say;
  final void Function(Map<String, Object?> message) toPage;
  final VoidCallback onPanel;
  final void Function(String session, String profile) onOpenChat;

  /// Takes the microphone from whatever else listens in the app (the wake
  /// word), and gives it back.
  final Future<void> Function(bool taken)? microphone;
  final String localeId;

  final VoiceComposerAdapter Function() _makeVoice;
  VoiceComposerAdapter? _voice;

  /// Named by every message of the page's own script.
  final String key = const Uuid().v4();

  bool _closed = false;

  /// The press that counts; anything later belongs to another one.
  int _press = 0;
  bool _asked = false;
  String _heard = '';
  Future<RemotePcWords>? _about;

  void dispose() {
    _closed = true;
    _press++;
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
        final step = m['step'];
        unawaited(
          m['on'] == true
              ? _listen(step is int ? step : null, m['selection'] == true)
              : _finish(m['send'] == true),
        );
      case 'panel':
        onPanel();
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

  void _talk(String state, [String text = '']) =>
      tell({'event': 'talk', 'state': state, 'text': text});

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
      final got = await read(path);
      final body = got.body;
      if (got.status == 200 && body is Map<String, dynamic>) return body;
    } catch (e) {
      debugPrint('PC page: $path: $e');
    }
    return null;
  }

  /// Without an answer from the PC his words still go, just alone.
  Future<RemotePcWords> _pointedAt(int? step, bool selection) async {
    if (step != null) {
      final brief = await _ask('steps/$step/brief');
      return RemotePcWords(
        '',
        about: '${brief?['label'] ?? ''}',
        context: '${brief?['text'] ?? ''}',
        step: step,
      );
    }
    final found = await _ask('selection');
    if (found == null) return const RemotePcWords('');
    if (selection) tell({'event': 'selection', 'body': found});
    return RemotePcWords(
      '',
      about: selection && found['state'] == 'ok'
          ? '${found['label']} · ${found['detail']}'
          : '',
      context: '${found[selection ? 'context' : 'rules'] ?? ''}',
      revit: found['port'] is int && found['pid'] is int ? found : null,
    );
  }

  Future<void> _listen(int? step, bool selection) async {
    final press = ++_press;
    _heard = '';
    _about = _pointedAt(step, selection);
    final voice = _voice ??= _makeVoice();
    try {
      _taken = true;
      await microphone?.call(true);
      final allowed = await voice.initialize(
        onStatus: (_) {},
        onError: (e) => debugPrint('PC page: speech: $e'),
      );
      final first = !_asked;
      _asked = true;
      if (press != _press) {
        // The question for the microphone took the finger off the button.
        if (first && allowed) _talk('ready');
        return;
      }
      if (!allowed) {
        _about = null; // letting go has nothing left to do
        _giveBack();
        return _talk('denied');
      }
      _talk('listening');
      await voice.listen(
        localeId: localeId,
        onResult: ({required transcript, required isFinal}) {
          if (press != _press) return;
          _heard = transcript;
          _talk('listening', transcript);
        },
      );
    } catch (e) {
      if (press != _press) return;
      _about = null;
      _giveBack();
      _talk('error', _reason(e));
    }
  }

  static String _reason(Object e) => e is StateError ? e.message : '$e';

  Future<void> _finish(bool send) async {
    final press = _press;
    final voice = _voice;
    final about = _about;
    if (voice == null || about == null) return;
    try {
      if (!send) {
        _press++;
        await voice.cancel();
        if (_press == press + 1) _giveBack();
        return _talk('idle');
      }
      await voice.stop(); // waits for the last words
      if (press != _press) return;
      _press++;
      _giveBack();
      final spoken = _heard.trim();
      if (spoken.isEmpty) return _talk('empty');
      _talk('sending', spoken);
      final at = await about;
      if (_closed) return;
      await say(at.said(spoken));
      _talk('sent', spoken);
    } catch (e) {
      _talk('error', _reason(e));
    }
  }
}
