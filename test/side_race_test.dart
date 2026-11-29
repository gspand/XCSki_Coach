import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/app/canonical_today.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_coach/intelligence/planning/week_composer.dart';
import 'package:xc_ski_coach/coach_store.dart';
import 'package:xc_ski_coach/unit_kind.dart';

const _jan = 'own-athlete';

/// XC-RENNEN-2: B- und C-Rennen stehen im Plan – mit Mini-Taper (B) bzw.
/// aus dem Training heraus (C), jeweils als harte Einheit der Woche.
void main() {
  final now = DateTime(2026, 11, 26, 8);
  final today = CalendarDay.ofLocal(now);

  CoachStore store() {
    final s = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
    void goal(String id, String name, int inDays, GoalPriority p,
        {int? seconds, double? km}) {
      s.goals.saveGoal(
        TrainingGoal(
          name: name,
          day: today.addDays(inDays),
          modality: TrainingModality.skiSkating,
          priority: p,
          distanceKm: km,
          targetSeconds: seconds,
        ),
        id: id,
        organizationId: organization,
        athleteId: _jan,
        nowUtcUs: now.microsecondsSinceEpoch,
      );
    }

    goal('a', 'Koasalauf', 65, GoalPriority.a, km: 50, seconds: 9000);
    goal('b', 'Volkslauf', 4, GoalPriority.b, seconds: 3000);
    goal('c', 'Vereinsrennen', 10, GoalPriority.c, km: 10);
    return s;
  }

  test('a B race gets activation, race and an easy day after', () {
    final s = store();
    addTearDown(s.db.dispose);
    final week = s.today.week(_jan, now: now, days: 14);
    final race = week[4];
    expect(race.title, 'Rennen (B): Volkslauf');
    expect(race.isRace, isTrue);
    expect(race.minutes, 50);
    expect(race.isIntense, isTrue);
    expect(unitKindOf(race), UnitKind.race);
    expect(race.note, contains('Bosquet'));
    expect(week[3].title, 'Aktivierung vor dem Rennen');
    expect(week[3].minutes, 25);
    expect(week[3].isIntense, isFalse);
    expect(week[5].isIntense, isFalse);
    expect(week[5].minutes, lessThanOrEqualTo(45));
    // The main goal still frames the season.
    expect(
      week.any((d) => d.phase == CoachPhase.taper || d.phase == CoachPhase.race),
      isFalse,
    );
  });

  test('a C race is trained through and counts as the hard day', () {
    final s = store();
    addTearDown(s.db.dispose);
    final week = s.today.week(_jan, now: now, days: 14);
    final race = week[10];
    expect(race.title, 'Rennen (C): Vereinsrennen');
    expect(race.minutes, 35); // 10 km × 3,5 min
    expect(race.note, contains('ohne Taper'));
    expect(week[9].title, isNot(contains('Aktivierung')));
    // No other hard day right next to a race.
    for (final i in [3, 5, 9, 11]) {
      expect(week[i].isIntense, isFalse, reason: '${week[i].day}');
    }
    final slots = s.today.slotsOf(_jan, now, s.today.of(_jan, now: now).state);
    final slot = slots[10];
    expect(slot.locked, isTrue);
    expect(slot.kind, SlotKind.threshold);
  });

  test('without other races nothing changes', () {
    final s = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
    addTearDown(s.db.dispose);
    expect(s.today.sideRaces(_jan, null), isEmpty);
  });
}
