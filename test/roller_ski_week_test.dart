import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/platform.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/load/stimulus_models.dart';
import 'package:xc_coach/intelligence/personal_rules/personal_training_rules.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_ski_coach/coach_store.dart';

const _jan = 'own-athlete';

/// Sommer ohne Schnee: Rollski ist die spezifischste Form (Konzept,
/// Abschnitt 4). Der Coach plant sie, wenn sie verfügbar ist.
void main() {
  final now = DateTime(2026, 7, 6, 8);
  final today = CalendarDay.ofLocal(now);

  CoachStore summer({required int raceInDays}) {
    final s = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
    s.goals.saveGoal(
      TrainingGoal(
        name: 'Steiralauf',
        day: today.addDays(raceInDays),
        modality: TrainingModality.skiSkating,
        distanceKm: 50,
        targetSeconds: 8100,
      ),
      id: 'goal',
      organizationId: organization,
      athleteId: _jan,
      nowUtcUs: now.microsecondsSinceEpoch,
    );
    s.rules.save(
      _jan,
      s.rules.rulesOf(_jan).withVolume(const VolumeSettings(autoRampUp: false)),
      nowUtcUs: now.microsecondsSinceEpoch,
    );
    s.goals.saveAvailability(
      WeeklyAvailability([
        for (var weekday = 1; weekday <= 7; weekday++)
          WeekdayAvailability(
            weekday: weekday,
            minutes: weekday >= 6 ? 180 : 90,
            modalities: const {
              TrainingModality.rollerSkiSkating,
              TrainingModality.rollerSkiClassic,
              TrainingModality.running,
              TrainingModality.bikeOutdoor,
            },
          ),
      ]),
      organizationId: organization,
      athleteId: _jan,
      nowUtcUs: now.microsecondsSinceEpoch,
    );
    // Vier Wochen Rollski-Historie mit einer langen Einheit pro Woche,
    // damit Belastbarkeit, lange Dosis und Trainingstage bekannt sind.
    for (var i = 1; i <= 28; i++) {
      if (i % 7 == 3 || i % 7 == 6) continue;
      final start = now.subtract(Duration(days: i)).copyWith(hour: 9);
      s.storage.saveNormalizedSession(
        NormalizedSession(
          id: 'roll$i',
          athleteId: _jan,
          source: NormalizedSessionSource.manual,
          sourceId: 'roll$i',
          startedAtUtcUs: start.toUtc().microsecondsSinceEpoch,
          durationSeconds: (i % 7 == 1 ? 130 : 70) * 60,
          movingTimeSeconds: (i % 7 == 1 ? 130 : 70) * 60,
          modality: XcModality.rollerSkiSkating,
          isIndoor: false,
          title: 'Rollski $i',
        ),
        nowUtcUs: now.microsecondsSinceEpoch,
      );
    }
    s.today.invalidate(_jan);
    return s;
  }

  test('ohne Schnee plant der Coach Rollski, auch lang und hart', () {
    final s = summer(raceInDays: 120);
    addTearDown(s.db.dispose);
    final week = s.today.week(_jan, now: now);
    final roller = [
      for (final d in week)
        if (d.prescription?.modality.isRollerSkiing ?? false) d,
    ];
    final log = [
      for (final d in week)
        '${d.day.key} ${d.minutes} ${d.prescription?.modality.key} ${d.title}',
    ].join('\n');
    printOnFailure(log);
    if (const bool.fromEnvironment('SHOW')) print(log);
    expect(roller.length, greaterThanOrEqualTo(3), reason: log);
    final longest = week.reduce((a, b) => b.minutes > a.minutes ? b : a);
    expect(longest.prescription!.modality.isRollerSkiing, isTrue, reason: log);
    expect(roller.where((d) => d.isIntense), isNotEmpty, reason: log);
    for (final d in roller) {
      expect(d.prescription!.structureDescription, contains('Helm'));
    }
    // Renntempo gehört in die letzten acht Wochen, nicht in die Grundlage.
    expect(
      week.where(
        (d) =>
            d.prescription?.intendedStimuli.first ==
                StimulusType.raceSpecific ??
            false,
      ),
      isEmpty,
      reason: log,
    );
  });

  test('in den letzten acht Wochen kommt Renntempo in der Renntechnik', () {
    final s = summer(raceInDays: 30);
    addTearDown(s.db.dispose);
    final days = s.today.week(_jan, now: now);
    final log = [
      for (final d in days)
        '${d.day.key} ${d.minutes} ${d.prescription?.modality.key} ${d.title}',
    ].join('\n');
    if (const bool.fromEnvironment('SHOW')) print(log);
    final race = [
      for (final d in days)
        if (d.prescription?.intendedStimuli.first == StimulusType.raceSpecific)
          d,
    ];
    expect(race, hasLength(1), reason: log);
    expect(race.single.isIntense, isTrue);
    expect(race.single.prescription!.modality.isRollerSkiing, isTrue);
    expect(
      race.single.prescription!.workIntensity.zoneLabel,
      contains('Renntempo'),
    );
  });
}
