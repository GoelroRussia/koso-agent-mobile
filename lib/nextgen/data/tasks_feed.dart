// Data of the "Công việc" and "Lệnh MCP" pane: the koso-bim plugin's answers
// (GET /tasks/overview, GET /mcp/log on the PC's dashboard), read-only, and
// what the pane shows from them. Texts, order and grouping mirror the PC app's
// own panes.
import '../../core/services/connection_manager.dart';

const kTasksTitle = 'Công việc';
const kMcpTitle = 'Lệnh MCP';
const kTasksEmpty = 'Chưa có chat nào đang làm việc.';
const kTasksError = 'Chưa lấy được danh sách công việc. Đang thử lại…';
const kTasksNoPlugin = 'Máy chủ chưa có plugin koso-bim';
const kTasksNoSteps = 'Chat này chưa có bước nào.';
const kTasksLoading = 'Đang tải…';
const kTasksWaiting = '⏸ Đang chờ anh trả lời';
const kTasksRunning = 'Đang chạy';
const kTasksHideDone = 'Ẩn chat đã xong';
const kTasksClickHint = 'Bấm thẻ để xem chi tiết';
const kTasksBack = 'Tất cả chat';
const kTasksOpenChat = 'Mở chat ↗';
const kTasksList = 'Danh sách việc';
const kTasksSteps = 'Các bước đã làm';
const kTasksBg = 'Đang chạy nền';
const kTasksBgAll = 'Đang chạy nền (mọi chat)';
const kTasksOtherProfile = 'Chat này thuộc hồ sơ khác trên máy chủ';
const kMcpEmpty = 'Chưa có lệnh MCP nào. Nhật ký bắt đầu từ lúc cài bản này.';
const kMcpError = 'Chưa lấy được lịch sử lệnh MCP. Đang thử lại…';
const kMcpNoChat = 'Ngoài chat';

/// How often the pane asks again while it is on screen.
const tasksRefreshEvery = Duration(seconds: 5);
const _doneHideS = 86400.0;
const _titleMax = 40;
const _bgMax = 60;

double? _num(Object? v) => v is num && v.isFinite ? v.toDouble() : null;
String _str(Object? v) => v is String ? v : (v == null ? '' : '$v');
int _int(Object? v) => v is num ? v.toInt() : 0;
List<Map<String, dynamic>> _maps(Object? v) => [
  if (v is List)
    for (final e in v)
      if (e is Map) Map<String, dynamic>.from(e),
];

class TaskTodo {
  const TaskTodo({
    required this.id,
    required this.content,
    required this.status,
    this.nested = false,
    this.at,
  });

  factory TaskTodo.fromJson(Map<String, dynamic> j) {
    final status = _str(j['status']);
    final parent = j['parent'];
    return TaskTodo(
      id: _str(j['id']),
      content: _str(j['content']),
      status: status.isEmpty ? 'pending' : status,
      nested: parent != null && parent != '',
      at: _num(j['at']),
    );
  }

  final String id;
  final String content;

  /// pending | in_progress | completed | cancelled
  final String status;
  final bool nested;

  /// When the item got its status (detail only).
  final double? at;
}

class TaskStep {
  const TaskStep({required this.text, this.sub = '', this.at});

  factory TaskStep.fromJson(Map<String, dynamic> j) =>
      TaskStep(text: _str(j['text']), sub: _str(j['sub']), at: _num(j['at']));

  final String text;
  final String sub;
  final double? at;
}

/// One working chat (a card), or with the detail fields its detail.
class TaskChat {
  const TaskChat({
    required this.id,
    this.tip = '',
    this.title = '',
    this.profile = '',
    this.state = 'done',
    this.todos = const [],
    this.done = 0,
    this.total = 0,
    this.currentContent = '',
    this.currentSince,
    this.asking = '',
    this.lastActivity = 0,
    this.live = false,
    this.request = '',
    this.startedAt,
    this.steps = const [],
    this.more = 0,
  });

