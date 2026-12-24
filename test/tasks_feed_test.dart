// What the "Công việc" / "Lệnh MCP" pane makes of the koso-bim answers.
// Synthetic data only.
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/nextgen/data/tasks_feed.dart';

double _at(int h, int m, {int day = 24}) =>
    DateTime(2026, 12, day, h, m).millisecondsSinceEpoch / 1000;

void main() {
  final now = _at(15, 0);

  test('parses an overview with a detail', () {
    final data = TasksOverview.fromJson({
      'ok': true,
      'now': now,
      'chats': [
        {
          'id': 'root-1',
          'tip': 'tip-1',
          'title': 'Dựng mô hình mẫu',
          'profile': '',
          'state': 'running',
          'todos': [
            {'id': '1', 'content': 'Bước một', 'status': 'completed'},
            {'id': '2', 'content': 'Bước hai', 'status': 'in_progress'},
            {'id': '3', 'content': 'Bước con', 'status': 'pending', 'parent': '2'},
          ],
          'done': 1,
          'total': 3,
          'current': {'content': 'Bước hai', 'since': now - 600},
          'asking': '',
          'last_activity': now - 30,
          'live': true,
        },
      ],
      'background': {
        'processes': [
          {
            'id': 'p1',
            'command': 'build.cmd',
            'started_at': now - 120,
            'chat_id': 'root-1',
            'chat_title': 'Dựng mô hình mẫu',
          },
        ],
        'subagents': <Object>[],
      },
      'cron': [
        {'name': 'Báo cáo', 'profile': 'work', 'next_run_at': '', 'running': true},
      ],
      'detail': {
        'id': 'root-1',
        'tip': 'tip-1',
        'title': 'Dựng mô hình mẫu',
        'state': 'running',
        'todos': [
          {'id': '1', 'content': 'Bước một', 'status': 'completed', 'at': _at(14, 5)},
        ],
        'done': 1,
        'total': 1,
        'current': null,
        'request': 'Làm giúp anh',
        'started_at': now - 900,
        'steps': [
          {'text': 'Đọc file', 'sub': 'a.txt', 'at': _at(14, 1)},
        ],
        'more': 2,
      },
    });
    final chat = data.chats.single;
    expect(chat.openId, 'tip-1');
    expect(chat.todos[2].nested, isTrue);
    expect(chat.currentSince, now - 600);
    expect(data.detail!.request, 'Làm giúp anh');
    expect(data.detail!.todos.single.at, _at(14, 5));
    expect(data.detail!.steps.single.sub, 'a.txt');
    expect(data.background.single.text, 'build.cmd');

    final cards = taskCards(data, hideDone: true, nowS: now, seen: {});
    expect(cards.single.progress!.text, '1/3');
    expect(cards.single.progress!.pct, 33);
    expect(cards.single.line.text, '▶ Bước hai · 10 phút');

    final rows = tasksBackgroundRows(data, null, now);
    expect(rows.map((r) => r.title), ['⚙ build.cmd', '⏰ Báo cáo · đang chạy']);
    expect(rows.last.sub, '[work]');
    expect(tasksBackgroundRows(data, 'root-1', now).single.sub, 'lệnh chạy nền');

    final d = taskDetail(data.detail!, loaded: true, nowS: now, seen: {});
    expect(d.line.text, 'Đang chạy · 15 phút');
    expect(d.todos.single.meta, '14:05');
    expect(d.steps.single.meta, '14:01');
    expect(d.progressText, '1/1 · 100%');
    expect(d.emptyText, isEmpty);
  });

  test('the lines under a title, as the PC writes them', () {
    final seen = <String, double>{};
    expect(
      taskLine(
        const TaskChat(id: 'a', state: 'waiting', asking: 'Chọn tầng?'),
        now,
        seen,
      ).text,
      '⏸ Đang chờ anh trả lời: Chọn tầng?',
    );
    const running = TaskChat(id: 'b', state: 'running');
    expect(taskLine(running, now, seen).text, '▶ Đang chạy');
    updateFirstSeen(seen, [running], now - 3700);
    expect(taskLine(running, now, seen).text, '▶ Đang chạy · 1 giờ 1 phút');
    expect(
      taskLine(
        const TaskChat(
          id: 'c',
          state: 'stopped',
          todos: [TaskTodo(id: '1', content: 'Còn dở', status: 'pending')],
        ),
        now,
        seen,
      ).text,
      '⏹ Dừng ở: Còn dở',
    );
    expect(
      taskLine(
        TaskChat(id: 'd', state: 'done', lastActivity: _at(9, 7)),
        now,
        seen,
      ).text,
      '✓ Xong lúc 09:07',
    );
  });

  test('order, hidden done cards and durations', () {
    final chats = [
      TaskChat(id: 'done-old', state: 'done', lastActivity: now - 2 * 86400),
      TaskChat(id: 'stopped', state: 'stopped', lastActivity: now - 50),
      TaskChat(id: 'running', state: 'running', lastActivity: now - 100),
      TaskChat(id: 'waiting', state: 'waiting', lastActivity: now - 900),
      TaskChat(id: 'done-new', state: 'done', lastActivity: now - 60),
    ];
    expect(sortTaskChats(chats).map((c) => c.id), [
      'waiting',
      'running',
      'stopped',
      'done-new',
      'done-old',
    ]);
    expect(filterDoneCards(chats, true, now).map((c) => c.id), isNot(contains('done-old')));
    expect(filterDoneCards(chats, false, now), hasLength(5));
    expect(fmtTaskDuration(30), 'dưới 1 phút');
    expect(fmtTaskDuration(1080), '18 phút');
    expect(fmtTaskDuration(3600), '1 giờ');
    expect(fmtTaskDuration(183600), '2 ngày 3 giờ');
    expect(fmtTaskDuration(null), '');
    expect(taskClock(_at(8, 3), now), '08:03');
    expect(taskClock(_at(8, 3, day: 22), now), '08:03 22/12');
    expect(tasksTruncate('  một   hai  ', 20), 'một hai');
    expect(tasksTruncate('abcdef', 3), 'abc…');
  });

  test('MCP commands grouped by the request they were sent for', () {
    Map<String, Object?> cmd(
      int id,
      double at, {
      String chat = 'chat-1',
      double? asked,
      String state = 'ok',
      String note = '',
    }) => {
      'id': id,
      'at': at,
      'app': 'Revit',
      'cmd': 'get_selected_elements',
      'action': '',
      'label': 'Đọc phần tử đang chọn',
      'write': id == 3,
      'params': '{}',
      'session': chat,
      'profile': '',
      'port': 8080,
      'title': 'Mau.rvt',
      'year': '2025',
      'ms': 320,
      'state': state,
      'note': note,
      'chat_id': chat,
      'chat_tip': '$chat-tip',
      'chat_title': chat == '' ? '' : 'Chat mẫu',
      'chat_profile': '',
      'request': asked == null ? null : {'at': asked, 'text': 'Yêu cầu lúc $asked'},
    };
    final log = McpLog.fromJson({
      'ok': true,
      'now': now,
      'calls': [
        cmd(4, _at(14, 50), asked: _at(14, 40), state: 'running'),
        cmd(3, _at(14, 45), asked: _at(14, 40), state: 'error', note: 'Lỗi mẫu'),
        cmd(2, _at(10, 0), asked: _at(9, 55)),
        cmd(1, _at(9, 0), chat: ''),
      ],
      'focus': '',
      'today': {'count': 4, 'errors': 1},
    });
    expect(mcpToday(log), 'Hôm nay: 4 lệnh · 1 lỗi');
    final groups = mcpGroups(log, nowS: now);
    expect(groups, hasLength(3));
    expect(groups[0].open, isTrue);
    expect(groups[0].count, '2 lệnh');
    expect(groups[0].errors, '1 lỗi');
    expect(groups[0].running, isTrue);
    expect(groups[0].at, '14:40');
    expect(groups[0].chat, 'Chat mẫu');
    expect(groups[0].file, '2025 · Mau.rvt');
    // the chat's older request is folded; outside a chat is its own group
    expect(groups[1].open, isFalse);
    expect(groups[2].text, 'Ngoài chat');
    expect(groups[2].open, isTrue);

    final running = groups[0].rows[0];
    expect(running.state, 'running');
    expect(running.meta, '10 phút');
    expect(running.where, 'Revit 2025');
    final failed = groups[0].rows[1];
    expect(failed.sub, 'Lỗi mẫu');
    expect(failed.meta, '14:45 · 0,3 giây');
    expect(failed.call.write, isTrue);
    expect(failed.detail.map((e) => e.$1), ['Lệnh', 'File', 'Tham số', 'Lỗi']);
    expect(failed.detail[1].$2, '2025 · Mau.rvt · cổng 8080');

    final folded = mcpGroups(log, fold: {groups[1].key: true}, nowS: now);
    expect(folded[1].open, isTrue);
    expect(fmtMcpMs(12400), '12 giây');
    expect(fmtMcpMs(125000), '2 phút 5 giây');
    expect(fmtMcpMs(null), '');
  });
}
