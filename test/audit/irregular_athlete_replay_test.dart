// XC-HART-2: a Jan-like athlete day by day – irregular training (often one
// to three days a week, weekend long rides, gaps of a few days, rare own
// hard days), who mostly ignores the coach's hard sessions. Counts where
// every prescribed hard session of a build week goes, so the replay with
// real data can be read: what the athlete causes, what the planner does.
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/platform.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_ski_coach/coach_store.dart';

const athlete = 'own-athlete';

void main() {
  for (final follow in [false, true]) {
    test('unregelmäßiger Athlet · ${follow ? 'folgt' : 'eigener Kopf'}', () {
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
      s.setOwnWeeklyMinutes(athlete, 600);
      final rnd = math.Random(7);
      var n = 0;
      void session(CalendarDay d, int minutes, {bool hard = false}) {
        n++;
        final us = DateTime(
          d.year,
          d.month,
          d.day,
          17,
        ).toUtc().microsecondsSinceEpoch;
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
              averageHeartRateBpm: hard ? 165 : 132,
              timeInHrZonesSeconds: hard
                  ? {'z2': minutes * 40, 'z4': 1200}
                  : {'z1': minutes * 30, 'z2': minutes * 30},
            ),
          ),
          nowUtcUs: us,
        );
      }

      // Jan-like own training: weekdays 35 %, weekend 60 % (long), 4 %
      // own hard days, now and then a gap of 4–9 days.
      var gap = 0;
      bool trains(CalendarDay d) {
        if (gap > 0) {
          gap--;
          return false;
        }
        if (rnd.nextDouble() < .04) gap = 4 + rnd.nextInt(6);
        final weekend = DateTime(d.year, d.month, d.day).weekday >= 6;
        return rnd.nextDouble() < (weekend ? .6 : .35);
      }

      void own(CalendarDay d) {
        if (!trains(d)) return;
        final weekend = DateTime(d.year, d.month, d.day).weekday >= 6;
        session(
          d,
          weekend ? 120 + rnd.nextInt(90) : 45 + rnd.nextInt(45),
          hard: rnd.nextDouble() < .1,
        );
      }

      for (var k = 120; k > 0; k--) {
        own(from.addDays(-k));
      }
      final rows = <String>[];
      final loss = <String, int>{};
      var prescribed = 0, proposedTotal = 0;
      final dist = <int, int>{};
      for (var w = 0; w < 26; w++) {
        final monday = from.addDays(7 * w);
        final v = s.today.weekVolume(
          athlete,
          monday,
          now: DateTime(monday.year, monday.month, monday.day, 7, 30),
        );
        var proposed = 0;
        final reasons = <String>[];
        var recovery = 0;
        for (var k = 0; k < 7; k++) {
          final d = monday.addDays(k);
          final morning = DateTime(d.year, d.month, d.day, 7, 30);
          s.today.invalidate(athlete);
          final c = s.today.week(athlete, now: morning, days: 1).first;
          final t = s.today.hardTrace(athlete, now: morning);
          if (t != null && t.missing > 0) reasons.add(t.reason ?? '?');
          if (c.isIntense) proposed++;
          if ((c.slot?.kind.isHard ?? false) && !c.isIntense) recovery++;
          if (follow) {
            if (c.minutes > 0) session(d, c.minutes, hard: c.isIntense);
          } else {
            own(d);
          }
        }
        rows.add(
          '${monday.key} ${v.label} ${v.prescribedMinutes} min '
          'Vorgabe ${v.hardSessions} hart, vorgeschlagen $proposed'
          '${reasons.isEmpty ? '' : ' · ${reasons.toSet().join(', ')}'}'
          '${recovery > 0 ? ' · $recovery locker geworden' : ''}',
        );
        // An entry week (no hard prescribed) never gets a hard session.
        if (v.hardSessions == 0) {
          expect(proposed, 0, reason: rows.join('\n'));
        }
        if (v.label != 'Aufbauwoche') continue;
        prescribed += v.hardSessions;
        proposedTotal += math.min(proposed, v.hardSessions);
        dist[proposed] = (dist[proposed] ?? 0) + 1;
        final missing = v.hardSessions - proposed;
        if (missing > 0) {
          final key = reasons.isEmpty
              ? (recovery > 0 ? 'locker geworden' : 'auf späteren Tag')
              : reasons.first;
          loss[key] = (loss[key] ?? 0) + missing;
        }
      }
      // ignore: avoid_print
      print(
        '${follow ? 'folgt' : 'eigener Kopf'}: Aufbau vorgesehen $prescribed, '
        'vorgeschlagen $proposedTotal, verloren $loss, Verteilung $dist\n'
        '${rows.join('\n')}',
      );
      if (follow) {
        // Who follows the plan gets the build weeks' hard sessions.
        expect(proposedTotal, greaterThanOrEqualTo(prescribed - 2));
      }
    });
  }
}
