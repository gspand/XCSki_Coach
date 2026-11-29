// XC-UMFANG-4: the athlete decides. A weekly volume set by the athlete with
// the Steigerungsgrenze switched off is the volume of the plan – longer
// sessions than the history shows included (Jan, 29.11.2026: 12 h set,
// 6:50 planned).
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/platform.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/personal_rules/weekly_volume_plan.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_ski_coach/coach_store.dart';

const _a = 'own-athlete';

void main() {
  final now = DateTime(2026, 11, 29, 20); // Sunday evening
  final today = CalendarDay.ofLocal(now);

  CoachStore store({required int weekday, required int weekend}) {
    final s = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
    s.goals.saveGoal(
      TrainingGoal(
        name: 'Steiralauf',
        day: const CalendarDay(2027, 1, 30),
        modality: TrainingModality.skiSkating,
        distanceKm: 50,
        targetSeconds: 8520,
      ),
      id: 'g',
      organizationId: organization,
      athleteId: _a,
      nowUtcUs: 1,
    );
    s.goals.saveAvailability(
      WeeklyAvailability([
        for (var wd = 1; wd <= 7; wd++)
          WeekdayAvailability(
            weekday: wd,
            minutes: wd >= 6 ? weekend : weekday,
            modalities: {
              TrainingModality.skiSkating,
              TrainingModality.running,
              TrainingModality.bikeOutdoor,
            },
            longDay: wd == 7,
          ),
      ]),
      organizationId: organization,
      athleteId: _a,
      nowUtcUs: 1,
    );
    // About 2.5 h a week of one-hour sessions, nothing longer than 60 min.
    var n = 0;
    for (var d = 1; d <= 84; d += 2) {
      if (d % 7 == 2 || d % 7 == 5) continue;
      n++;
      final start = DateTime(
        today.year,
        today.month,
        today.day,
        9,
      ).subtract(Duration(days: d));
      s.storage.saveNormalizedSession(
        NormalizedSession(
          id: 's$n',
          athleteId: _a,
          source: NormalizedSessionSource.manual,
          sourceId: 's$n',
          startedAtUtcUs: start.toUtc().microsecondsSinceEpoch,
          durationSeconds: 3600,
          movingTimeSeconds: 3600,
          modality: d % 3 == 0 ? XcModality.skiSkating : XcModality.running,
          isIndoor: false,
          title: 'E$n',
          distanceMetres: 10000,
          internalMetrics: const SessionInternalMetrics(
            averageHeartRateBpm: 135,
          ),
        ),
        nowUtcUs: 1,
      );
    }
    s.setOwnWeeklyMinutes(_a, 720);
    return s;
  }

  void rampOff(CoachStore s) {
    s.rules.save(
      _a,
      s.rules.rulesOf(_a).withVolume(const VolumeSettings(autoRampUp: false)),
      nowUtcUs: 2,
    );
    s.today.invalidate(_a);
  }

  int nextWeek(CoachStore s) => s.today
      .week(_a, now: now, days: 8)
      .skip(1)
      .fold(0, (sum, d) => sum + d.minutes);

  test('12 h set, Steigerungsgrenze off: the plan has 12 h', () {
    final s = store(weekday: 90, weekend: 240);
    addTearDown(s.db.dispose);
    final ramped = nextWeek(s);
    rampOff(s);
    final week = s.today.week(_a, now: now, days: 8).skip(1).toList();
    final total = week.fold(0, (sum, d) => sum + d.minutes);
    expect(
      total,
      inInclusiveRange(705, 735),
      reason: [
        for (final d in week) '${d.day.key} ${d.minutes} ${d.title}',
      ].join('\n'),
    );
    expect(total, greaterThan(ramped));
    // A long session above the history's 60–90 min, and the reason says so.
    final long = week.reduce((a, b) => a.minutes >= b.minutes ? a : b);
    expect(long.minutes, greaterThanOrEqualTo(180));
    expect(long.reason, contains('Steigerungsgrenze ausgeschaltet'));
    // Still a rest day and two hard sessions.
    expect(week.where((d) => d.minutes == 0), hasLength(1));
    expect(week.where((d) => d.isIntense).length, greaterThanOrEqualTo(1));
  });

  test('less time than the volume: the availability is the limit', () {
    final s = store(weekday: 60, weekend: 120);
    addTearDown(s.db.dispose);
    rampOff(s);
    final e = s.today.weekVolume(_a, today.addDays(1));
    expect(e.budgetMinutes, 720);
    expect(e.availableMinutes, 540);
    expect(nextWeek(s), lessThanOrEqualTo(540));
  });
}
