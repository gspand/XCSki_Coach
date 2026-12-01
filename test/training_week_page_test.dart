import 'package:clock/clock.dart';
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

/// The week's limits depend on the weekday (days already behind, the
/// history before Monday): the test runs on a fixed Tuesday.
final _tuesday = Clock.fixed(DateTime(2026, 12, 1, 10));

void main() {
  testWidgets(
    'Trainingswoche: own volume, the limit that applies, switch it off, edit a day',
    (tester) => withClock(_tuesday, () async {
      tester.view.physicalSize = const Size(800, 3200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final s = seededStore();
      addTearDown(s.db.dispose);
      final id = s.athletes.first.id;
      final monday = CalendarDay.ofLocal(clock.now()).weekStart;
      // Three hours every day: the time does not limit the 15 h.
      s.goals.saveAvailability(
        WeeklyAvailability([
          for (var d = 1; d <= 7; d++)
            WeekdayAvailability(
              weekday: d,
              minutes: 180,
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

      // Jan's case: 15 h set, far above the recent average.
      s.setOwnWeeklyMinutes(id, 900);
      await tester.pumpWidget(
        MaterialApp(
          theme: xcTheme(),
          home: TrainingWeekPage(key: UniqueKey(), store: s, athlete: id),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('15 h'), findsWidgets);
      var w = s.today.weekVolume(id, monday);
      expect(w.budgetMinutes, 900);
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
      expect(w.prescribedMinutes, 900);

      // Monday: 4 h instead of 3 h raises the available time.
      final before = w.availableMinutes;
      await tester.tap(find.byKey(const ValueKey('availability-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('day-minutes-240')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('day-save')));
      await tester.pumpAndSettle();
      final monday1 = s.goals.availabilityOf(id)!.weekday(1);
      expect(monday1.minutes, 240);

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
      expect(second.minutes, 240);
      expect(second.secondMinutes, 30);
      expect(second.secondTime, SessionTime.morning);
      expect(second.secondFasted, isTrue);
      expect(find.textContaining('+ 30 min früh, nüchtern'), findsOneWidget);
      w = s.today.weekVolume(id, monday);
      expect(w.availableMinutes, greaterThan(before ?? 0));

      // The stepper lowers the own volume in half hours.
      await tester.tap(find.byKey(const ValueKey('weekly-hours-minus')));
      await tester.pumpAndSettle();
      expect(s.ownWeeklyMinutes(id), 870);

      // Back to the coach: one tap, the own value is gone.
      await tester.tap(find.byKey(const ValueKey('volume-coach')));
      await tester.pumpAndSettle();
      expect(s.ownWeeklyMinutes(id), isNull);
      expect(find.byKey(const ValueKey('volume-coach')), findsNothing);
      expect(s.today.weekVolume(id, monday).budgetMinutes, isNot(870));

      // And own again: + starts from the recommendation.
      final coach = coachWeeklyMinutes(s, id, s.today.weekVolume(id, monday));
      await tester.tap(find.byKey(const ValueKey('weekly-hours-plus')));
      await tester.pumpAndSettle();
      expect(s.ownWeeklyMinutes(id), ((coach + 30) / 30).round() * 30);
      expect(find.byKey(const ValueKey('volume-coach')), findsOneWidget);
    }),
  );
  testWidgets(
    'XC-FOLGE-1: + über die Steigerungsgrenze fragt einmal, wie der Plan '
    'dorthin kommt',
    (tester) => withClock(_tuesday, () async {
      tester.view.physicalSize = const Size(800, 3200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final s = seededStore();
      addTearDown(s.db.dispose);
      final id = s.athletes.first.id;
      final monday = CalendarDay.ofLocal(clock.now()).weekStart;
      final cap = s.today.weekVolume(id, monday).rampCapMinutes!;
      // Just below the limit: the next + crosses it.
      s.setOwnWeeklyMinutes(id, (cap ~/ 30) * 30);
      Future<void> open() async {
        await tester.pumpWidget(
          MaterialApp(
            theme: xcTheme(),
            home: TrainingWeekPage(key: UniqueKey(), store: s, athlete: id),
          ),
        );
        await tester.pumpAndSettle();
      }

      await open();
      await tester.tap(find.byKey(const ValueKey('weekly-hours-plus')));
      await tester.pumpAndSettle();
      expect(find.text('Über der Steigerungsgrenze'), findsOneWidget);
      // Stepwise: the value is set, the limit stays on.
      await tester.tap(find.byKey(const ValueKey('volume-step')));
      await tester.pumpAndSettle();
      expect(s.ownWeeklyMinutes(id), greaterThan(cap));
      expect(s.rules.rulesOf(id).volume.autoRampUp, isTrue);

      // Back below, then «Ab dieser Woche»: the limit goes off, the week
      // carries the value.
      s.setOwnWeeklyMinutes(id, (cap ~/ 30) * 30);
      await open();
      await tester.tap(find.byKey(const ValueKey('weekly-hours-plus')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('volume-now')));
      await tester.pumpAndSettle();
      expect(s.rules.rulesOf(id).volume.autoRampUp, isFalse);
      final own = s.ownWeeklyMinutes(id)!;
      expect(own, greaterThan(cap));
      expect(s.today.weekVolume(id, monday).prescribedMinutes, own);
    }),
  );
}
