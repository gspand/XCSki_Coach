import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/app/canonical_today.dart';
import 'package:xc_coach/domain/training_plan.dart';

/// XC-EINSTIEG-2 · Einstiegswoche nach der Länge der Pause.
void main() {
  final monday = CalendarDay(2026, 11, 30);

  /// Training on [perWeek] days a week (Tue, Thu, Sat, …) before [monday],
  /// except the days of [breaks] (days before monday, from–to).
  Map<CalendarDay, int> history({
    int perWeek = 2,
    List<(int, int)> breaks = const [],
  }) {
    const order = [2, 4, 6, 7, 1, 3, 5];
    final wanted = order.take(perWeek).toSet();
    return {
      for (var k = 1; k <= 200; k++)
        if (wanted.contains(
              DateTime(
                monday.addDays(-k).year,
                monday.addDays(-k).month,
                monday.addDays(-k).day,
              ).weekday,
            ) &&
            !breaks.any((b) => k >= b.$2 && k <= b.$1))
          monday.addDays(-k): 60,
    };
  }

  EntryReason? reason(Map<CalendarDay, int> m) =>
      CanonicalTodayService.entryReason(monday, m);

  test('one or two days a week without a break: no entry week', () {
    expect(reason(history(perWeek: 1)), isNull);
    expect(reason(history(perWeek: 2)), isNull);
  });

  test('two weeks without training: entry week (pause)', () {
    expect(reason(history(breaks: [(40, 1)])), EntryReason.pause);
  });

  test('after a break under four weeks: back to normal at once', () {
    // 20 days off, training again since last Tuesday.
    expect(reason(history(breaks: [(27, 7)])), isNull);
  });

  test('after a break of four to eight weeks: one more easy week', () {
    // 35 days off, first day back 6 days ago.
    expect(reason(history(breaks: [(41, 7)])), EntryReason.reentry);
    // A week later it is over.
    expect(reason(history(breaks: [(48, 14)])), isNull);
  });

  test('after two months off: two more easy weeks', () {
    expect(reason(history(breaks: [(80, 13)])), EntryReason.reentry);
    expect(reason(history(breaks: [(87, 20)])), isNull);
  });

  test('a new account with few known days: entry (no data)', () {
    expect(
      reason({monday.addDays(-2): 60, monday.addDays(-5): 60}),
      EntryReason.noData,
    );
  });
}
