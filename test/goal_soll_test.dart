// XC-SOLL-1: the goal sets the weekly volume (Soll), the budget is the
// ceiling, the current volume the floor.
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/platform.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_coach/intelligence/personal_rules/weekly_volume_plan.dart';
import 'package:xc_coach/intelligence/training_need/personal_performance_calibration.dart';
import 'package:xc_ski_coach/coach_store.dart';
import 'package:xc_ski_coach/goal_forecast.dart';

const athlete = 'own-athlete';

void main() {
  final now = DateTime.now();
  final today = CalendarDay.ofLocal(now);
  late CoachStore s;
  var n = 0;
  void session(
    DateTime start, {
    required int seconds,
    int? moving,
    double? km,
    double? hr,
  }) {
    n++;
    s.storage.saveNormalizedSession(
      NormalizedSession(
        id: 's$n',
        athleteId: athlete,
        source: NormalizedSessionSource.manual,
        sourceId: 's$n',
        startedAtUtcUs: start.toUtc().microsecondsSinceEpoch,
        durationSeconds: seconds,
        movingTimeSeconds: moving ?? seconds,
        modality: km == null ? XcModality.running : XcModality.skiSkating,
        isIndoor: false,
        title: 'E $n',
        distanceMetres: km == null ? null : km * 1000,
        internalMetrics: SessionInternalMetrics(averageHeartRateBpm: hr),
      ),
      nowUtcUs: 1,
    );
  }

  void goal(int? targetSeconds) => s.goals.saveGoal(
    TrainingGoal(
      name: 'Rennen',
      day: today.addDays(84),
      modality: TrainingModality.skiSkating,
      distanceKm: 50,
      targetSeconds: targetSeconds,
    ),
    id: 'g',
    organizationId: organization,
    athleteId: athlete,
    nowUtcUs: 1,
  );

  setUp(() {
    s = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
    s.platform.recordAttribute(
      id: 'hf',
      athleteId: athlete,
      attribute: AthleteAttribute.maxHeartRateBpm,
      value: 196,
      unit: 'bpm',
      effectiveFromUtcUs: 0,
      recordedAtUtcUs: 1,
    );
    s.setOwnWeeklyMinutes(athlete, 600);
    // 12 weeks at 4 h (four 60-minute runs a week) and one race-like ski
    // effort: 32.4 km in 1:37:17 at 88 % HFmax, three weeks ago.
    for (var d = 1; d <= 84; d++) {
      if (d % 7 < 4) {
        session(now.subtract(Duration(days: d)), seconds: 3600);
      }
    }
    session(
      now.subtract(const Duration(days: 21)),
      seconds: 5837,
      km: 32.4,
      hr: 172,
    );
  });
  tearDown(() => s.db.dispose());

  int? budget() => s.today.weeklyBudgetOf?.call(athlete);

  test('no target time: the own budget alone', () {
    goal(null);
    expect(s.goalWeeklyMinutes(athlete), isNull);
    expect(budget(), 600);
    expect(s.weeklyVolume(athlete).label, isNull);
  });

  test(
    'ambitious target: the volume the forecast needs, without own volume',
    () {
      // Today's form carried over to 50 km is about 2:40 h; 2:25 needs more
      // hours, but fewer than 10.
      goal(8700);
      final soll = s.goalWeeklyMinutes(athlete)!;
      expect(soll.currentHours, closeTo(4.1, .2));
      expect(soll.requiredHours, greaterThan(soll.currentHours));
      expect(soll.minutes, (soll.requiredHours * 60).round());
      // XC-UMFANG-4: a volume the athlete set wins, also above the Soll.
      expect(budget(), 600);
      expect(s.weeklyVolume(athlete).label, isNull);
      s.setOwnWeeklyMinutes(athlete, null);
      expect(budget(), soll.minutes);
      expect(
        s.weeklyVolume(athlete).label,
        contains('Soll für deine Zielzeit'),
      );
    },
  );

  test('easy target: hold the current volume, do not cut it', () {
    goal(14400);
    final soll = s.goalWeeklyMinutes(athlete)!;
    expect(soll.requiredHours, lessThan(soll.currentHours));
    expect(soll.minutes, (soll.currentHours * 60).round());
  });

  // XC-SOLL-2: out of reach the goal still steers – with the time the week
  // offers – and says the realistic time.
  test('out of reach even with 20 h: the best the week offers', () {
    goal(3600);
    final soll = s.goalWeeklyMinutes(athlete)!;
    expect(soll.outOfReach, isTrue);
    expect(soll.forecastSeconds, greaterThan(3600));
    expect(
      soll.minutes,
      greaterThanOrEqualTo((soll.currentHours * 60).round()),
    );
    // A volume the athlete set still wins.
    expect(budget(), 600);
    s.setOwnWeeklyMinutes(athlete, null);
    // Without an own volume the Soll is what the week offers: the standard
    // week, Mo–Fr 60 min and Sa/So 120 min (XC-GATE-4; it counted 0 min).
    final free = s.goalWeeklyMinutes(athlete)!;
    expect(free.minutes, 540);
    expect(budget(), free.minutes);
    expect(s.weeklyVolume(athlete).label, contains('außer Reichweite'));
    expect(s.weeklyVolume(athlete).label, contains('realistisch'));
  });

  test('the Ist is moving time: a watch left running does not count', () {
    // Replay 29.11.2026: a Garmin ride of 25.10. with 280 h elapsed, 0 moving
    // and 0 km put Jan's Ist at 26 h/week (planner: about 3 h); above 20 h no
    // volume reaches any target, so the Soll fell away.
    session(
      now.subtract(const Duration(days: 30)),
      seconds: 16820 * 60,
      moving: 0,
    );
    session(
      now.subtract(const Duration(days: 31)),
      seconds: 145 * 60,
      moving: 77 * 60,
    );
    goal(8700);
    final soll = s.goalWeeklyMinutes(athlete)!;
    expect(soll.currentHours, closeTo(4.2, .2));
    expect(soll.requiredHours, greaterThan(soll.currentHours));
  });

  test('the forecast trains like the plan: budget and Steigerungsgrenze', () {
    // Jan, 29.11.2026: 10 h from tomorrow, but the forecast kept a fixed
    // +10 %/week and the available time instead of the budget.
    goal(8520);
    GoalOutlook o() => goalOutlookSource(s, athlete)(
      s.goals.goalsOf(athlete).single,
      s.goals.availabilityOf(athlete) ?? WeeklyAvailability.fallback,
      8520,
    )!;
    final ramped = o();
    expect(ramped.plannedWeeklyHours, lessThanOrEqualTo(10));
    s.rules.save(
      athlete,
      s.rules
          .rulesOf(athlete)
          .withVolume(const VolumeSettings(autoRampUp: false)),
      nowUtcUs: 2,
    );
    final full = o();
    expect(full.effectiveWeeklyHours, greaterThan(ramped.effectiveWeeklyHours));
    expect(full.raceDay.seconds, lessThan(ramped.raceDay.seconds));
  });

  // XC-PROGNOSE-2 (real data 01.12.2026: 780 min set, 625–650 planned, the
  // forecast assumed 780): with an own volume the forecast trains what the
  // plan lays out.
  test('the forecast trains what the plan lays out, not the setting', () {
    goal(8520);
    s.setOwnWeeklyMinutes(athlete, 1200);
    final laidOut = plannedBuildWeekMinutes(s, athlete, now)!;
    final o = goalOutlookSource(s, athlete)(
      s.goals.goalsOf(athlete).single,
      s.goals.availabilityOf(athlete) ?? WeeklyAvailability.fallback,
      8520,
    )!;
    expect(laidOut, lessThan(1200));
    expect(o.plannedWeeklyHours * 60, closeTo(laidOut, 1));
  });
}
