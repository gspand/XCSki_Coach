// XC-DOPPEL-1, XC-ERCOLINA-1, XC-WOCHE-11/12 with the app's whole chain:
// availability with a second time window, the week plan, the engine, the
// stored plan and the week's construction check (Jan, 29.11.2026: «keine
// Ercolina-Einheiten mehr», double days «nüchtern in der Früh oder 30 min in
// der Mittagspause», «Sa und So zwei 4-h-Einheiten, Mi und Do Pause»).
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/app/canonical_today.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/platform.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/personal_rules/weekly_volume_plan.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_coach/intelligence/workout_selection/objective_recovery.dart';
import 'package:xc_ski_coach/coach_store.dart';

const _a = 'own-athlete';

/// Jan's availability: Mo 60, Di 60, Mi 45, Do rest, Fr 120, Sa/So 240.
const _jan = [60, 60, 45, 0, 120, 240, 240];

void main() {
  final now = DateTime(2026, 11, 29, 20); // Sunday evening
  final today = CalendarDay.ofLocal(now);
  final monday = today.addDays(1);

  CoachStore store({
    int second = 0,
    SessionTime time = SessionTime.midday,
    bool fasted = false,
    int? own = 720,
  }) {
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
            minutes: _jan[wd - 1],
            restDay: _jan[wd - 1] == 0,
            secondMinutes: wd <= 5 ? second : 0,
            secondTime: time,
            secondFasted: fasted,
            modalities: {
              TrainingModality.skiSkating,
              TrainingModality.running,
              TrainingModality.bikeOutdoor,
              TrainingModality.ercolina,
            },
            longDay: wd == 7,
          ),
      ]),
      organizationId: organization,
      athleteId: _a,
      nowUtcUs: 1,
    );
    var n = 0;
    for (var d = 1; d <= 84; d += 2) {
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
          modality: switch (d % 3) {
            0 => XcModality.skiSkating,
            1 => XcModality.running,
            _ => XcModality.ercolinaDoublePoling,
          },
          isIndoor: d % 3 == 2,
          title: 'E$n',
          distanceMetres: 10000,
          internalMetrics: const SessionInternalMetrics(
            averageHeartRateBpm: 135,
          ),
        ),
        nowUtcUs: 1,
      );
    }
    if (own != null) s.setOwnWeeklyMinutes(_a, own);
    s.rules.save(
      _a,
      s.rules.rulesOf(_a).withVolume(const VolumeSettings(autoRampUp: false)),
      nowUtcUs: 2,
    );
    s.today.invalidate(_a);
    return s;
  }

  List<CoachDay> nextWeek(CoachStore s) => s.today
      .week(_a, now: now, days: 8)
      .where((d) => !d.day.isBefore(monday))
      .toList();

  String show(List<CoachDay> w) => [
    for (final d in w)
      '${d.day.key} ${d.mainMinutes} ${d.title}'
          '${d.second?.prescription == null ? '' : ' + ${d.second!.minutes} '
                    '${d.second!.prescription!.title} (${d.second!.time.label}'
                    '${d.second!.fasted ? ', nüchtern' : ''})'}',
  ].join('\n');

  test("Jan's 12 h: no two very long days in a row, the shape explained", () {
    final s = store();
    addTearDown(s.db.dispose);
    final week = nextWeek(s);
    final mains = [for (final d in week) d.mainMinutes];
    for (var i = 1; i < mains.length; i++) {
      expect(
        mains[i] >= 150 && mains[i - 1] >= 150,
        isFalse,
        reason: show(week),
      );
    }
    // One rest day: the fixed Thursday.
    expect(week.where((d) => d.minutes == 0), hasLength(1), reason: show(week));
    final q = s.today
        .planQuality(_a, now: now)
        .firstWhere((w) => w.monday == monday)
        .quality;
    expect(q.plannerFaults, isEmpty, reason: '${q.violations}');
    expect(q.lever, isNotNull);
    expect(q.lever, contains('Doppeltag'));
  });

  test('Ercolina comes back: at least once in the week', () {
    final s = store(own: null);
    addTearDown(s.db.dispose);
    final week = nextWeek(s);
    final ercolina = week.where(
      (d) =>
          d.prescription?.modality == XcModality.ercolinaDoublePoling ||
          d.second?.prescription?.modality == XcModality.ercolinaDoublePoling,
    );
    expect(ercolina, isNotEmpty, reason: show(week));
  });

  test('a 30-min lunch window: easy second sessions counted in the week', () {
    final s = store(second: 30);
    addTearDown(s.db.dispose);
    final week = nextWeek(s);
    final doubles = week.where((d) => d.second?.prescription != null).toList();
    expect(doubles, isNotEmpty, reason: show(week));
    for (final d in doubles) {
      final p = d.second!.prescription!;
      expect(p.totalDurationMinutes, lessThanOrEqualTo(30), reason: show(week));
      expect(d.isIntense, isFalse, reason: 'only on easy days\n${show(week)}');
      expect(d.second!.time, SessionTime.midday);
      expect(d.second!.fasted, isFalse);
      expect(d.minutes, d.mainMinutes + d.second!.minutes);
    }
    final total = week.fold(0, (a, d) => a + d.minutes);
    expect(total, lessThanOrEqualTo(735), reason: show(week));
    // The stored plan keeps the second session.
    final plan = s.plan.days(_a, now: now);
    final stored = plan.where((d) => d.second != null).toList();
    expect(stored, isNotEmpty);
    expect(stored.first.second!.description, isNotNull);
    expect(stored.first.minutes, greaterThan(stored.first.mainMinutes));
  });

  test('fasted only in the morning', () {
    final morning = store(second: 45, time: SessionTime.morning, fasted: true);
    addTearDown(morning.db.dispose);
    final early = nextWeek(
      morning,
    ).where((d) => d.second?.prescription != null).toList();
    expect(early, isNotEmpty);
    expect(early.every((d) => d.second!.fasted), isTrue, reason: show(early));
    final plan = morning.plan.days(_a, now: now);
    final fastedDay = plan.firstWhere((d) => d.second?.fasted ?? false);
    expect(fastedDay.second!.description!.place, contains('Nüchtern'));

    final lunch = store(second: 45, fasted: true);
    addTearDown(lunch.db.dispose);
    expect(
      nextWeek(lunch).any((d) => d.second?.fasted ?? false),
      isFalse,
      reason: 'a lunch session is never fasted',
    );
  });

  test('strained recovery values drop the second session', () {
    expect(SecondSession.recoveryAllows(null), isTrue);
    expect(
      SecondSession.recoveryAllows(ObjectiveRecoveryStatus.normal),
      isTrue,
    );
    expect(
      SecondSession.recoveryAllows(ObjectiveRecoveryStatus.strained),
      isFalse,
    );
    expect(
      SecondSession.recoveryAllows(ObjectiveRecoveryStatus.severe),
      isFalse,
    );
  });
}
