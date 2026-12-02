// XC-HART-1: day by day, the way the athlete meets the coach – every
// morning a fresh plan. However the athlete answers (skips every hard
// session, or follows the plan), the coach proposes at most the week's
// hard sessions, spaced. Before, a skipped session came back the next
// morning: seven proposed hard days a week for an athlete who trains easy
// (real-data replay, 29.11.2026: 3.1 per week for 0.2–0.5 real ones).
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/platform.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_coach/intelligence/planning/week_composer.dart';
import 'package:xc_ski_coach/coach_store.dart';

const athlete = 'own-athlete';

void main() {
  for (final own in [180, 600, 900]) {
    for (final follow in [false, true]) {
      test(
        '${own} min/Woche · ${follow ? 'folgt dem Plan' : 'nur locker'}',
        () {
          final s = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
          addTearDown(s.db.dispose);
          const from = CalendarDay(2025, 9, 1);
          s.goals.saveAvailability(
            WeeklyAvailability([
              for (var wd = 1; wd <= 7; wd++)
                WeekdayAvailability(
                  weekday: wd,
                  minutes: wd >= 6 ? 240 : 90,
                  modalities: {
                    TrainingModality.running,
                    TrainingModality.bikeIndoor,
                    TrainingModality.bikeOutdoor,
                  },
                ),
            ]),
            organizationId: organization,
            athleteId: athlete,
            nowUtcUs: DateTime(2025, 6, 1).microsecondsSinceEpoch,
          );
          s.setOwnWeeklyMinutes(athlete, own);
          var n = 0;
          void session(CalendarDay d, int minutes, {bool hard = false}) {
            n++;
            final start = DateTime(d.year, d.month, d.day, 17);
            final us = start.toUtc().microsecondsSinceEpoch;
            s.storage.saveNormalizedSession(
              NormalizedSession(
                id: 'x$n',
                athleteId: athlete,
                source: NormalizedSessionSource.manual,
                sourceId: 'x$n',
                startedAtUtcUs: us,
                durationSeconds: minutes * 60,
                movingTimeSeconds: minutes * 60,
                modality: XcModality.running,
                isIndoor: false,
                title: 'E$n',
                distanceMetres: minutes * 160.0,
                internalMetrics: SessionInternalMetrics(
                  averageHeartRateBpm: hard ? 165 : 135,
                ),
              ),
              nowUtcUs: us,
            );
          }

          for (var k = 90; k > 0; k--) {
            if (k % 7 != 3 && k % 7 != 5) session(from.addDays(-k), 60);
          }
          final proposed = <CalendarDay>[];
          final released = <CalendarDay>{};
          final labels = <String>[];
          final log = <String>[];
          for (var i = 0; i < 8 * 7; i++) {
            final d = from.addDays(i);
            s.today.invalidate(athlete);
            final c = s.today
                .week(
                  athlete,
                  now: DateTime(d.year, d.month, d.day, 7, 30),
                  days: 1,
                )
                .first;
            if (i % 7 == 0) {
              labels.add(
                s.today
                    .weekVolume(
                      athlete,
                      d,
                      now: DateTime(d.year, d.month, d.day, 7, 30),
                    )
                    .label,
              );
            }
            log.add('${d.key} ${c.minutes} ${c.title}');
            if (c.isIntense) proposed.add(d);
            if (c.reason.startsWith(WeekComposer.releasedPrefix)) {
              released.add(d);
            }
            if (follow && c.minutes > 0) {
              session(d, c.minutes, hard: c.isIntense);
            } else if (!follow && i % 7 != 3 && i % 7 != 5) {
              session(d, 60);
            }
          }
          final text = log.join('\n');
          // At most the week's hard sessions: two, one under 4 h a week.
          final max = own < 240 ? 1 : 2;
          for (var w = 0; w < 8; w++) {
            final monday = from.addDays(7 * w);
            final inWeek = proposed
                .where(
                  (d) => !d.isBefore(monday) && d.isBefore(monday.addDays(7)),
                )
                .length;
            expect(inWeek, lessThanOrEqualTo(max), reason: text);
            // The lower bound: an athlete who follows the plan and is
            // healthy gets the week's hard sessions in every build week.
            if (follow && own >= 240 && labels[w] == 'Aufbauwoche') {
              expect(inWeek, max, reason: 'Woche ${w + 1}\n$text');
            }
          }
          // Spaced: two easy days between proposed hard days; one when
          // the day's readiness released it (XC-HRV-1/-2: here yesterday's
          // easy run at the usual pace and pulse).
          for (var k = 1; k < proposed.length; k++) {
            expect(
              proposed[k - 1].daysUntil(proposed[k]),
              greaterThanOrEqualTo(released.contains(proposed[k]) ? 2 : 3),
              reason: text,
            );
          }
          // And the athlete still gets intensity (a deload week has one;
          // under 4 h a week the entry weeks may have none).
          if (own >= 240) {
            expect(
              proposed.length,
              greaterThanOrEqualTo(8 * max - 4),
              reason: text,
            );
          }
        },
      );
    }
  }
}