  factory TaskChat.fromJson(Map<String, dynamic> j) {
    final current = j['current'];
    final cur = current is Map ? Map<String, dynamic>.from(current) : null;
    return TaskChat(
      id: _str(j['id']),
      tip: _str(j['tip']),
      title: _str(j['title']),
      profile: _str(j['profile']),
      state: _str(j['state']),
      todos: [for (final t in _maps(j['todos'])) TaskTodo.fromJson(t)],
      done: _int(j['done']),
      total: _int(j['total']),
      currentContent: cur == null ? '' : _str(cur['content']),
      currentSince: cur == null ? null : _num(cur['since']),
      asking: _str(j['asking']),
      lastActivity: _num(j['last_activity']) ?? 0,
      live: j['live'] == true,
      request: _str(j['request']),
      startedAt: _num(j['started_at']),
      steps: [for (final s in _maps(j['steps'])) TaskStep.fromJson(s)],
      more: _int(j['more']),
    );
  }

  final String id;

  /// The newest stored session of the chat: the one to open.
  final String tip;
  final String title;

  /// '' for the server's root home, else the profile's name.
  final String profile;

  /// waiting | running | stopped | done
  final String state;
  final List<TaskTodo> todos;
  final int done;
  final int total;
  final String currentContent;
  final double? currentSince;
  final String asking;
  final double lastActivity;
  final bool live;
  final String request;
  final double? startedAt;
  final List<TaskStep> steps;
  final int more;

  String get openId => tip.isEmpty ? id : tip;
}

/// A background process or subagent.
class TaskBackground {
  const TaskBackground({
    required this.id,
    required this.subagent,
    required this.text,
    this.startedAt,
    this.chatId = '',
    this.chatTitle = '',
  });

  final String id;
  final bool subagent;
  final String text;
  final double? startedAt;
  final String chatId;
  final String chatTitle;
}

class TaskCron {
  const TaskCron({
    required this.name,
    this.profile = '',
    this.nextRunAt = '',
    this.running = false,
  });

  final String name;
  final String profile;
  final String nextRunAt;
  final bool running;
}

class TasksOverview {
  const TasksOverview({
    required this.now,
    this.chats = const [],
    this.detail,
    this.background = const [],
    this.cron = const [],
  });

  factory TasksOverview.fromJson(Map<String, dynamic> j) {
    final bg = j['background'];
    final back = bg is Map ? Map<String, dynamic>.from(bg) : <String, dynamic>{};
    TaskBackground row(Map<String, dynamic> r, bool subagent) => TaskBackground(
      id: _str(r['id']),
      subagent: subagent,
      text: _str(subagent ? r['goal'] : r['command']),
      startedAt: _num(r['started_at']),
      chatId: _str(r['chat_id']),
      chatTitle: _str(r['chat_title']),
    );
    final detail = j['detail'];
    return TasksOverview(
      now: _num(j['now']) ?? 0,
      chats: [for (final c in _maps(j['chats'])) TaskChat.fromJson(c)],
      detail: detail is Map
          ? TaskChat.fromJson(Map<String, dynamic>.from(detail))
          : null,
      background: [
        for (final p in _maps(back['processes'])) row(p, false),
        for (final s in _maps(back['subagents'])) row(s, true),
      ],
      cron: [
        for (final c in _maps(j['cron']))
          TaskCron(
            name: _str(c['name']),
            profile: _str(c['profile']),
            nextRunAt: _str(c['next_run_at']),
            running: c['running'] == true,
          ),
      ],
    );
  }

  /// The server's clock when it answered (epoch seconds).
  final double now;
  final List<TaskChat> chats;
  final TaskChat? detail;
  final List<TaskBackground> background;
  final List<TaskCron> cron;
}

class McpRequest {
  const McpRequest({required this.at, required this.text});

  final double at;
  final String text;
}

class McpCall {
  const McpCall({
    required this.id,
    required this.at,
    this.app = '',
    this.cmd = '',
    this.action = '',
    this.label = '',
    this.write = false,
    this.params = '',
    this.port,
    this.title = '',
    this.year = '',
    this.ms,
    this.state = 'unknown',
    this.note = '',
    this.session = '',
    this.chatId = '',
    this.chatTip = '',
    this.chatTitle = '',
    this.chatProfile = '',
    this.request,
  });

