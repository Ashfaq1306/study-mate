import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_exception.dart';
import '../../core/theme/app_colors.dart';
import '../../core/widgets/choice_controls.dart';
import '../../core/widgets/dreamy_background.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/liquid_glass.dart';
import '../../core/widgets/page_shell.dart';
import '../auth/application/auth_controller.dart';
import '../calendar/application/calendar_controller.dart';
import '../calendar/domain/calendar_event.dart';
import '../reports/report_sheet.dart';
import 'assistant_controller.dart';
import 'mimi_avatar.dart';
import 'mimi_voice.dart';

/// Mimi, the voice study assistant: says hello with the next exam, explains any topic, and turns
/// "my maths exam is on Friday at 10" into a calendar item (with reminders) after the student taps Add.
class AssistantScreen extends ConsumerStatefulWidget {
  const AssistantScreen({super.key});

  @override
  ConsumerState<AssistantScreen> createState() => _AssistantScreenState();
}

class _AssistantScreenState extends ConsumerState<AssistantScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();

  static const _ideas = [
    'When is my next exam?',
    'My maths exam is on Friday at 10 AM',
    'Explain photosynthesis simply',
    'Give me 3 quick practice questions',
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_greet()));
  }

  Future<void> _greet() async {
    final auth = ref.read(authControllerProvider);
    final name = auth is AuthSignedIn ? auth.user.name.split(RegExp(r'\s+')).first : 'friend';
    final fresh = ref.read(mimiProvider).messages.isEmpty;
    var events = const <CalendarEvent>[];
    try {
      events = await ref.read(calendarProvider.future);
    } catch (_) {}
    if (!mounted) return;
    ref.read(mimiProvider.notifier).greet(name, events, DateTime.now());
    if (fresh) unawaited(ref.read(mimiVoiceProvider).say(ref.read(mimiProvider).messages.first.text));
  }

  @override
  void dispose() {
    unawaited(ref.read(mimiVoiceProvider).stop());
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _send([String? preset]) async {
    final text = preset ?? _input.text;
    if (text.trim().isEmpty) return;
    final previous = _input.text;
    _input.clear();
    unawaited(ref.read(mimiVoiceProvider).stop());
    final reply = await ref.read(mimiProvider.notifier).ask(text);
    if (!mounted) return;
    if (reply != null) {
      unawaited(ref.read(mimiVoiceProvider).say(reply));
      _toBottom();
    } else if (preset == null && ref.read(mimiProvider).error != null) {
      _input.text = previous;
    }
  }

  void _toBottom() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (_scroll.hasClients) {
      unawaited(
        _scroll.animateTo(
          _scroll.position.maxScrollExtent + 200,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        ),
      );
    }
  });

  Future<void> _add(int index, EventProposal proposal) async {
    try {
      await ref.read(calendarProvider.notifier).save(proposal.toEvent());
      ref.read(mimiProvider.notifier).markAdded(index);
      unawaited(ref.read(mimiVoiceProvider).say("Saved! I'll remind you before it starts."));
      if (mounted) showSnack(context, 'Added to your calendar, with reminders.');
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(mimiProvider);
    final voice = ref.watch(mimiVoiceProvider);
    final error = state.error;

    return Scaffold(
      body: DreamyBackground(
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
                child: Row(
                  children: [
                    const RoundBackButton(),
                    const SizedBox(width: 8),
                    Expanded(child: Text('Mimi', style: Theme.of(context).textTheme.titleLarge)),
                    StatefulBuilder(
                      builder: (context, setLocal) => IconButton(
                        tooltip: voice.muted ? 'Turn Mimi\'s voice on' : 'Mute Mimi',
                        icon: Icon(
                          voice.muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                          color: AppColors.violet,
                        ),
                        onPressed: () async {
                          await voice.setMuted(!voice.muted);
                          setLocal(() {});
                        },
                      ),
                    ),
                    IconButton(
                      tooltip: 'New chat',
                      icon: Icon(Icons.refresh_rounded, color: AppColors.inkSoft),
                      onPressed: state.thinking
                          ? null
                          : () {
                              unawaited(voice.stop());
                              ref.read(mimiProvider.notifier).clear();
                              unawaited(_greet());
                            },
                    ),
                  ],
                ),
              ),
              ValueListenableBuilder<bool>(
                valueListenable: voice.speaking,
                builder: (context, speaking, _) => GestureDetector(
                  onTap: () => speaking ? voice.stop() : null,
                  child: MimiAvatar(size: 120, talking: speaking, thinking: state.thinking),
                ),
              ),
              Expanded(
                child: ListView(
                  controller: _scroll,
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  children: [
                    for (final (i, m) in state.messages.indexed)
                      _Bubble(
                        message: m,
                        added: state.added.contains(i),
                        onAdd: m.proposal == null ? null : () => _add(i, m.proposal!),
                        onReplay: m.fromStudent ? null : () => voice.say(m.text),
                      ),
                    if (state.thinking) const _Bubble(message: MimiMessage(fromStudent: false, text: ''), typing: true),
                    if (error != null) ...[const SizedBox(height: 8), MessageBanner.error(error.message)],
                    if (state.messages.length <= 1 && !state.thinking) ...[
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final idea in _ideas) ChoicePill(label: idea, selected: false, onTap: () => _send(idea)),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              _InputBar(controller: _input, enabled: !state.thinking, onSend: () => _send()),
            ],
          ),
        ),
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.message, this.typing = false, this.added = false, this.onAdd, this.onReplay});

  final MimiMessage message;
  final bool typing;
  final bool added;
  final VoidCallback? onAdd;
  final VoidCallback? onReplay;

  @override
  Widget build(BuildContext context) {
    final fromStudent = message.fromStudent;
    final bubble = Container(
      constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.8),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      margin: const EdgeInsets.symmetric(vertical: 5),
      decoration: BoxDecoration(
        color: fromStudent ? AppColors.violet : AppColors.card,
        borderRadius: BorderRadius.only(
          topLeft: const Radius.circular(20),
          topRight: const Radius.circular(20),
          bottomLeft: Radius.circular(fromStudent ? 20 : 6),
          bottomRight: Radius.circular(fromStudent ? 6 : 20),
        ),
        boxShadow: [
          BoxShadow(color: AppColors.violet.withValues(alpha: 0.12), blurRadius: 12, offset: const Offset(0, 4)),
        ],
      ),
      child: typing
          ? const SizedBox(width: 36, height: 18, child: Center(child: LinearProgressIndicator(minHeight: 4)))
          : SelectableText(
              message.text,
              style: TextStyle(
                color: fromStudent ? Colors.white : AppColors.ink,
                fontWeight: FontWeight.w600,
                fontSize: 15.5,
                height: 1.4,
              ),
            ),
    );
    if (fromStudent || typing) {
      return Align(alignment: fromStudent ? Alignment.centerRight : Alignment.centerLeft, child: bubble);
    }
    final proposal = message.proposal;
    return Align(
      alignment: Alignment.centerLeft,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          bubble,
          if (proposal != null) _ProposalCard(proposal: proposal, added: added, onAdd: onAdd),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextButton.icon(
                onPressed: onReplay,
                icon: const Icon(Icons.volume_up_rounded, size: 18),
                label: const Text('Hear again'),
              ),
              if (!message.local) ReportLink(kind: ReportKind.tutor, content: message.text),
            ],
          ),
        ],
      ),
    );
  }
}

