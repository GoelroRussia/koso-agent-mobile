// The "Công việc" | "Lệnh MCP" pane against a fake source. Synthetic data.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/data/tasks_feed.dart';
import 'package:hermes_android/nextgen/ui/tasks_pane.dart';

final _clock = DateTime(2026, 12, 24, 15, 0);
final _now = _clock.millisecondsSinceEpoch / 1000;

Map<String, Object?> _card({String state = 'running'}) => {
  'id': 'root-1',
  'tip': 'tip-1',
  'title': 'Dựng mô hình mẫu',
  'profile': '',
  'state': state,
  'todos': [
    {'id': '1', 'content': 'Bước một', 'status': 'completed'},
    {'id': '2', 'content': 'Bước hai', 'status': 'in_progress'},
    {'id': '3', 'content': 'Bước ba', 'status': 'pending'},
  ],
  'done': 1,
  'total': 3,
  'current': {'content': 'Bước hai', 'since': _now - 600},
  'asking': '',
  'last_activity': _now - 30,
  'live': true,
};

class _FakeSource implements NgTasksSource {
  final overviews = <String>[];
  final logs = <String>[];
  Object? error;

  /// More request groups of older commands (ids 100, 101, ...), folded.
  int moreGroups = 0;

  @override
  Future<TasksOverview> overview(String session) async {
    overviews.add(session);
    final failure = error;
    if (failure != null) throw failure;
    return TasksOverview.fromJson({
      'ok': true,
      'now': _now,
      'chats': [_card()],
      'background': {'processes': <Object>[], 'subagents': <Object>[]},
      'cron': <Object>[],
      if (session.isNotEmpty)
        'detail': {
          ..._card(),
          'todos': [
            {
              'id': '1',
              'content': 'Bước một',
              'status': 'completed',
              'at': _now - 3600,
            },
            {
              'id': '2',
              'content': 'Bước hai',
              'status': 'in_progress',
              'at': _now - 600,
            },
          ],
          'request': 'Làm giúp anh bản vẽ mẫu',
          'started_at': _now - 900,
          'steps': [
            {'text': 'Đọc file mẫu', 'sub': '', 'at': _now - 800},
          ],
          'more': 0,
        },
    });
  }

  @override
  Future<McpLog> mcpLog(String session) async {
    logs.add(session);
    final failure = error;
    if (failure != null) throw failure;
    Map<String, Object?> cmd(int id, String state, String note) => {
      'id': id,
      'at': _now - 60 * id,
      'app': 'Revit',
      'cmd': 'get_selected_elements',
      'action': '',
      'label': 'Đọc phần tử đang chọn',
      'write': false,
      'params': '{}',
      'session': 'tip-1',
      'profile': '',
      'port': 8080,
      'title': 'Mau.rvt',
      'year': '2025',
      'ms': 320,
      'state': state,
      'note': note,
      'chat_id': 'root-1',
      'chat_tip': 'tip-1',
      'chat_title': 'Dựng mô hình mẫu',
      'chat_profile': '',
      'request': {'at': _now - 900, 'text': 'Làm giúp anh bản vẽ mẫu'},
    };
    return McpLog.fromJson({
      'ok': true,
      'now': _now,
      'calls': [
        cmd(1, 'ok', ''),
        cmd(2, 'error', 'Lỗi mẫu'),
        for (var i = 0; i < moreGroups; i++)
          {
            ...cmd(100 + i, 'ok', ''),
            'request': {'at': _now - 5000 - 60 * i, 'text': 'Yêu cầu cũ $i'},
          },
      ],
      'focus': '',
      'today': {'count': 2, 'errors': 1},
    });
  }
}

