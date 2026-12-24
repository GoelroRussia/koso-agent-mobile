// The "Công việc" | "Lệnh MCP" pane: what the agents on the PC are working on
// and the MCP commands they sent, read from the koso-bim plugin of the
// connected Hermes. Read-only. It asks again every 5 s while it is on screen
// (its route on top, the app in sight), never while hidden. On a wide window
// it stands right of the chat; on a narrow one [NgTasksPage] shows it.
import 'dart:async';

import 'package:flutter/material.dart';

import '../data/tasks_feed.dart';
import '../nextgen_l10n.dart';
import '../theme/nextgen_theme.dart';
import 'nextgen_scope.dart';

/// Opens [session] (the chat's newest stored id) of [profile] in the app.
/// False when it cannot be opened here: the pane stays as it is.
typedef NgOpenTaskChat =
    bool Function(String session, String profile, String title);

class NgTasksPane extends StatefulWidget {
  const NgTasksPane({
    super.key,
    required this.onOpenChat,
    this.onClose,
    this.source,
    this.clock,
    this.refreshEvery = tasksRefreshEvery,
  });

  final NgOpenTaskChat onOpenChat;

  /// Shown as a close button (the column beside the chat).
  final VoidCallback? onClose;

  /// Null reads the connected Hermes' dashboard.
  final NgTasksSource? source;
  final DateTime Function()? clock;
  final Duration refreshEvery;

  @override
  State<NgTasksPane> createState() => _NgTasksPaneState();
}

class _NgTasksPaneState extends State<NgTasksPane> with WidgetsBindingObserver {
  int _tab = 0;

  /// The card whose detail is shown; null shows every card.
  TaskChat? _open;
  bool _hideDone = true;
  final Map<String, bool> _fold = {};
  String? _openRow;
  final Map<String, double> _firstSeen = {};

  TasksOverview? _overview;
  String _overviewSession = '';
  Object? _overviewError;
  double _overviewAt = 0;

  McpLog? _log;
  Object? _logError;
  double _logAt = 0;

  bool _busy = false;
  bool _started = false;
  bool _inSight = true;
  Timer? _timer;

  double _clientS() =>
      (widget.clock ?? DateTime.now)().millisecondsSinceEpoch / 1000;

  /// The server's clock now (its answer's `now` plus the time since).
  double _serverNow(double now, double at) =>
      now > 0 ? now + (_clientS() - at) : _clientS();

