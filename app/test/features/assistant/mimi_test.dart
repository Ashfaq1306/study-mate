import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_assistant/core/theme/app_theme.dart';
import 'package:study_assistant/features/assistant/assistant_controller.dart';
import 'package:study_assistant/features/assistant/mimi_avatar.dart';
import 'package:study_assistant/features/assistant/mimi_voice.dart';
import 'package:study_assistant/features/calendar/domain/calendar_event.dart';

void main() {
  final now = DateTime(2026, 12, 13, 9); // a Sunday morning

  CalendarEvent event(CalendarKind kind, String title, DateTime at, {bool allDay = false, bool weekly = false}) =>
      CalendarEvent(kind: kind, title: title, startsAt: at, allDay: allDay, weekly: weekly);

  group('greeting', () {
    test('names the next exam with its day and time', () {
      final events = [
        event(CalendarKind.classSession, 'Maths coaching', DateTime(2026, 12, 13, 16), weekly: true),
        event(CalendarKind.assignment, 'Essay', DateTime(2026, 12, 14, 10)),
        event(CalendarKind.exam, 'Physics', DateTime(2026, 12, 14, 10)),
        event(CalendarKind.exam, 'Chemistry', DateTime(2026, 12, 20, 9, 30)),
        event(CalendarKind.exam, 'Old test', DateTime(2026, 12, 1, 10)),
      ];
      expect(
        greeting('Nadia', events, now),
        "Hi Nadia! I'm Mimi, your study buddy. Your Physics exam is tomorrow at 10 AM. Shall we revise together?",
      );
    });

    test('later exams say the weekday or how many days, and all-day items have no time', () {
      expect(
        greeting('Rafi', [event(CalendarKind.exam, 'Biology', DateTime(2026, 12, 17, 14, 30))], now),
        contains('Your Biology exam is on Thursday at 2:30 PM. What shall we learn today?'),
      );
      expect(
        greeting('Rafi', [event(CalendarKind.exam, 'Final', DateTime(2027, 1, 5), allDay: true)], now),
        contains('Your Final exam is in 23 days.'),
      );
      expect(
        greeting('Rafi', [event(CalendarKind.exam, 'Maths', DateTime(2026, 12, 13), allDay: true)], now),
        contains('Your Maths exam is today.'),
      );
    });

    test('does not say "exam exam"', () {
      expect(
        greeting('Rafi', [event(CalendarKind.exam, 'Maths exam', DateTime(2026, 12, 14, 9))], now),
        contains('Your Maths exam is tomorrow'),
      );
    });

    test('with nothing coming up, invites the student to ask', () {
      expect(greeting('Rafi', [], now), contains('Ask me to explain any topic'));
    });
  });

  test('a proposal from the server becomes a calendar item in local time', () {
    final p = EventProposal.fromJson({
      'kind': 'EXAM',
      'title': 'Maths final',
      'subject': 'Mathematics',
      'startsAt': '2026-12-20T04:00:00.000Z',
      'allDay': false,
      'reminders': [1440, 60],
    });
    final e = p.toEvent();
    expect(e.id, isNull);
    expect(e.kind, CalendarKind.exam);
    expect(e.startsAt, DateTime.utc(2026, 12, 20, 4).toLocal());
    expect(e.reminders, [1440, 60]);
  });

  group('voice', () {
    test('picks a Bangla voice for Bangla replies', () {
      expect(MimiVoice.isBangla('সালোকসংশ্লেষণ খুব সহজ!'), isTrue);
      expect(MimiVoice.isBangla('Photosynthesis is easy'), isFalse);
      expect(MimiVoice.isBangla('DNA মানে কী?'), isTrue);
      expect(MimiVoice.isBangla('123 ...'), isFalse);
    });

    test('drops symbols a voice would read out', () {
      expect(MimiVoice.spokenText('**Step 1**\n- Mix it\n- Heat it #fun'), 'Step 1 Mix it Heat it fun');
    });
  });

  testWidgets('Mimi draws, talks and thinks without errors', (tester) async {
    for (final (talking, thinking) in [(false, false), (true, false), (false, true)]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Center(
            child: MimiAvatar(size: 120, talking: talking, thinking: thinking),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull);
    }
  });
}