  factory McpCall.fromJson(Map<String, dynamic> j) {
    final r = j['request'];
    final asked = r is Map ? Map<String, dynamic>.from(r) : null;
    final port = j['port'];
    final ms = j['ms'];
    return McpCall(
      id: _str(j['id']),
      at: _num(j['at']) ?? 0,
      app: _str(j['app']),
      cmd: _str(j['cmd']),
      action: _str(j['action']),
      label: _str(j['label']),
      write: j['write'] == true,
      params: _str(j['params']),
      port: port is num ? port.toInt() : null,
      title: _str(j['title']),
      year: _str(j['year']),
      ms: ms is num ? ms.toInt() : null,
      state: _str(j['state']),
      note: _str(j['note']),
      session: _str(j['session']),
      chatId: _str(j['chat_id']),
      chatTip: _str(j['chat_tip']),
      chatTitle: _str(j['chat_title']),
      chatProfile: _str(j['chat_profile']),
      request: asked == null
          ? null
          : McpRequest(at: _num(asked['at']) ?? 0, text: _str(asked['text'])),
    );
  }

  final String id;
  final double at;
  final String app;
  final String cmd;
  final String action;
  final String label;
  final bool write;
  final String params;
  final int? port;
  final String title;
  final String year;
  final int? ms;

  /// running | ok | error | unknown
  final String state;
  final String note;
  final String session;
  final String chatId;
  final String chatTip;
  final String chatTitle;
  final String chatProfile;

  /// The user's request this command was sent for; null outside a chat.
  final McpRequest? request;
}

class McpLog {
  const McpLog({
    required this.now,
    this.calls = const [],
    this.focus = '',
    this.todayCount = 0,
    this.todayErrors = 0,
  });

  factory McpLog.fromJson(Map<String, dynamic> j) {
    final t = j['today'];
    final today = t is Map ? Map<String, dynamic>.from(t) : <String, dynamic>{};
    return McpLog(
      now: _num(j['now']) ?? 0,
      calls: [for (final c in _maps(j['calls'])) McpCall.fromJson(c)],
      focus: _str(j['focus']),
      todayCount: _int(today['count']),
      todayErrors: _int(today['errors']),
    );
  }

  final double now;

  /// Newest first.
  final List<McpCall> calls;
  final String focus;
  final int todayCount;
  final int todayErrors;
}

/// Where the pane reads from; tests give a fake.
abstract interface class NgTasksSource {
  Future<TasksOverview> overview(String session);
  Future<McpLog> mcpLog(String session);
}

/// The connected Hermes dashboard (the PC).
class NgDashboardTasksSource implements NgTasksSource {
  NgDashboardTasksSource(this.client);

  final DashboardClient client;

  @override
  Future<TasksOverview> overview(String session) async => TasksOverview.fromJson(
    await client.kosoTasksOverview(session: session, check: () {}),
  );

  @override
  Future<McpLog> mcpLog(String session) async =>
      McpLog.fromJson(await client.kosoMcpLog(session: session, check: () {}));
}

/// What the pane says for a failed read.
String tasksErrorText(Object error, {required bool mcp}) =>
    error is KosoBimMissing ? kTasksNoPlugin : (mcp ? kMcpError : kTasksError);

// ---- texts ----------------------------------------------------------------

/// One line, cut at [n] characters with "…".
String tasksTruncate(String s, int n) {
  final t = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  return t.length > n ? '${t.substring(0, n)}…' : t;
}

/// Seconds as "dưới 1 phút" / "18 phút" / "1 giờ 5 phút" / "2 ngày 3 giờ".
String fmtTaskDuration(double? sec) {
  if (sec == null || !sec.isFinite) return '';
  final m = (sec < 0 ? 0 : sec) ~/ 60;
  if (m < 1) return 'dưới 1 phút';
  if (m < 60) return '$m phút';
  final h = m ~/ 60;
  if (h < 24) return m % 60 != 0 ? '$h giờ ${m % 60} phút' : '$h giờ';
  final d = h ~/ 24;
  return h % 24 != 0 ? '$d ngày ${h % 24} giờ' : '$d ngày';
}