/// "Add Maths final on Fri 20 Jun, 10:00 AM?" with an Add button.
class _ProposalCard extends StatelessWidget {
  const _ProposalCard({required this.proposal, required this.added, this.onAdd});

  final EventProposal proposal;
  final bool added;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    final material = MaterialLocalizations.of(context);
    final d = proposal.startsAt;
    final when =
        '${material.formatMediumDate(d)}'
        '${proposal.allDay ? '' : ', ${material.formatTimeOfDay(TimeOfDay.fromDateTime(d))}'}';
    return Container(
      constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.8),
      margin: const EdgeInsets.only(top: 2, bottom: 4),
      child: LiquidGlass(
        padding: const EdgeInsets.all(14),
        tint: proposal.kind.color,
        child: Row(
          children: [
            GlassIconTile(icon: proposal.kind.icon, color: proposal.kind.color, size: 40),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(proposal.title, style: Theme.of(context).textTheme.titleSmall),
                  Text(
                    '${proposal.kind.label} · $when',
                    style: TextStyle(color: AppColors.inkSoft, fontWeight: FontWeight.w600, fontSize: 13),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            added
                ? Icon(Icons.check_circle_rounded, color: AppColors.legible(AppColors.mintDeep), semanticLabel: 'Added')
                : FilledButton(onPressed: onAdd, child: const Text('Add')),
          ],
        ),
      ),
    );
  }
}

class _InputBar extends StatelessWidget {
  const _InputBar({required this.controller, required this.enabled, required this.onSend});

  final TextEditingController controller;
  final bool enabled;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 12, 12),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: controller,
              enabled: enabled,
              minLines: 1,
              maxLines: 4,
              maxLength: 2000,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => onSend(),
              decoration: const InputDecoration(hintText: 'Ask Mimi anything…', counterText: ''),
            ),
          ),
          const SizedBox(width: 8),
          Material(
            color: enabled ? AppColors.violet : AppColors.line,
            shape: const CircleBorder(),
            child: IconButton(
              tooltip: 'Send',
              icon: const Icon(Icons.send_rounded, color: Colors.white),
              onPressed: enabled ? onSend : null,
            ),
          ),
        ],
      ),
    );
  }
}
