import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/app/week_review.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/platform.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_coach/intelligence/planning/week_composer.dart';
import 'package:xc_ski_coach/coach_store.dart';
import 'package:xc_ski_coach/week_review_card.dart';
import 'package:xc_ski_coach/main.dart';

const _jan = 'own-athlete';

WeekReview review({
  int planned = 400,
  int done = 400,
  int plannedHard = 2,
  int doneHard = 2,
  int plannedLong = 150,
  int doneLong = 150,
  List<SlotKind> hard = const [SlotKind.threshold, SlotKind.vo2max],
}) => WeekReview(
  weekStart: const CalendarDay(2026, 11, 23),
  plannedMinutes: planned,
  doneMinutes: done,
  plannedHard: plannedHard,
  doneHard: doneHard,
  plannedLongMinutes: plannedLong,
  doneLongMinutes: doneLong,
  plannedTrainingDays: 6,
  doneTrainingDays: 5,
  doneSkiSpecificMinutes: done ~/ 2,
  thisWeek: WeekPrescription(minutes: 420, hard: hard, label: 'Aufbauwoche'),
);

void main() {
  group('Folgen für diese Woche', () {
    test('Plan erfüllt', () {
      final c = review().consequences;
      expect(c.first, contains('100 % des Plans: im Rahmen'));
      expect(c, contains('Alle 2 harten Einheiten gemacht.'));
      expect(
        c.last,
        'Diese Woche: Aufbauwoche, Wochenbudget 420 min; Schwelle und VO₂max.',
      );
    });

    test('Umfang verfehlt, harte Einheit ausgelassen, lange zu kurz', () {
      final c = review(
        done: 250,
        doneHard: 1,
        doneLong: 90,
        hard: const [SlotKind.threshold, SlotKind.threshold],
      ).consequences;
      expect(c[0], startsWith('Umfang 63 % des Plans. Fehlende Minuten'));
      expect(c[1], startsWith('1 von 2 harten Einheiten.'));
      expect(c[2], contains('90 statt 150 min'));
      expect(c.last, contains('2 × Schwelle, weil die Schwellenarbeit fehlt'));
    });

    test('mehr als geplant und ohne Plan', () {
      expect(review(done: 500).consequences.first, contains('125 %'));
      final none = review(planned: 0, done: 0, plannedHard: 0, doneHard: 0);
      expect(none.hasData, isFalse);
      expect(none.volumeShare, isNull);
    });
  });

  group('aus dem Coach', () {
    // Mittwoch; die letzte Woche lief vom 16. bis 22. November.
    final now = DateTime(2026, 11, 25, 9);

    CoachStore store() {
      final s = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
      s.goals.saveGoal(
        TrainingGoal(
          name: 'Steiralauf',
          day: const CalendarDay(2027, 2, 14),
          modality: TrainingModality.skiSkating,
          distanceKm: 50,
          targetSeconds: 8100,
        ),
        id: 'goal',
        organizationId: organization,
        athleteId: _jan,
        nowUtcUs: now.microsecondsSinceEpoch,
      );
      // Sechs Wochen Training, je Woche Di, Do, Sa, So.
      for (var i = 1; i <= 42; i++) {
        final day = DateTime(2026, 11, 25).subtract(Duration(days: i));
        if (!{2, 4, 6, 7}.contains(day.weekday)) continue;
        final minutes = day.weekday == 7 ? 120 : 60;
        final start = day.add(const Duration(hours: 9));
        s.storage.saveNormalizedSession(
          NormalizedSession(
            id: 's$i',
            athleteId: _jan,
            source: NormalizedSessionSource.manual,
            sourceId: 's$i',
            startedAtUtcUs: start.toUtc().microsecondsSinceEpoch,
            durationSeconds: minutes * 60,
            movingTimeSeconds: minutes * 60,
            modality: day.weekday == 6
                ? XcModality.ercolinaDoublePoling
                : XcModality.running,
            isIndoor: false,
            title: 'Einheit $i',
          ),
          nowUtcUs: now.microsecondsSinceEpoch,
        );
      }
      return s;
    }

    test('Montagsplan gegen Aufzeichnung, ohne Entscheidung zu speichern', () {
      final s = store();
      addTearDown(s.db.dispose);
      final r = s.today.weekReview(_jan, now: now);
      expect(r.weekStart, const CalendarDay(2026, 11, 16));
      expect(r.doneMinutes, 60 + 60 + 60 + 120);
      expect(r.doneTrainingDays, 4);
      expect(r.doneLongMinutes, 120);
      expect(r.doneSkiSpecificMinutes, 60);
      expect(r.plannedMinutes, greaterThan(0));
      expect(r.plannedTrainingDays, inInclusiveRange(1, 7));
      expect(r.consequences.last, startsWith('Diese Woche: '));
      // Der nachgerechnete Montag landet nicht im Entscheidungsprotokoll.
      final monday = DateTime(2026, 11, 16);
      expect(
        s.db.raw.select(
          'SELECT 1 FROM coach_decision_record WHERE decided_at_utc_us >= ? '
          'AND decided_at_utc_us < ?',
          [
            monday.toUtc().microsecondsSinceEpoch,
            monday.add(const Duration(days: 7)).toUtc().microsecondsSinceEpoch,
          ],
        ),
        isEmpty,
      );
      // Der Montagsplan kennt nur, was bis Montagmorgen bekannt war:
      // dieselbe Rechnung nach weiterem Training ändert ihn nicht.
      s.storage.saveNormalizedSession(
        NormalizedSession(
          id: 'extra',
          athleteId: _jan,
          source: NormalizedSessionSource.manual,
          sourceId: 'extra',
          startedAtUtcUs: DateTime(
            2026,
            11,
            18,
            9,
          ).toUtc().microsecondsSinceEpoch,
          durationSeconds: 45 * 60,
          movingTimeSeconds: 45 * 60,
          modality: XcModality.running,
          isIndoor: false,
          title: 'Extra',
        ),
        nowUtcUs: now.microsecondsSinceEpoch,
      );
      s.today.invalidate(_jan);
      final again = s.today.weekReview(_jan, now: now);
      expect(again.plannedMinutes, r.plannedMinutes);
      expect(again.doneMinutes, r.doneMinutes + 45);
    });

    testWidgets('Karte zeigt geplant, gemacht und die Folgen', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: xcTheme(),
          home: Scaffold(
            body: SingleChildScrollView(
              child: WeekReviewCard(review: review(done: 250, doneHard: 1)),
            ),
          ),
        ),
      );
      expect(find.text('Letzte Woche'), findsOneWidget);
      expect(find.text('250 / 400 min'), findsOneWidget);
      expect(find.text('1 / 2'), findsOneWidget);
      expect(find.textContaining('1 von 2 harten Einheiten'), findsOneWidget);
      expect(find.textContaining('Diese Woche: Aufbauwoche'), findsOneWidget);
    });
  });
}
