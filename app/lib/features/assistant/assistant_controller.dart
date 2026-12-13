import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/network/api_client.dart';
import '../../core/network/api_exception.dart';
import '../auth/application/auth_controller.dart';
import '../calendar/domain/calendar_event.dart';

/// AI answers can take a little while; the server gives up well before this.
const _aiTimeout = Duration(seconds: 150);

/// A calendar item Mimi offers to add. Nothing is saved until the student taps Add.
class EventProposal {
  const EventProposal({
    required this.kind,
    required this.title,
    required this.subject,
    required this.startsAt,
    required this.allDay,
    required this.reminders,
  });

  factory EventProposal.fromJson(Map<String, Object?> json) => EventProposal(
    kind: CalendarKind.fromApi(json['kind']! as String),
    title: json['title']! as String,
    subject: (json['subject'] as String?) ?? '',
    startsAt: DateTime.parse(json['startsAt']! as String).toLocal(),
    allDay: json['allDay'] == true,
    reminders: [for (final m in (json['reminders'] as List<Object?>?) ?? const []) (m! as num).toInt()],
  );

  final CalendarKind kind;
  final String title;
  final String subject;
  final DateTime startsAt;
  final bool allDay;
  final List<int> reminders;

  CalendarEvent toEvent() => CalendarEvent(
    kind: kind,
    title: title,
    subject: subject,
    startsAt: startsAt,
    allDay: allDay,
    reminders: reminders,
  );
}

class MimiMessage {
  const MimiMessage({required this.fromStudent, required this.text, this.proposal, this.local = false});

  final bool fromStudent;
  final String text;

  /// Something Mimi offers to add to the calendar.
  final EventProposal? proposal;

  /// Written by the app itself (the greeting), not sent to the AI as history.
  final bool local;
}

class MimiState {
  const MimiState({this.messages = const [], this.thinking = false, this.error, this.added = const {}});

  final List<MimiMessage> messages;
  final bool thinking;
  final ApiException? error;

  /// Proposals already added to the calendar (by message index), so Add can't be tapped twice.
  final Set<int> added;

  MimiState copyWith({List<MimiMessage>? messages, bool? thinking, ApiException? error, Set<int>? added}) => MimiState(
    messages: messages ?? this.messages,
    thinking: thinking ?? this.thinking,
    error: error,
    added: added ?? this.added,
  );
}

/// POST /v1/assistant.
class AssistantApi {
  const AssistantApi(this._client);

  final ApiClient _client;

  Future<({String reply, EventProposal? proposal})> ask(List<({String role, String content})> messages) async {
    final json = await _client.post(
      '/v1/assistant',
      data: {
        'messages': [
          for (final m in messages) {'role': m.role, 'content': m.content},
        ],
        'utcOffsetMinutes': DateTime.now().timeZoneOffset.inMinutes,
      },
      timeout: _aiTimeout,
    );
    final proposal = json['proposal'];
    return (
      reply: json['reply']! as String,
      proposal: proposal is Map<String, Object?> ? EventProposal.fromJson(proposal) : null,
    );
  }
}

final assistantApiProvider = Provider<AssistantApi>((ref) => AssistantApi(ref.watch(apiClientProvider)));

final mimiProvider = NotifierProvider<MimiController, MimiState>(MimiController.new);

/// The chat with Mimi, kept while the app is open. Each account gets its own.
class MimiController extends Notifier<MimiState> {
  /// The server accepts the latest 20 messages.
  static const _maxHistory = 20;
  int _chat = 0;

  @override
  MimiState build() {
    ref.watch(authControllerProvider.select((s) => s is AuthSignedIn ? s.user.id : null));
    _chat++;
    return const MimiState();
  }

  /// Mimi says hello first, with the next exam from the calendar (no AI needed).
  void greet(String name, List<CalendarEvent> events, DateTime now) {
    if (state.messages.isNotEmpty) return;
    state = state.copyWith(messages: [MimiMessage(fromStudent: false, text: greeting(name, events, now), local: true)]);
  }

  /// Returns Mimi's reply (to read aloud), or null when it failed or the chat moved on.
  Future<String?> ask(String question) async {
    final text = question.trim();
    if (text.isEmpty || state.thinking) return null;
    final chat = _chat;
    final messages = [...state.messages, MimiMessage(fromStudent: true, text: text)];
    state = state.copyWith(messages: messages, thinking: true);

    var history = [
      for (final m in messages)
        if (!m.local) m,
    ];
    if (history.length > _maxHistory) history = history.sublist(history.length - _maxHistory);
    while (history.isNotEmpty && !history.first.fromStudent) {
      history = history.sublist(1);
    }
    try {
      final answer = await ref.read(assistantApiProvider).ask([
        for (final m in history) (role: m.fromStudent ? 'user' : 'assistant', content: m.text),
      ]);
      if (!ref.mounted || chat != _chat || !identical(state.messages, messages)) return null;
      state = state.copyWith(
        messages: [
          ...messages,
          MimiMessage(fromStudent: false, text: answer.reply, proposal: answer.proposal),
        ],
        thinking: false,
      );
      return answer.reply;
    } on ApiException catch (e) {
      if (!ref.mounted || chat != _chat || !identical(state.messages, messages)) return null;
      state = state.copyWith(messages: messages.sublist(0, messages.length - 1), thinking: false, error: e);
      return null;
    }
  }

  void markAdded(int index) => state = state.copyWith(added: {...state.added, index});

  void clear() {
    if (state.thinking) return;
    _chat++;
    state = const MimiState();
  }
}

/// Mimi's hello: the student's next exam (or other item) from their calendar, in friendly words.
String greeting(String name, List<CalendarEvent> events, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  final upcoming = [
    for (final e in events)
      if (!e.weekly &&
          (e.allDay
              ? !DateTime(e.startsAt.year, e.startsAt.month, e.startsAt.day).isBefore(today)
              : e.startsAt.isAfter(now)))
        e,
  ]..sort((a, b) => a.startsAt.compareTo(b.startsAt));
  final exam = upcoming.where((e) => e.kind == CalendarKind.exam).firstOrNull;
  final next = exam ?? upcoming.firstOrNull;
  final hello = 'Hi $name! I\'m Mimi, your study buddy.';
  if (next == null) {
    return '$hello Ask me to explain any topic, or tell me when your next exam is and I\'ll remind you.';
  }
  final days = DateTime(next.startsAt.year, next.startsAt.month, next.startsAt.day).difference(today).inDays;
  final when = switch (days) {
    0 => 'today',
    1 => 'tomorrow',
    < 7 => 'on ${_weekdays[next.startsAt.weekday - 1]}',
    _ => 'in $days days',
  };
  final time = next.allDay ? '' : ' at ${_clock(next.startsAt)}';
  final what = next.kind == CalendarKind.exam ? 'Your ${next.title} exam' : 'Your ${next.title}';
  final cheer = next.kind == CalendarKind.exam && days <= 2
      ? ' Shall we revise together?'
      : ' What shall we learn today?';
  return '$hello ${what.replaceAll(RegExp(r' exam exam$', caseSensitive: false), ' exam')} is $when$time.$cheer';
}

const _weekdays = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

String _clock(DateTime d) {
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  final m = d.minute == 0 ? '' : ':${d.minute.toString().padLeft(2, '0')}';
  return '$h$m ${d.hour < 12 ? 'AM' : 'PM'}';
}