String _pad2(int v) => v.toString().padLeft(2, '0');

DateTime _local(double epoch) =>
    DateTime.fromMillisecondsSinceEpoch((epoch * 1000).round());

/// "HH:mm" for today, "HH:mm dd/MM" otherwise; "" when missing.
String taskClock(double? epoch, double nowS) {
  if (epoch == null || !epoch.isFinite || epoch <= 0) return '';
  final d = _local(epoch);
  final t = _local(nowS);
  final hm = '${_pad2(d.hour)}:${_pad2(d.minute)}';
  final today = d.year == t.year && d.month == t.month && d.day == t.day;
  return today ? hm : '$hm ${_pad2(d.day)}/${_pad2(d.month)}';
}

/// An ISO time as "HH:mm dd/MM"; "" when missing or invalid.
String cronWhen(String iso) {
  final d = DateTime.tryParse(iso)?.toLocal();
  if (d == null) return '';
  return '${_pad2(d.hour)}:${_pad2(d.minute)} ${_pad2(d.day)}/${_pad2(d.month)}';
}

/// Milliseconds as "0,3 giây" / "12 giây" / "2 phút 5 giây".
String fmtMcpMs(int? ms) {
  if (ms == null || ms < 0) return '';
  if (ms < 9950) {
    return '${(ms / 1000).toStringAsFixed(1).replaceAll('.', ',')} giây';
  }
  final secs = (ms / 1000).round();
  if (secs < 60) return '$secs giây';
  return '${secs ~/ 60} phút${secs % 60 != 0 ? ' ${secs % 60} giây' : ''}';
}

String _tag(String profile) =>
    profile.isNotEmpty && profile != 'default' ? '[$profile]' : '';

// ---- "Công việc" ------------------------------------------------------------

const _stateRank = {'waiting': 0, 'running': 1, 'stopped': 2, 'done': 3};

/// Cards order: waiting, running, stopped, done; newest activity first.
List<TaskChat> sortTaskChats(List<TaskChat> chats) {
  final indexed = [for (var i = 0; i < chats.length; i++) (i, chats[i])];
  indexed.sort((a, b) {
    final rank = (_stateRank[a.$2.state] ?? 9) - (_stateRank[b.$2.state] ?? 9);
    if (rank != 0) return rank;
    final last = b.$2.lastActivity.compareTo(a.$2.lastActivity);
    return last != 0 ? last : a.$1 - b.$1;
  });
  return [for (final e in indexed) e.$2];
}

/// "Ẩn chat đã xong": done cards older than 24 h go.
List<TaskChat> filterDoneCards(
  List<TaskChat> chats,
  bool hideDone,
  double nowS,
) => [
  for (final c in chats)
    if (!hideDone || !(c.state == 'done' && nowS - c.lastActivity > _doneHideS))
      c,
];

/// "done/total" and its percent; null without a list (no bar).
({String text, int pct})? taskProgress(TaskChat chat) {
  if (chat.total <= 0) return null;
  return (
    text: '${chat.done}/${chat.total}',
    pct: (chat.done / chat.total * 100).round(),
  );
}

String taskSeenKey(String chatId, String content) => '$chatId\u0000$content';

/// First-seen times (server seconds) of in-progress items and of running chats
/// without a step, for when the server knows no `since`.
void updateFirstSeen(
  Map<String, double> seen,
  List<TaskChat> chats,
  double nowS,
) {
  final keep = <String>{};
  for (final c in chats) {
    for (final t in c.todos) {
      if (t.status == 'in_progress') keep.add(taskSeenKey(c.id, t.content));
    }
    if (c.state == 'running' && c.currentContent.isEmpty) {
      keep.add(taskSeenKey(c.id, ''));
    }
  }
  seen.removeWhere((k, _) => !keep.contains(k));
  for (final k in keep) {
    seen.putIfAbsent(k, () => nowS);
  }
}

