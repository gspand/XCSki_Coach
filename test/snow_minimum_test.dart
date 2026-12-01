// XC-SKI-MIN · Mindestdauer auf Schnee je Athlet (1.12.2026).
//
// Die 90 min auf Schnee kamen aus einer langen Anfahrt und galten für
// alle: Wer die Loipe in der Nähe hat und unter der Woche 60 min Zeit,
// bekam nie Ski. Jetzt liest der Coach die Mindestdauer aus den Skitagen
// (sonst 60 min), und der Athlet stellt sie selbst ein.
//
// Synthetische Athleten, keine echten Werte.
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
final _now = DateTime(2026, 12, 1, 7);
final _today = CalendarDay.ofLocal(_now);

CoachStore _athlete({int skiMinutes = 0}) {
  final s = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
  s.goals.saveGoal(
    TrainingGoal(
      name: 'Volkslauf',
      day: const CalendarDay(2027, 1, 30),
      modality: TrainingModality.skiSkating,
      distanceKm: 25,
      targetSeconds: 6000,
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
          minutes: wd >= 6 ? 150 : 60,
          modalities: const {
            TrainingModality.skiSkating,
            TrainingModality.running,
          },
          longDay: wd == 7,
        ),
    ]),
    organizationId: organization,
    athleteId: _a,
    nowUtcUs: 1,
  );
  var n = 0;
  for (var d = 2; d <= 60; d += 2) {
    final ski = skiMinutes > 0 && d % 6 == 0;
    final start = DateTime(
      _today.year,
      _today.month,
      _today.day,
      9,
    ).subtract(Duration(days: d));
    final min = ski ? skiMinutes : 50;
    s.storage.saveNormalizedSession(
      NormalizedSession(
        id: 'h${n++}',
        athleteId: _a,
        source: NormalizedSessionSource.manual,
        sourceId: 'h$n',
        startedAtUtcUs: start.toUtc().microsecondsSinceEpoch,
        durationSeconds: min * 60,
        movingTimeSeconds: min * 60,
        modality: ski ? XcModality.skiSkating : XcModality.running,
        isIndoor: false,
        title: 'h$n',
        distanceMetres: 8000,
        internalMetrics: const SessionInternalMetrics(averageHeartRateBpm: 135),
      ),
      nowUtcUs: 1,
    );
  }
  s.setOwnWeeklyMinutes(_a, 420);
  s.rules.save(
    _a,
    s.rules.rulesOf(_a).withVolume(const VolumeSettings(autoRampUp: false)),
    nowUtcUs: 2,
  );
  s.today.invalidate(_a);
  return s;
}

/// Ski days [days] before today, [minutes] long, from [source].
void _ski(
  CoachStore s,
  List<int> days,
  int minutes, {
  NormalizedSessionSource source = NormalizedSessionSource.manual,
}) {
  for (final d in days) {
    final start = DateTime(
      _today.year,
      _today.month,
      _today.day,
      10,
    ).subtract(Duration(days: d));
    s.storage.saveNormalizedSession(
      NormalizedSession(
        id: 'ski-${source.name}-$d',
        athleteId: _a,
        source: source,
        sourceId: 'ski-${source.name}-$d',
        startedAtUtcUs: start.toUtc().microsecondsSinceEpoch,
        durationSeconds: minutes * 60,
        movingTimeSeconds: minutes * 60,
        modality: XcModality.skiSkating,
        isIndoor: false,
        title: 'Skating',
        distanceMetres: 15000,
        internalMetrics: const SessionInternalMetrics(averageHeartRateBpm: 135),
      ),
      nowUtcUs: 1,
    );
  }
  s.today.invalidate(_a);
}

bool _onSnow(XcModality? m) =>
    m == XcModality.skiSkating || m == XcModality.skiClassic;

void main() {
  test('ohne Skihistorie: Empfehlung 60 min, Ski an kurzen Wochentagen', () {
    final s = _athlete();
    addTearDown(s.db.dispose);
    expect(s.today.snowMinimumRecommendation(_a).minutes, 60);
    final plan = s.today.week(_a, now: _now, days: 14);
    final weekdaySki = plan.where(
      (d) =>
          DateTime(d.day.year, d.day.month, d.day.day).weekday <= 5 &&
          d.mainMinutes > 0 &&
          _onSnow(d.prescription?.modality),
    );
    expect(
      weekdaySki,
      isNotEmpty,
      reason: [
        for (final d in plan)
          '${d.day.key} ${d.mainMinutes} ${d.prescription?.modality.name}',
      ].join('\n'),
    );
    for (final d in plan) {
      if (d.mainMinutes > 0 && _onSnow(d.prescription?.modality)) {
        expect(d.mainMinutes, greaterThanOrEqualTo(60));
      }
    }
  });

  test('lange Skitage in der Historie: Empfehlung 90 min', () {
    final s = _athlete(skiMinutes: 120);
    addTearDown(s.db.dispose);
    expect(s.today.snowMinimumRecommendation(_a).minutes, 90);
    expect(s.today.snowMinimumOf(_a), 90);
  });

  test('eigener Wert gilt: 90 min, dann kein Ski an 60-min-Tagen', () {
    final s = _athlete();
    addTearDown(s.db.dispose);
    s.setSnowMinutes(_a, 90);
    expect(s.today.snowMinimumOf(_a), 90);
    final plan = s.today.week(_a, now: _now, days: 14);
    for (final d in plan) {
      if (d.mainMinutes > 0 && _onSnow(d.prescription?.modality)) {
        expect(
          d.mainMinutes,
          greaterThanOrEqualTo(90),
          reason: '${d.day.key} ${d.title}',
        );
      }
    }
    s.setSnowMinutes(_a, null);
    expect(s.today.snowMinimumOf(_a), 60);
  });
  test('Empfehlung: die Hälfte der Skitage lang → 90 min, weniger → 60', () {
    final half = _athlete();
    addTearDown(half.db.dispose);
    _ski(half, [101, 103, 105, 107, 109], 100);
    _ski(half, [111, 113, 115, 117, 119], 60);
    expect(half.today.snowMinimumRecommendation(_a).minutes, 90);

    final few = _athlete();
    addTearDown(few.db.dispose);
    _ski(few, [101, 103, 105, 107], 100);
    _ski(few, [111, 113, 115, 117, 119, 121], 60);
    expect(few.today.snowMinimumRecommendation(_a).minutes, 60);
    // The same long days once more from Garmin count once.
    _ski(
      few,
      [101, 103, 105, 107],
      100,
      source: NormalizedSessionSource.garmin,
    );
    expect(few.today.snowMinimumRecommendation(_a).minutes, 60);
  });
}
