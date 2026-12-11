// XC-KRANK-1 (Nachtrag): Ein selbst eingetragenes Rennen oder eine feste
// Einheit sagt «Krank» nicht von sich aus ab. Der Termin bleibt, steht auf
// Heute mit «Krank – Empfehlung: absagen oder verschieben» und einem Knopf
// «Absagen»; «Rückgängig» holt ihn zurück.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/app/coach_plan_service.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_coach/intelligence/planning/workout_catalogue.dart';
import 'package:xc_coach/intelligence/workout_selection/illness_return.dart';
import 'package:xc_ski_coach/coach_store.dart';
import 'package:xc_ski_coach/illness_appointment.dart';
import 'package:xc_ski_coach/main.dart';

import 'phone_fit.dart';

void main() {
  final today = CalendarDay.ofLocal(DateTime.now());

  void race(CoachStore s, String athlete, CalendarDay day) => s.goals.saveGoal(
    TrainingGoal(
      name: 'Volkslauf',
      day: day,
      modality: TrainingModality.skiSkating,
      distanceKm: 15,
      priority: GoalPriority.c,
    ),
    id: 'volkslauf',
    organizationId: organization,
    athleteId: athlete,
    nowUtcUs: 2,
  );

  testWidgets('Heute: Rennen bleibt, ist markiert, Absagen und Rückgängig', (
    tester,
  ) async {
    usePhone(tester, phones.last, 1);
    await loadAppFonts();
    final s = seededStore();
    addTearDown(s.db.dispose);
    final athlete = s.athletes.first.id;
    race(s, athlete, today);
    s.startIllness(athlete, today, systemic: true);
    await tester.pumpWidget(phoneApp(CoachHome(store: s)));
    await tester.pumpAndSettle();

    final notice = find.byKey(const ValueKey('ill-appointment-volkslauf'));
    expect(notice, findsOneWidget);
    expect(find.text(IllnessReturn.appointmentTitle), findsOneWidget);
    expect(
      find.textContaining('bei Fieber kein Wettkampf', findRichText: true),
      findsOneWidget,
    );
    // Nichts wird von selbst abgesagt.
    expect(s.goals.goalsOf(athlete).map((g) => g.id), contains('volkslauf'));

    final cancel = find.byKey(const ValueKey('ill-cancel-volkslauf'));
    await tester.ensureVisible(cancel);
    await tester.pumpAndSettle();
    await Scrollable.ensureVisible(tester.element(cancel), alignment: .5);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('ill-cancel-volkslauf')));
    await tester.pumpAndSettle();
    expect(
      s.goals.goalsOf(athlete).map((g) => g.id),
      isNot(contains('volkslauf')),
    );
    expect(notice, findsNothing);

    await tester.tap(find.text('Rückgängig'));
    await tester.pumpAndSettle();
    expect(s.goals.goalsOf(athlete).map((g) => g.id), contains('volkslauf'));
    expect(notice, findsOneWidget);
  });

  testWidgets('Feste Einheit: nur markiert, wenn die Krankheit sie trifft', (
    tester,
  ) async {
    final s = seededStore();
    addTearDown(s.db.dispose);
    final athlete = s.athletes.first.id;
    final service = CoachPlanService(
      repository: s.plans,
      organizationId: organization,
      userId: owner,
    );
    final w = service.planBlueprint(
      athleteId: athlete,
      day: today,
      sport: TrainingModality.running.sportKey,
      blueprint: [
        for (final t in workoutCatalogue)
          if (t.modalities.contains(TrainingModality.running))
            ?t.build(90, TrainingModality.running),
      ].where((b) => b.duration.inMinutes > 45).first,
    );
    // Verkühlt, nur oberhalb des Halses: über 45 min ist zu lang.
    final minutes = w.durationSeconds ~/ 60;
    s.startIllness(athlete, today, systemic: false);
    final list = illnessAppointments(s, athlete, today);
    expect(list.map((a) => a.id), [w.id]);
    expect(list.single.reason, contains('$minutes min'));
    // Ohne Krankheit nichts.
    s.restoreIllnesses(athlete, const []);
    expect(illnessAppointments(s, athlete, today), isEmpty);

    // Absagen lässt die Einheit aus, Rückgängig plant sie wieder.
    s.startIllness(athlete, today, systemic: true);
    var changed = 0;
    await tester.pumpWidget(
      phoneApp(
        Scaffold(
          body: StatefulBuilder(
            builder: (context, set) => IllnessAppointmentNotice(
              store: s,
              athlete: athlete,
              day: today,
              onChanged: () => set(() => changed++),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Absagen'), findsOneWidget);
    await tester.tap(find.byKey(ValueKey('ill-cancel-${w.id}')));
    await tester.pumpAndSettle();
    bool open() => s.plans
        .planOf(athlete, from: today, to: today)
        .workouts
        .any((x) => x.isOpen && x.goal == w.goal);
    expect(open(), isFalse);
    expect(find.text('Absagen'), findsNothing);
    await tester.tap(find.text('Rückgängig'));
    await tester.pumpAndSettle();
    expect(open(), isTrue);
    expect(find.text('Absagen'), findsOneWidget);
    expect(changed, 2);
  });
}