double? _elapsed(
  String chatId,
  String content,
  double? since,
  double nowS,
  Map<String, double> seen,
) {
  if (since != null && since > 0) return nowS - since;
  final first = seen[taskSeenKey(chatId, content)];
  return first == null ? null : nowS - first;
}

String _withDuration(String text, double? sec) =>
    sec == null ? text : '$text · ${fmtTaskDuration(sec)}';

TaskTodo? _firstActive(List<TaskTodo> todos) {
  for (final t in todos) {
    if (t.status == 'in_progress') return t;
  }
  for (final t in todos) {
    if (t.status == 'pending') return t;
  }
  return null;
}

/// The line under a card's title; tone = the chat's state.
({String text, String tone}) taskLine(
  TaskChat chat,
  double nowS,
  Map<String, double> seen,
) {
  switch (chat.state) {
    case 'waiting':
      return (
        text: chat.asking.isEmpty
            ? kTasksWaiting
            : '$kTasksWaiting: ${chat.asking}',
        tone: 'waiting',
      );
    case 'running':
      if (chat.currentContent.isNotEmpty) {
        return (
          text: _withDuration(
            '▶ ${chat.currentContent}',
            _elapsed(chat.id, chat.currentContent, chat.currentSince, nowS, seen),
          ),
          tone: 'running',
        );
      }
      return (
        text: _withDuration(
          '▶ $kTasksRunning',
          _elapsed(chat.id, '', null, nowS, seen),
        ),
        tone: 'running',
      );
    case 'stopped':
      final item = chat.currentContent.isNotEmpty
          ? chat.currentContent
          : _firstActive(chat.todos)?.content ?? '';
      return (text: '⏹ Dừng ở: $item', tone: 'stopped');
  }
  return (text: '✓ Xong lúc ${taskClock(chat.lastActivity, nowS)}', tone: 'done');
}

class TaskCardModel {
  const TaskCardModel({
    required this.chat,
    required this.title,
    required this.tag,
    required this.progress,
    required this.line,
  });

  final TaskChat chat;
  final String title;
  final String tag;
  final ({String text, int pct})? progress;
  final ({String text, String tone}) line;
}

List<TaskCardModel> taskCards(
  TasksOverview data, {
  required bool hideDone,
  required double nowS,
  required Map<String, double> seen,
}) => [
  for (final c in filterDoneCards(sortTaskChats(data.chats), hideDone, nowS))
    TaskCardModel(
      chat: c,
      title: tasksTruncate(c.title, _titleMax).isEmpty
          ? '…'
          : tasksTruncate(c.title, _titleMax),
      tag: _tag(c.profile),
      progress: taskProgress(c),
      line: taskLine(c, nowS, seen),
    ),
];

class TaskItemModel {
  const TaskItemModel({
    required this.content,
    required this.status,
    this.sub = '',
    this.nested = false,
    this.plain = false,
    this.meta = '',
  });

  final String content;
  final String status;
  final String sub;
  final bool nested;

  /// A step, not a todo: never struck through.
  final bool plain;

  /// A clock for an item that got its status, a duration for the one going.
  final String meta;
}

class TaskDetailModel {
  const TaskDetailModel({
    required this.chat,
    required this.title,
    required this.progressText,
    required this.pct,
    required this.line,
    required this.todos,
    required this.request,
    required this.more,
    required this.steps,
    required this.emptyText,
  });

  final TaskChat chat;
  final String title;
  final String progressText;
  final int pct;
  final ({String text, String tone}) line;
  final List<TaskItemModel> todos;
  final String request;
  final int more;
  final List<TaskItemModel> steps;
  final String emptyText;
}

