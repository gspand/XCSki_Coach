import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/app/canonical_today.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_ski_coach/coach_store.dart' show organization;
import 'package:xc_coach/intelligence/planning/planning_models.dart'
    show SessionTime, TrainingModality, WeekdayAvailability, WeeklyAvailability;
import 'package:xc_ski_coach/main.dart';
import 'package:xc_ski_coach/training_week_page.dart';

import 'layout/phone_fit.dart';

void main() {
  testWidgets(
    'Trainingswoche: own volume, the limit that applies, switch it off, edit a day',
    (tester) async {
      tester.view.physicalSize = const Size(800, 3200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final s = seededStore();
      addTearDown(s.db.dispose);
      final id = s.athletes.first.id;
      final monday = CalendarDay.ofLocal(DateTime.now()).weekStart;
      // Two hours every day: the ramp, not the time, limits the 10 h.
      s.goals.saveAvailability(
        WeeklyAvailability([
          for (var d = 1; d <= 7; d++)
            WeekdayAvailability(
              weekday: d,
              minutes: 120,
              modalities: const {
                TrainingModality.skiSkating,
                TrainingModality.running,
              },
              longDay: d == 7,
            ),
        ]),
        organizationId: organization,
        athleteId: id,
        nowUtcUs: 1,
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: xcTheme(),
          home: TrainingWeekPage(store: s, athlete: id),
        ),
      );
      await tester.pumpAndSettle();
      // XC-EINST-1: the hours and both limits are on the page at once; the
      // stepper shows the coach's value until the athlete changes it.
      expect(find.textContaining('Empfehlung des Coachs'), findsOneWidget);
      expect(find.byKey(const ValueKey('weekly-hours-minus')), findsOneWidget);
      expect(find.byKey(const ValueKey('volume-ramp')), findsOneWidget);
      expect(find.byKey(const ValueKey('volume-coach')), findsNothing);

      // Jan's case: 10 h set, the recent average is far below.
      s.setOwnWeeklyMinutes(id, 600);
      await tester.pumpWidget(
        MaterialApp(
          theme: xcTheme(),
          home: TrainingWeekPage(key: UniqueKey(), store: s, athlete: id),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('10 h'), findsWidgets);
      var w = s.today.weekVolume(id, monday);
      expect(w.budgetMinutes, 600);
      expect(w.binding, VolumeLimit.ramp);
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('week-volume-reason')))
            .data,
        contains('Steigerungsgrenze'),
      );

      // The athlete decides: without the limit the 10 h are the week –
      // as far as the available time reaches.
      await tester.tap(find.byKey(const ValueKey('volume-ramp')));
      await tester.pumpAndSettle();
      w = s.today.weekVolume(id, monday);
      expect(s.rules.rulesOf(id).volume.autoRampUp, isFalse);
      expect(w.rampCapMinutes, isNull);
      expect(w.prescribedMinutes, 600);
      expect(w.plannedMinutes, 600);

      // Monday: 3 h instead of 1 h raises the available time.
      final before = w.availableMinutes;
      await tester.tap(find.byKey(const ValueKey('availability-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('day-minutes-180')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('day-save')));
      await tester.pumpAndSettle();
      final monday1 = s.goals.availabilityOf(id)!.weekday(1);
      expect(monday1.minutes, 180);

      // XC-DOPPEL-1: a second window, 30 min early and fasted, is stored.
      await tester.tap(find.byKey(const ValueKey('availability-1')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const ValueKey('day-second-30')));
      await tester.tap(find.byKey(const ValueKey('day-second-30')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey('day-second-time-morning')),
      );
      await tester.tap(find.byKey(const ValueKey('day-second-time-morning')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey('day-second-fasted')),
      );
      await tester.tap(find.byKey(const ValueKey('day-second-fasted')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const ValueKey('day-save')));
      await tester.tap(find.byKey(const ValueKey('day-save')));
      await tester.pumpAndSettle();
      final second = s.goals.availabilityOf(id)!.weekday(1);
      expect(second.minutes, 180);
      expect(second.secondMinutes, 30);
      expect(second.secondTime, SessionTime.morning);
      expect(second.secondFasted, isTrue);
      expect(find.textContaining('+ 30 min früh, nüchtern'), findsOneWidget);
      w = s.today.weekVolume(id, monday);
      expect(w.availableMinutes, greaterThan(before ?? 0));

      // The stepper lowers the own volume in half hours.
      await tester.tap(find.byKey(const ValueKey('weekly-hours-minus')));
      await tester.pumpAndSettle();
      expect(s.ownWeeklyMinutes(id), 570);

      // Back to the coach: one tap, the own value is gone.
      await tester.tap(find.byKey(const ValueKey('volume-coach')));
      await tester.pumpAndSettle();
      expect(s.ownWeeklyMinutes(id), isNull);
      expect(find.byKey(const ValueKey('volume-coach')), findsNothing);
      expect(s.today.weekVolume(id, monday).budgetMinutes, isNot(600));

      // And own again: + starts from the recommendation.
      final coach = coachWeeklyMinutes(s, id, s.today.weekVolume(id, monday));
      await tester.tap(find.byKey(const ValueKey('weekly-hours-plus')));
      await tester.pumpAndSettle();
      expect(s.ownWeeklyMinutes(id), ((coach + 30) / 30).round() * 30);
      expect(find.byKey(const ValueKey('volume-coach')), findsOneWidget);
    },
  );
}
