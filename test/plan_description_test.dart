import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/coach_decision.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_ski_coach/coach_plan.dart';
import 'package:xc_ski_coach/coach_store.dart';

/// Keine Einheit landet im Plan, ohne dass man sie ohne Rückfrage
/// durchführen kann: Ziel, Einlaufen, Hauptteil mit Dauer, Intensität,
/// Pausen, Auslaufen, Material und Ort; bei Tests, wie getestet wird.
void main() {
  final now = DateTime(2026, 11, 27, 8);
  final today = CalendarDay.ofLocal(now);

  void expectDescribed(List<PlanDay> plan, String who) {
    final training = plan.where(
      (d) => d.kind == PlanDayKind.training || d.kind == PlanDayKind.race,
    );
    expect(training, isNotEmpty, reason: who);
    for (final d in training) {
      final w = d.description;
      final at = '$who ${d.day.key} ${d.title}';
      expect(w, isNotNull, reason: at);
      expect(w!.missing, isEmpty, reason: at);
      if (RegExp('test', caseSensitive: false).hasMatch(d.title)) {
        expect(w.isTest, isTrue, reason: at);
        expect(w.test, contains('Gemessen'), reason: at);
      }
    }
  }

  for (final raceIn in [64, 9]) {
    test('jeder Trainingstag beider Profile ist vollständig beschrieben '
        '(Wettkampf in $raceIn Tagen)', () {
      final s = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
      addTearDown(s.db.dispose);
      for (final athlete in s.athletes) {
        s.goals.saveGoal(
          TrainingGoal(
            name: 'Steiralauf',
            day: today.addDays(raceIn),
            modality: TrainingModality.skiSkating,
            distanceKm: 50,
            targetSeconds: 8100,
          ),
          id: 'goal-${athlete.id}',
          organizationId: organization,
          athleteId: athlete.id,
          nowUtcUs: now.microsecondsSinceEpoch,
        );
        final plan = s.plan.days(athlete.id, now: now);
        expectDescribed(plan, athlete.id);
        if (raceIn < CoachPlan.horizon) {
          expect(
            plan.where((d) => d.kind == PlanDayKind.race),
            isNotEmpty,
            reason: athlete.id,
          );
        }
      }
    });
  }

  test('die Beschreibung übersteht den Neustart', () {
    final s = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
    addTearDown(s.db.dispose);
    final athlete = s.athletes.first.id;
    final first = s.plan.days(athlete, now: now);
    final again = CoachPlan(s).days(athlete, now: now);
    for (var i = 0; i < first.length; i++) {
      expect(again[i].description?.toJson(), first[i].description?.toJson());
    }
  });
}