/// One chat's detail: its list (when each item got its status), the newest
/// request and the steps done for it. Until the route's detail is [loaded],
/// [c] is just the card.
TaskDetailModel taskDetail(
  TaskChat c, {
  required bool loaded,
  required double nowS,
  required Map<String, double> seen,
}) {
  final running = c.state == 'running';
  final going = running || c.state == 'waiting';
  final p = taskProgress(c);
  final todos = [
    for (final t in c.todos)
      () {
        final doing = t.status == 'in_progress' && going;
        final since =
            t.at ?? (c.currentContent == t.content ? c.currentSince : null);
        return TaskItemModel(
          content: t.content,
          status: t.status,
          nested: t.nested,
          meta: doing
              ? fmtTaskDuration(_elapsed(c.id, t.content, since, nowS, seen))
              : taskClock(t.at, nowS),
        );
      }(),
  ];
  final steps = [
    for (var i = 0; i < c.steps.length; i++)
      () {
        final s = c.steps[i];
        final doing = running && c.todos.isEmpty && i == c.steps.length - 1;
        return TaskItemModel(
          content: s.text,
          sub: s.sub,
          status: doing ? 'in_progress' : 'completed',
          plain: true,
          meta: doing
              ? fmtTaskDuration(s.at == null ? null : nowS - s.at!)
              : taskClock(s.at, nowS),
        );
      }(),
  ];
  final empty = todos.isEmpty && steps.isEmpty;
  return TaskDetailModel(
    chat: c,
    title: tasksTruncate(c.title, _titleMax),
    progressText: p == null ? '' : '${p.text} · ${p.pct}%',
    pct: p?.pct ?? 0,
    line: running
        ? (
            text: _withDuration(
              kTasksRunning,
              _elapsed(c.id, '', c.startedAt, nowS, seen),
            ),
            tone: 'running',
          )
        : taskLine(c, nowS, seen),
    todos: todos,
    request: c.request,
    more: c.more,
    steps: steps,
    emptyText: !empty ? '' : (loaded ? kTasksNoSteps : kTasksLoading),
  );
}

/// Background rows: processes and subagents (only [chatId]'s when given),
/// the next cron runs only for all chats.
List<({String key, String title, String right, String sub})> tasksBackgroundRows(
  TasksOverview data,
  String? chatId,
  double nowS,
) {
  String since(double? at) => at == null ? '' : fmtTaskDuration(nowS - at);
  final rows = <({String key, String title, String right, String sub})>[];
  for (final b in data.background) {
    if (chatId != null && b.chatId != chatId) continue;
    rows.add((
      key: '${b.subagent ? 's' : 'p'}:${b.id}',
      title: '${b.subagent ? '🤖' : '⚙'} ${tasksTruncate(b.text, _bgMax)}',
      right: since(b.startedAt),
      sub: chatId != null
          ? (b.subagent ? 'agent phụ' : 'lệnh chạy nền')
          : b.chatTitle,
    ));
  }
  if (chatId == null) {
    for (var i = 0; i < data.cron.length; i++) {
      final c = data.cron[i];
      final name = tasksTruncate(c.name, _bgMax);
      rows.add(
        c.running
            ? (key: 'c:$i', title: '⏰ $name · đang chạy', right: '', sub: _tag(c.profile))
            : (key: 'c:$i', title: '⏰ $name', right: cronWhen(c.nextRunAt), sub: _tag(c.profile)),
      );
    }
  }
  return rows;
}

// ---- "Lệnh MCP" -------------------------------------------------------------

/// running | ok | error | unknown -> its mark and word.
const mcpStateText = {
  'running': (icon: '●', text: 'đang chạy'),
  'ok': (icon: '✓', text: 'xong'),
  'error': (icon: '✕', text: 'lỗi'),
  'unknown': (icon: '?', text: 'không rõ kết quả'),
};

class McpRowModel {
  const McpRowModel({
    required this.call,
    required this.name,
    required this.where,
    required this.state,
    required this.meta,
    required this.sub,
    required this.detail,
  });

  final McpCall call;

  /// label · action
  final String name;

  /// Program and year: "Revit 2025".
  final String where;
  final String state;

  /// time · how long it took
  final String meta;

  /// The error, or the file when the group's commands touch several.
  final String sub;
  final List<(String, String)> detail;
}