Future<List<String>> _pump(
  WidgetTester tester,
  _FakeSource source, {
  NgTasksPaneController? controller,
}) async {
  final opened = <String>[];
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: NgTasksPane(
          source: source,
          controller: controller,
          clock: () => _clock,
          onOpenChat: (session, profile, title) {
            opened.add('$session@$profile');
            return true;
          },
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return opened;
}

void main() {
  testWidgets('cards, a card\'s detail, Mở chat and back', (tester) async {
    final source = _FakeSource();
    final opened = await _pump(tester, source);
    expect(source.overviews, ['']);
    expect(find.text('Dựng mô hình mẫu'), findsOneWidget);
    expect(find.text('1/3'), findsOneWidget);
    expect(find.text('▶ Bước hai · 10 phút'), findsOneWidget);
    expect(find.text(kTasksClickHint), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('ng-task-card-:root-1')));
    await tester.pumpAndSettle();
    expect(source.overviews.last, 'root-1');
    expect(find.text('Bước một'), findsOneWidget);
    expect(find.text('Yêu cầu: Làm giúp anh bản vẽ mẫu'), findsOneWidget);
    expect(find.text('Đọc file mẫu'), findsOneWidget);
    expect(find.text('Đang chạy · 15 phút'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('ng-task-open-chat')));
    await tester.pumpAndSettle();
    expect(opened, ['tip-1@']);

    await tester.tap(find.byKey(const ValueKey('ng-task-back')));
    await tester.pumpAndSettle();
    expect(find.text(kTasksClickHint), findsOneWidget);
    expect(source.overviews.last, '');
  });

  testWidgets('asks every 5 s while on screen, never while hidden', (
    tester,
  ) async {
    final source = _FakeSource();
    await _pump(tester, source);
    expect(source.overviews, hasLength(1));
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(source.overviews, hasLength(2));
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(source.overviews, hasLength(3));

    // A page over it: nothing is asked.
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    navigator.push(
      MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('over')),
      ),
    );
    await tester.pumpAndSettle();
    final covered = source.overviews.length;
    await tester.pump(const Duration(seconds: 15));
    await tester.pump();
    expect(source.overviews, hasLength(covered));
    navigator.pop();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(source.overviews, hasLength(covered + 1));

    // Gone: nothing either.
    await tester.pumpWidget(const SizedBox.shrink());
    final gone = source.overviews.length;
    await tester.pump(const Duration(seconds: 20));
    expect(source.overviews, hasLength(gone));
    expect(source.logs, isEmpty);
  });

  testWidgets('Lệnh MCP: today, the request group, a command\'s detail', (
    tester,
  ) async {
    final source = _FakeSource();
    final opened = await _pump(tester, source);
    await tester.tap(find.byKey(const ValueKey('ng-tasks-tab-mcp')));
    await tester.pumpAndSettle();
    expect(source.logs, hasLength(1));
    expect(find.text('Hôm nay: 2 lệnh · 1 lỗi'), findsOneWidget);
    expect(find.text('Làm giúp anh bản vẽ mẫu'), findsOneWidget);
    expect(find.text('2 lệnh'), findsOneWidget);
    expect(find.text('1 lỗi'), findsOneWidget);
    expect(find.text('Đọc phần tử đang chọn'), findsNWidgets(2));
    expect(find.text('Lỗi mẫu'), findsOneWidget);
    expect(find.byKey(const ValueKey('ng-mcp-state-ok')), findsOneWidget);
    expect(find.byKey(const ValueKey('ng-mcp-state-error')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('ng-mcp-row-2')));
    await tester.pumpAndSettle();
    expect(find.text('Lệnh: get_selected_elements'), findsOneWidget);
    expect(find.text('File: 2025 · Mau.rvt · cổng 8080'), findsOneWidget);
    expect(find.text('Lỗi: Lỗi mẫu'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('ng-mcp-open-chat-2')));
    await tester.pumpAndSettle();
    expect(opened, ['tip-1@']);

    // The tab on screen is the one asked again.
    final tasks = source.overviews.length;
    final asked = source.logs.length;
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(source.logs, hasLength(asked + 1));
    expect(source.overviews, hasLength(tasks));

    // Folding the group hides its commands.
    await tester.tap(find.text('Làm giúp anh bản vẽ mẫu'));
    await tester.pumpAndSettle();
    expect(find.text('Đọc phần tử đang chọn'), findsNothing);
  });

  testWidgets('a server without the plugin, and a failed read', (
    tester,
  ) async {
    final source = _FakeSource()..error = const KosoBimMissing();
    await _pump(tester, source);
    expect(find.text('Máy chủ chưa có plugin koso-bim'), findsOneWidget);
    source.error = const KosoBimFailure('db locked');
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(find.text(kTasksError), findsOneWidget);
    source.error = null;
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(find.text('Dựng mô hình mẫu'), findsOneWidget);
  });

  testWidgets('the page closes when its chat opens', (tester) async {
    final source = _FakeSource();
    final opened = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => NgTasksPage(
                  source: source,
                  onOpenChat: (session, profile, title) {
                    opened.add(session);
                    return true;
                  },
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
    expect(find.text(kTasksTitle), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('ng-task-card-:root-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('ng-task-open-chat')));
    await tester.pumpAndSettle();
    expect(opened, ['tip-1']);
    expect(find.text('open'), findsOneWidget);
    expect(find.byType(NgTasksPane), findsNothing);
  });

  group('told from outside (widget links)', () {
    testWidgets('a chat given before the data: its detail and the notice', (
      tester,
    ) async {
      final source = _FakeSource();
      final controller = NgTasksPaneController()
        ..show(
          const NgTasksPaneTarget.tasks(
            session: 'tip-1',
            profile: 'demo-profile',
            notice: 'Ghi chú mẫu',
          ),
        );
      addTearDown(controller.dispose);
      await _pump(tester, source, controller: controller);
      expect(controller.target, isNull);
      expect(find.byKey(const ValueKey('ng-task-detail-root-1')), findsOneWidget);
      expect(find.text('Ghi chú mẫu'), findsOneWidget);
      // The list asked first, then the chat's detail.
      expect(source.overviews, ['', 'root-1']);
    });

    testWidgets('an unknown chat: the list, no notice', (tester) async {
      final source = _FakeSource();
      final controller = NgTasksPaneController();
      addTearDown(controller.dispose);
      await _pump(tester, source, controller: controller);
      controller.show(
        const NgTasksPaneTarget.tasks(session: 'missing', notice: 'Ghi chú'),
      );
      await tester.pumpAndSettle();
      expect(find.text(kTasksClickHint), findsOneWidget);
      expect(find.text('Ghi chú'), findsNothing);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.text('Ghi chú'), findsNothing);
      expect(find.byKey(const ValueKey('ng-task-detail-missing')), findsNothing);
    });

    testWidgets('a command: tab Lệnh MCP, its group unfolded, in view', (
      tester,
    ) async {
      final source = _FakeSource()..moreGroups = 40;
      final controller = NgTasksPaneController();
      addTearDown(controller.dispose);
      await _pump(tester, source, controller: controller);
      expect(find.text(kTasksClickHint), findsOneWidget);
      controller.show(const NgTasksPaneTarget.mcp(call: '139'));
      await tester.pumpAndSettle();
      expect(source.logs, isNotEmpty);
      final detail = find.byKey(const ValueKey('ng-mcp-detail-139'));
      expect(detail, findsOneWidget);
      final screen = tester.getRect(find.byType(NgTasksPane));
      final box = tester.getRect(detail);
      expect(box.top, greaterThanOrEqualTo(screen.top));
      expect(box.top, lessThan(screen.bottom));
      // Only that command is open.
      expect(find.byKey(const ValueKey('ng-mcp-detail-2')), findsNothing);

      // Another command later, the pane already on its tab.
      controller.show(const NgTasksPaneTarget.mcp(call: '2'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('ng-mcp-detail-2')), findsOneWidget);
      expect(find.byKey(const ValueKey('ng-mcp-detail-139')), findsNothing);
    });

    testWidgets('an unknown command: just the tab', (tester) async {
      final source = _FakeSource();
      final controller = NgTasksPaneController()
        ..show(const NgTasksPaneTarget.mcp(call: '999'));
      addTearDown(controller.dispose);
      await _pump(tester, source, controller: controller);
      expect(source.overviews, isEmpty);
      expect(find.byKey(const ValueKey('ng-mcp-today')), findsOneWidget);
      expect(
        find.byWidgetPredicate((w) {
          final key = w.key;
          return key is ValueKey<String> &&
              key.value.startsWith('ng-mcp-detail-');
        }),
        findsNothing,
      );
    });

    testWidgets('the page takes a target too', (tester) async {
      final source = _FakeSource();
      final controller = NgTasksPaneController()
        ..show(const NgTasksPaneTarget.mcp(call: '1'));
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: NgTasksPage(
            source: source,
            controller: controller,
            onOpenChat: (session, profile, title) => true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('ng-mcp-detail-1')), findsOneWidget);
    });
  });
}
