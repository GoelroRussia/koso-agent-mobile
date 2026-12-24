// The chat beside the computer's screen: his last words, the reply as it
// comes, and what the agent waits on. Everything else is one tap away in the
// whole chat.
import 'dart:async';

import 'package:flutter/material.dart';

import '../data/chat_controller.dart';
import '../nextgen_l10n.dart';
import '../theme/nextgen_theme.dart';
import 'markdown_prose.dart';

class NgRemotePcPanel extends StatelessWidget {
  const NgRemotePcPanel({
    super.key,
    required this.chat,
    required this.onModel,
    required this.onClose,
    required this.onOpenChat,
  });

  final NgChatController chat;

  /// Lets him choose another model for this chat.
  final VoidCallback onModel;
  final VoidCallback onClose;

  /// Shows the whole chat instead of the computer.
  final VoidCallback onOpenChat;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: chat,
    builder: (context, _) {
      final c = NgColors.of(context);
      NgUserItem? asked;
      NgAssistantItem? reply;
      for (final item in chat.items.reversed) {
        if (item is NgUserItem) {
          asked = item;
          break;
        }
        if (item is NgAssistantItem) reply ??= item;
      }
      final request = chat.request;
      final error = chat.error ?? asked?.failure;
      return Material(
        color: c.surface,
        elevation: 6,
        borderRadius: BorderRadius.circular(NgRadii.lg),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _head(c),
            Flexible(
              child: SingleChildScrollView(
                // The end of a growing reply stays in sight.
                reverse: true,
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (asked != null) _asked(c, asked.text),
                    if (reply != null && reply.text.trim().isNotEmpty)
                      NgMarkdownProse(text: reply.text),
                    if (chat.running && request == null) _busy(c, reply),
                    if (error != null && error.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          error,
                          style: NgType.bodySmall.copyWith(color: c.danger),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            if (request != null)
              _RequestCard(
                chat,
                request,
                onOpenChat,
                key: ObjectKey(request),
              ),
          ],
        ),
      );
    },
  );

  Widget _head(NgColors c) => Padding(
    padding: const EdgeInsets.fromLTRB(14, 2, 2, 2),
    child: Row(
      children: [
        Expanded(
          child: InkWell(
            key: const Key('ng-pc-panel-model'),
            onTap: onModel,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  chat.title.isEmpty ? ngL.ng_new_chat : chat.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: NgType.label.copyWith(color: c.text),
                ),
                // What he says here changes a model: he sees who does it.
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        chat.model?.split('/').last ?? ngL.ng_default_model,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: NgType.caption.copyWith(color: c.text2),
                      ),
                    ),
                    Icon(Icons.expand_more, size: 16, color: c.text2),
                  ],
                ),
              ],
            ),
          ),
        ),
        if (chat.running)
          IconButton(
            key: const Key('ng-pc-panel-stop'),
            icon: Icon(Icons.stop_circle_outlined, color: c.danger),
            tooltip: ngL.ng_stop,
            onPressed: () => unawaited(chat.stop()),
          ),
        IconButton(
          key: const Key('ng-pc-panel-open'),
          icon: const Icon(Icons.open_in_full, size: 18),
          onPressed: onOpenChat,
        ),
        Builder(
          builder: (context) => IconButton(
            key: const Key('ng-pc-panel-close'),
            icon: const Icon(Icons.close, size: 20),
            tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
            onPressed: onClose,
          ),
        ),
      ],
    ),
  );

  Widget _asked(NgColors c, String text) => Align(
    alignment: AlignmentDirectional.centerEnd,
    child: Container(
      margin: const EdgeInsetsDirectional.only(start: 30, bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: c.userBubble,
        borderRadius: BorderRadius.circular(NgRadii.md),
      ),
      child: Text(
        text,
        maxLines: 4,
        overflow: TextOverflow.ellipsis,
        style: NgType.bodySmall.copyWith(color: c.onUserBubble),
      ),
    ),
  );

  Widget _busy(NgColors c, NgAssistantItem? reply) {
    NgTool? tool;
    for (final each in reply?.tools ?? const <NgTool>[]) {
      if (each.running) tool = each;
    }
    final doing = tool == null
        ? ngL.ng_working
        : [tool.name, tool.detail ?? ''].where((s) => s.isNotEmpty).join(' · ');
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        children: [
          const SizedBox.square(
            dimension: 14,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              doing,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: NgType.caption.copyWith(color: c.text2),
            ),
          ),
        ],
      ),
    );
  }
}