class McpGroupModel {
  const McpGroupModel({
    required this.key,
    required this.open,
    required this.text,
    required this.chat,
    required this.at,
    required this.count,
    required this.errors,
    required this.running,
    required this.apps,
    required this.file,
    required this.rows,
  });

  final String key;
  final bool open;

  /// The user's request, else the chat's title, else "Ngoài chat".
  final String text;
  final String chat;
  final String at;
  final String count;
  final String errors;
  final bool running;
  final List<String> apps;
  final String file;
  final List<McpRowModel> rows;
}

String _mcpFile(McpCall c) =>
    [c.year, c.title].where((s) => s.isNotEmpty).join(' · ');

String mcpToday(McpLog log) =>
    'Hôm nay: ${log.todayCount} lệnh · ${log.todayErrors} lỗi';

/// The commands grouped by the user's request, in the order of each request's
/// newest command. A chat's newest request is open unless [fold] (what he
/// chose himself) says otherwise.
List<McpGroupModel> mcpGroups(
  McpLog log, {
  Map<String, bool> fold = const {},
  required double nowS,
}) {
  final byRequest = <String, List<McpCall>>{};
  for (final c in log.calls) {
    byRequest
        .putIfAbsent('${c.chatId}|${c.request?.at ?? ''}', () => [])
        .add(c);
  }
  final chatsSeen = <String>{};
  final groups = <McpGroupModel>[];
  for (final MapEntry(:key, value: calls) in byRequest.entries) {
    final newest = chatsSeen.add(calls.first.chatId);
    final files = {for (final c in calls) _mcpFile(c)}..remove('');
    final apps = <String>[];
    for (final c in calls) {
      if (!apps.contains(c.app)) apps.add(c.app);
    }
    final errors = calls.where((c) => c.state == 'error').length;
    final first = calls.first;
    final request = first.request;
    groups.add(
      McpGroupModel(
        key: key,
        open: fold[key] ?? newest,
        text: request != null
            ? request.text
            : (first.chatTitle.isNotEmpty ? first.chatTitle : kMcpNoChat),
        chat: request != null ? first.chatTitle : '',
        at: taskClock(request != null ? request.at : calls.last.at, nowS),
        count: '${calls.length} lệnh',
        errors: errors > 0 ? '$errors lỗi' : '',
        running: calls.any((c) => c.state == 'running'),
        apps: apps,
        file: files.length == 1 ? files.single : '',
        rows: [
          for (final c in calls)
            () {
              final state = mcpStateText.containsKey(c.state)
                  ? c.state
                  : 'unknown';
              final running = state == 'running';
              final passed = (nowS - c.at).floor();
              final took = running
                  ? fmtMcpMs((passed < 1 ? 1 : passed) * 1000)
                  : fmtMcpMs(c.ms);
              final port = c.port;
              return McpRowModel(
                call: c,
                name: c.action.isNotEmpty ? '${c.label} · ${c.action}' : c.label,
                where: [c.app, c.year].where((s) => s.isNotEmpty).join(' '),
                state: state,
                meta: running
                    ? took
                    : [taskClock(c.at, nowS), took]
                          .where((s) => s.isNotEmpty)
                          .join(' · '),
                sub: state == 'error'
                    ? (c.note.isNotEmpty ? c.note : 'Lỗi')
                    : (files.length > 1 ? _mcpFile(c) : ''),
                detail: [
                  (
                    'Lệnh',
                    [c.cmd, c.action].where((s) => s.isNotEmpty).join(' '),
                  ),
                  (
                    'File',
                    [
                      c.year,
                      c.title,
                      if (port != null && port != 0) 'cổng $port',
                    ].where((s) => s.isNotEmpty).join(' · '),
                  ),
                  ('Tham số', c.params),
                  (
                    state == 'error' ? 'Lỗi' : 'Kết quả',
                    running
                        ? mcpStateText['running']!.text
                        : (c.note.isNotEmpty
                              ? c.note
                              : mcpStateText[state]!.text),
                  ),
                ].where((e) => e.$2.isNotEmpty).toList(),
              );
            }(),
        ],
      ),
    );
  }
  return groups;
}