  NgTasksSource _source() =>
      widget.source ??
      NgDashboardTasksSource(NgScope.of(context).gateway.dashboard);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _timer = Timer.periodic(widget.refreshEvery, (_) => _tick());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    unawaited(_refresh());
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final was = _inSight;
    _inSight = state == AppLifecycleState.resumed;
    if (_inSight && !was && _visible) unawaited(_refresh());
  }

  /// On screen: the app in sight and nothing pushed over this pane's route.
  bool get _visible =>
      mounted && _inSight && (ModalRoute.of(context)?.isCurrent ?? true);

  void _tick() {
    if (!_visible) return;
    setState(() {}); // the durations
    unawaited(_refresh());
  }

  String get _target => _open?.id ?? '';

  Future<void> _refresh() async {
    if (_busy || !mounted) return;
    _busy = true;
    final source = _source();
    final tab = _tab;
    final session = _target;
    try {
      if (tab == 0) {
        TasksOverview? got;
        Object? error;
        try {
          got = await source.overview(session);
        } catch (e) {
          error = e;
        }
        if (!mounted) return;
        setState(() {
          _overview = got;
          _overviewError = error;
          if (got != null) {
            _overviewSession = session;
            _overviewAt = _clientS();
            updateFirstSeen(_firstSeen, got.chats, got.now);
          }
        });
      } else {
        McpLog? got;
        Object? error;
        try {
          got = await source.mcpLog('');
        } catch (e) {
          error = e;
        }
        if (!mounted) return;
        setState(() {
          _log = got;
          _logError = error;
          if (got != null) _logAt = _clientS();
        });
      }
    } finally {
      _busy = false;
    }
    // Another tab or chat was opened meanwhile.
    if (mounted && _visible && (tab != _tab || session != _target)) {
      unawaited(_refresh());
    }
  }

  void _setTab(int tab) {
    if (tab == _tab) return;
    setState(() => _tab = tab);
    unawaited(_refresh());
  }

  void _openCard(TaskChat? chat) {
    setState(() => _open = chat);
    unawaited(_refresh());
  }

  void _openChat(String session, String profile, String title) {
    if (session.isEmpty) return;
    widget.onOpenChat(session, profile, title);
  }

  @override
  Widget build(BuildContext context) {
    final c = NgColors.of(context);
    return Material(
      key: const ValueKey('ng-tasks-pane'),
      color: c.background,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _header(c),
          Expanded(child: _tab == 0 ? _tasks(c) : _mcp(c)),
        ],
      ),
    );
  }

  Widget _header(NgColors c) {
    Widget tab(int i, String label, String key) {
      final on = _tab == i;
      return Expanded(
        child: Semantics(
          selected: on,
          button: true,
          child: Material(
            color: on ? c.surface : Colors.transparent,
            borderRadius: BorderRadius.circular(NgRadii.xs),
            child: InkWell(
              key: ValueKey(key),
              borderRadius: BorderRadius.circular(NgRadii.xs),
              onTap: () => _setTab(i),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 7),
                child: Text(
                  label,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: NgType.label.copyWith(
                    color: on ? c.text : c.text2,
                    fontWeight: on ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: c.stroke)),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(10, 8, widget.onClose == null ? 10 : 2, 8),
        child: Row(
          children: [
            Expanded(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: c.surface2,
                  borderRadius: BorderRadius.circular(NgRadii.sm),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(3),
                  child: Row(
                    children: [
                      tab(0, kTasksTitle, 'ng-tasks-tab-tasks'),
                      tab(1, kMcpTitle, 'ng-tasks-tab-mcp'),
                    ],
                  ),
                ),
              ),
            ),
            if (widget.onClose != null)
              IconButton(
                key: const ValueKey('ng-tasks-pane-close'),
                tooltip: 'Đóng',
                icon: const Icon(Icons.close),
                onPressed: widget.onClose,
              ),
          ],
        ),
      ),
    );
  }

  Widget _note(NgColors c, String text, {Key? key}) => Padding(
    key: key,
    padding: const EdgeInsets.all(12),
    child: Text(text, style: NgType.bodySmall.copyWith(color: c.text2)),
  );

  Widget _section(NgColors c, String text) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
    child: Text(
      text.toUpperCase(),
      style: NgType.eyebrow.copyWith(color: c.text3),
    ),
  );

  Color _toneColor(NgColors c, String tone) => switch (tone) {
    'waiting' => c.danger,
    'running' => c.warning,
    'done' => c.success,
    _ => c.text3,
  };

  Widget _bar(NgColors c, int pct, bool waiting) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: ClipRRect(
      borderRadius: BorderRadius.circular(3),
      child: SizedBox(
        height: 6,
        child: ColoredBox(
          color: c.surface3,
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: FractionallySizedBox(
              widthFactor: pct.clamp(0, 100) / 100,
              heightFactor: 1,
              child: ColoredBox(color: waiting ? c.danger : c.success),
            ),
          ),
        ),
      ),
    ),
  );

  // ---- "Công việc" ----------------------------------------------------------

  Widget _tasks(NgColors c) {
    final data = _overview;
    if (data == null) {
      final error = _overviewError;
      return _note(
        c,
        error == null ? kTasksLoading : tasksErrorText(error, mcp: false),
        key: const ValueKey('ng-tasks-note'),
      );
    }
    final nowS = _serverNow(data.now, _overviewAt);
    final open = _open;
    if (open != null) return _detail(c, data, open, nowS);
    final cards = taskCards(
      data,
      hideDone: _hideDone,
      nowS: nowS,
      seen: _firstSeen,
    );
    final background = tasksBackgroundRows(data, null, nowS);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ListView(
            key: const PageStorageKey('ng-tasks-cards'),
            padding: const EdgeInsets.symmetric(vertical: 6),
            children: [
              for (final card in cards) _card(c, card),
              if (cards.isEmpty) _note(c, kTasksEmpty),
              ..._background(c, background, kTasksBgAll),
            ],
          ),
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: c.stroke)),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 2, 4, 2),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    kTasksClickHint,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: NgType.caption.copyWith(color: c.text3),
                  ),
                ),
                InkWell(
                  key: const ValueKey('ng-tasks-hide-done'),
                  onTap: () => setState(() => _hideDone = !_hideDone),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Checkbox(
                        value: _hideDone,
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        onChanged: (v) => setState(() => _hideDone = v ?? true),
                      ),
                      Text(
                        kTasksHideDone,
                        style: NgType.caption.copyWith(color: c.text3),
                      ),
                      const SizedBox(width: 6),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _card(NgColors c, TaskCardModel card) {
    final chat = card.chat;
    final waiting = card.line.tone == 'waiting';
    final progress = card.progress;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      child: Material(
        color: c.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(NgRadii.sm),
          side: BorderSide(color: c.stroke),
        ),
        child: InkWell(
          key: ValueKey('ng-task-card-${chat.profile}:${chat.id}'),
          borderRadius: BorderRadius.circular(NgRadii.sm),
          onTap: () => _openCard(chat),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 9, 10, 9),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      key: ValueKey('ng-task-dot-${chat.state}'),
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: _toneColor(c, chat.state),
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        card.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: NgType.label.copyWith(
                          color: c.text,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (card.tag.isNotEmpty) ...[
                      const SizedBox(width: 4),
                      Text(
                        card.tag,
                        style: NgType.caption.copyWith(color: c.text3),
                      ),
                    ],
                    if (progress != null) ...[
                      const SizedBox(width: 6),
                      Text(
                        progress.text,
                        style: NgType.caption.copyWith(
                          color: waiting ? c.danger : c.success,
                        ),
                      ),
                    ],
                  ],
                ),
                if (progress != null) _bar(c, progress.pct, waiting),
                const SizedBox(height: 4),
                Text(
                  card.line.text,
                  maxLines: waiting ? 2 : 1,
                  overflow: TextOverflow.ellipsis,
                  style: NgType.caption.copyWith(
                    color: waiting ? c.danger : c.text2,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _background(
    NgColors c,
    List<({String key, String title, String right, String sub})> rows,
    String label,
  ) => [
    if (rows.isNotEmpty) _section(c, label),
    for (final r in rows)
      Container(
        key: ValueKey('ng-task-bg-${r.key}'),
        margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(NgRadii.xs),
          border: Border.all(color: c.stroke),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    r.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: NgType.bodySmall.copyWith(color: c.text),
                  ),
                ),
                if (r.right.isNotEmpty)
                  Text(
                    r.right,
                    style: NgType.caption.copyWith(color: c.text3),
                  ),
              ],
            ),
            if (r.sub.isNotEmpty)
              Text(
                r.sub,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: NgType.caption.copyWith(color: c.text3),
              ),
          ],
        ),
      ),
  ];

  TaskChat? _find(List<TaskChat> chats, String id) {
    for (final chat in chats) {
      if (chat.id == id || chat.tip == id) return chat;
    }
    return null;
  }

  Widget _detail(NgColors c, TasksOverview data, TaskChat open, double nowS) {
    final loaded = _overviewSession == open.id && data.detail != null;
    final chat = loaded ? data.detail! : (_find(data.chats, open.id) ?? open);
    final d = taskDetail(chat, loaded: loaded, nowS: nowS, seen: _firstSeen);
    final waiting = d.line.tone == 'waiting';
    Widget note(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(12, 2, 12, 6),
      child: Text(text, style: NgType.bodySmall.copyWith(color: c.text2)),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(2, 2, 6, 0),
          child: Row(
            children: [
              TextButton.icon(
                key: const ValueKey('ng-task-back'),
                onPressed: () => _openCard(null),
                icon: const Icon(Icons.arrow_back, size: 18),
                label: const Text(kTasksBack),
              ),
              const Spacer(),
              TextButton(
                key: const ValueKey('ng-task-open-chat'),
                onPressed: () =>
                    _openChat(chat.openId, chat.profile, chat.title),
                child: const Text(kTasksOpenChat),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            key: ValueKey('ng-task-detail-${open.id}'),
            padding: const EdgeInsets.only(bottom: 8),
            children: [
              Container(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
                decoration: BoxDecoration(
                  border: Border(bottom: BorderSide(color: c.stroke)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            d.title.isEmpty ? '…' : d.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: NgType.heading.copyWith(color: c.text),
                          ),
                        ),
                        if (d.progressText.isNotEmpty)
                          Text(
                            d.progressText,
                            style: NgType.caption.copyWith(color: c.success),
                          ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      d.line.text,
                      style: NgType.caption.copyWith(
                        color: waiting ? c.danger : c.text2,
                      ),
                    ),
                    if (d.progressText.isNotEmpty) _bar(c, d.pct, waiting),
                  ],
                ),
              ),
              if (d.todos.isNotEmpty) ...[
                _section(c, kTasksList),
                for (final item in d.todos) _item(c, item),
              ],
              if (d.request.isNotEmpty || d.steps.isNotEmpty) ...[
                _section(c, kTasksSteps),
                if (d.request.isNotEmpty) note('Yêu cầu: ${d.request}'),
                if (d.more > 0) note('… ${d.more} bước trước đó'),
                for (final item in d.steps) _item(c, item),
              ],
              if (d.emptyText.isNotEmpty) note(d.emptyText),
              ..._background(
                c,
                tasksBackgroundRows(data, chat.id, nowS),
                kTasksBg,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _item(NgColors c, TaskItemModel item) {
    final running = item.status == 'in_progress';
    final struck =
        !item.plain &&
        (item.status == 'completed' || item.status == 'cancelled');
    final (String mark, Color color) = switch (item.status) {
      'completed' => ('✓', c.success),
      'cancelled' => ('✕', c.danger),
      'in_progress' => ('▶', c.warning),
      _ => ('○', c.text3),
    };
    return Container(
      color: running ? c.warningSoft : Colors.transparent,
      padding: EdgeInsets.fromLTRB(item.nested ? 32 : 12, 5, 12, 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 18,
            child: Text(
              mark,
              textAlign: TextAlign.center,
              style: NgType.bodySmall.copyWith(color: color),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.content,
                  style: NgType.bodySmall.copyWith(
                    color: struck ? c.text3 : c.text,
                    fontWeight: running ? FontWeight.w600 : FontWeight.w400,
                    decoration: struck
                        ? TextDecoration.lineThrough
                        : TextDecoration.none,
                  ),
                ),
                if (item.sub.isNotEmpty)
                  Text(
                    item.sub,
                    style: NgType.caption.copyWith(color: c.text3),
                  ),
              ],
            ),
          ),
          if (item.meta.isNotEmpty) ...[
            const SizedBox(width: 6),
            Text(item.meta, style: NgType.caption.copyWith(color: c.text3)),
          ],
        ],
      ),
    );
  }

  // ---- "Lệnh MCP" -----------------------------------------------------------

  Widget _mcp(NgColors c) {
    final log = _log;
    if (log == null) {
      final error = _logError;
      return _note(
        c,
        error == null ? kTasksLoading : tasksErrorText(error, mcp: true),
        key: const ValueKey('ng-mcp-note'),
      );
    }
    final nowS = _serverNow(log.now, _logAt);
    final groups = mcpGroups(log, fold: _fold, nowS: nowS);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
          child: Text(
            mcpToday(log),
            key: const ValueKey('ng-mcp-today'),
            style: NgType.caption.copyWith(color: c.text2),
          ),
        ),
        Divider(height: 1, thickness: 1, color: c.stroke),
        Expanded(
          child: ListView(
            key: const PageStorageKey('ng-mcp-groups'),
            children: [
              for (final g in groups) _group(c, g),
              if (groups.isEmpty) _note(c, kMcpEmpty),
            ],
          ),
        ),
      ],
    );
  }

  Widget _stateMark(NgColors c, String state) {
    final st = mcpStateText[state] ?? mcpStateText['unknown']!;
    return Tooltip(
      message: st.text,
      child: Text(
        st.icon,
        key: ValueKey('ng-mcp-state-$state'),
        style: NgType.caption.copyWith(
          color: switch (state) {
            'ok' => c.success,
            'error' => c.danger,
            'running' => c.warning,
            _ => c.text3,
          },
        ),
      ),
    );
  }

  Widget _group(NgColors c, McpGroupModel g) {
    final small = NgType.caption.copyWith(color: c.text3);
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: c.stroke)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Material(
            color: c.surface2,
            child: InkWell(
              key: ValueKey('ng-mcp-group-${g.key}'),
              onTap: () => setState(() => _fold[g.key] = !g.open),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(6, 7, 12, 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          g.open ? Icons.expand_more : Icons.chevron_right,
                          size: 18,
                          color: c.text3,
                        ),
                        const SizedBox(width: 2),
                        Expanded(
                          child: Text(
                            g.text,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: NgType.label.copyWith(
                              color: c.text,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (g.running) ...[
                          const SizedBox(width: 4),
                          _stateMark(c, 'running'),
                        ],
                        const SizedBox(width: 6),
                        Text(g.at, style: small),
                      ],
                    ),
                    Padding(
                      padding: const EdgeInsets.only(left: 20, top: 3),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              [
                                g.apps.join(', '),
                                if (g.chat.isNotEmpty) g.chat,
                              ].where((s) => s.isNotEmpty).join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: small,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(g.count, style: small),
                          if (g.errors.isNotEmpty) ...[
                            const SizedBox(width: 6),
                            Text(
                              g.errors,
                              style: small.copyWith(color: c.danger),
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (g.open && g.file.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(left: 20, top: 2),
                        child: Text(
                          g.file,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: small,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          if (g.open)
            for (final row in g.rows) _row(c, row),
        ],
      ),
    );
  }

  Widget _row(NgColors c, McpRowModel row) {
    final open = _openRow == row.call.id;
    final small = NgType.caption.copyWith(color: c.text3);
    final call = row.call;
    return Container(
      color: row.state == 'running' ? c.warningSoft : Colors.transparent,
      padding: const EdgeInsets.only(left: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            key: ValueKey('ng-mcp-row-${call.id}'),
            onTap: () => setState(() => _openRow = open ? null : call.id),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 12, 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          row.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: NgType.bodySmall.copyWith(color: c.text),
                        ),
                      ),
                      if (call.write) ...[
                        const SizedBox(width: 4),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(3),
                            border: Border.all(color: c.warning),
                          ),
                          child: Text(
                            'ghi',
                            style: small.copyWith(color: c.warning),
                          ),
                        ),
                      ],
                      const SizedBox(width: 6),
                      _stateMark(c, row.state),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          row.sub.isNotEmpty ? row.sub : row.where,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: row.state == 'error'
                              ? small.copyWith(color: c.danger)
                              : small,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        row.sub.isNotEmpty && row.where.isNotEmpty
                            ? '${row.where} · ${row.meta}'
                            : row.meta,
                        style: small,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          if (open)
            Container(
              key: ValueKey('ng-mcp-detail-${call.id}'),
              margin: const EdgeInsets.fromLTRB(8, 0, 12, 8),
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: c.surface2,
                borderRadius: BorderRadius.circular(NgRadii.xs),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final (label, value) in row.detail)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: '$label: ',
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            TextSpan(text: value),
                          ],
                        ),
                        style: NgType.caption.copyWith(color: c.text2),
                      ),
                    ),
                  if (call.chatId.isNotEmpty)
                    TextButton(
                      key: ValueKey('ng-mcp-open-chat-${call.id}'),
                      style: TextButton.styleFrom(
                        padding: EdgeInsets.zero,
                        minimumSize: const Size(0, 32),
                        alignment: AlignmentDirectional.centerStart,
                      ),
                      onPressed: () => _openChat(
                        call.chatTip.isNotEmpty
                            ? call.chatTip
                            : (call.session.isNotEmpty
                                  ? call.session
                                  : call.chatId),
                        call.chatProfile,
                        call.chatTitle,
                      ),
                      child: Text(
                        'Mở chat: ${tasksTruncate(call.chatTitle.isNotEmpty ? call.chatTitle : call.chatId, 40)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// The pane as a page of its own (narrow windows: the sidebar's tile).
class NgTasksPage extends StatelessWidget {
  const NgTasksPage({super.key, required this.onOpenChat, this.source});

  final NgOpenTaskChat onOpenChat;
  final NgTasksSource? source;

  @override
  Widget build(BuildContext context) {
    final c = NgColors.of(context);
    return Scaffold(
      backgroundColor: c.background,
      appBar: AppBar(
        backgroundColor: c.background,
        surfaceTintColor: Colors.transparent,
        title: Text(
          ngL.ng_tasks_pane,
          style: NgType.heading.copyWith(color: c.text),
        ),
      ),
      body: NgTasksPane(
        source: source,
        onOpenChat: (session, profile, title) {
          final opened = onOpenChat(session, profile, title);
          if (opened && context.mounted) Navigator.of(context).maybePop();
          return opened;
        },
      ),
    );
  }
}