/// What the agent waits on. An approval and a question with choices are
/// answered here; anything to type is answered in the whole chat.
class _RequestCard extends StatefulWidget {
  const _RequestCard(this.chat, this.request, this.onOpenChat, {super.key});
  final NgChatController chat;
  final NgInputRequest request;
  final VoidCallback onOpenChat;

  @override
  State<_RequestCard> createState() => _RequestCardState();
}

class _RequestCardState extends State<_RequestCard> {
  NgInputRequest get _request => widget.request;

  /// A card takes no answer in its first moment: a tap meant for the one
  /// before it would allow something he has not read.
  bool _ready = false;
  late final Timer _wait;

  @override
  void initState() {
    super.initState();
    _wait = Timer(const Duration(milliseconds: 600), () {
      if (mounted) setState(() => _ready = true);
    });
    if (_request.kind != NgRequestKind.approval) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(widget.chat.acknowledgeApprovalVisible(_request));
      }
    });
  }

  @override
  void dispose() {
    _wait.cancel();
    super.dispose();
  }

  /// The label of each answer, and giving it.
  List<(String, VoidCallback)> get _answers {
    final chat = widget.chat;
    final request = _request;
    if (request.kind == NgRequestKind.approval) {
      return [
        for (final choice in request.choices)
          (
            switch (choice) {
              'once' => ngL.ng_allow_once,
              'session' => ngL.ng_allow_for_this_chat,
              'always' => ngL.ng_always_allow,
              'deny' => ngL.ng_deny,
              _ => choice,
            },
            () => chat.answerApproval(choice, expected: request),
          ),
      ];
    }
    if (request.kind == NgRequestKind.clarify &&
        request.questions.length == 1 &&
        !request.questions.single.multiSelect &&
        request.questions.single.choices.isNotEmpty) {
      return [
        for (final choice in request.questions.single.choices)
          (
            choice,
            () {
              // Not a card that changed under the finger.
              if (identical(chat.request, request)) {
                chat.answerClarify([
                  [choice],
                ]);
              }
            },
          ),
      ];
    }
    return [(ngL.ng_answer, widget.onOpenChat)];
  }

  @override
  Widget build(BuildContext context) {
    final c = NgColors.of(context);
    final request = _request;
    final body = request.kind == NgRequestKind.clarify
        ? request.questions.map((q) => q.question).join('\n')
        : request.body;
    final command = request.command ?? '';
    final answers = _answers;
    return Container(
      key: const Key('ng-pc-panel-request'),
      margin: const EdgeInsets.fromLTRB(10, 0, 10, 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: c.warningSoft,
        border: Border.all(color: c.warning),
        borderRadius: BorderRadius.circular(NgRadii.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(request.title, style: NgType.label.copyWith(color: c.text)),
          const SizedBox(height: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 180),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (body.isNotEmpty)
                    Text(body, style: NgType.bodySmall.copyWith(color: c.text)),
                  if (command.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        command,
                        style: NgType.caption.copyWith(
                          color: c.text2,
                          fontFamily: NgType.mono,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          for (final (i, (label, give)) in answers.indexed)
            Padding(
              padding: EdgeInsets.only(top: i == 0 ? 0 : 6),
              child: i == 0
                  ? FilledButton(
                      onPressed: _ready ? give : null,
                      child: Text(label, textAlign: TextAlign.center),
                    )
                  : OutlinedButton(
                      onPressed: _ready ? give : null,
                      child: Text(label, textAlign: TextAlign.center),
                    ),
            ),
        ],
      ),
    );
  }
}
