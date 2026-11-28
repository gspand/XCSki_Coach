import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_ski_coach/alternatives_sheet.dart';
import 'package:xc_ski_coach/coach_store.dart';
import 'package:xc_ski_coach/garmin_personal.dart';
import 'package:xc_ski_coach/performance_profile.dart';
import 'package:xc_ski_coach/race_estimate.dart';
import 'package:xc_ski_coach/main.dart';

const _jan = 'own-athlete';

void main() {
  final now = DateTime(2026, 11, 27, 8);
  final day = CalendarDay.ofLocal(now);

  CoachStore store() {
    final s = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
    s.goals.saveGoal(
      TrainingGoal(
        name: 'Steiralauf',
        day: const CalendarDay(2027, 1, 30),
        modality: TrainingModality.skiSkating,
        distanceKm: 50,
        targetSeconds: 8400,
      ),
      id: 'goal',
      organizationId: organization,
      athleteId: _jan,
      nowUtcUs: now.microsecondsSinceEpoch,
    );
    return s;
  }

  void ercolina(
    CoachStore s,
    String id,
    DateTime start,
    int seconds,
    double watt,
    int strokes,
  ) => s.storage.saveNormalizedSession(
    NormalizedSession(
      id: id,
      athleteId: _jan,
      source: NormalizedSessionSource.ercolina,
      sourceId: id,
      startedAtUtcUs: start.toUtc().microsecondsSinceEpoch,
      durationSeconds: seconds,
      movingTimeSeconds: seconds,
      modality: XcModality.ercolinaDoublePoling,
      isIndoor: true,
      title: id,
      externalMetrics: SessionExternalMetrics(
        sessionAveragePowerWatt: watt,
        strokeCount: strokes,
      ),
      dataQuality: const SessionDataQuality(confidence: 1),
    ),
    nowUtcUs: now.microsecondsSinceEpoch,
  );

  test('Ercolina bests per window skip stroke-less blips and old data', () {
    final s = store();
    addTearDown(s.db.dispose);
    final d = DateTime(2026, 11, 20, 18);
    ercolina(s, 'sprint', d, 20, 400, 15);
    ercolina(s, 'blip', d, 3, 700, 4);
    ercolina(s, 'minute', d, 90, 250, 60);
    ercolina(s, 'old', DateTime(2026, 6, 1), 25, 500, 20);
    final from = now.subtract(const Duration(days: 70));
    expect(ercolinaBest(s, _jan, 5, 30, from, now), 400);
    expect(ercolinaBest(s, _jan, 31, 120, from, now), 250);
    expect(ercolinaBest(s, _jan, 121, 360, from, now), isNull);
  });

  test('profile compares the current state with what the goal needs', () {
    final s = store();
    addTearDown(s.db.dispose);
    ercolina(s, 'sprint', DateTime(2026, 11, 20, 18), 20, 400, 15);
    GarminArchive(s, _jan).save(day.key, 'vo2', [
      {
        'generic': {'vo2MaxPreciseValue': 54.0},
      },
    ]);
    GarminArchive(s, _jan).save(day.addDays(-365).key, 'vo2', [
      {
        'generic': {'vo2MaxPreciseValue': 56.0},
      },
    ]);
    final today = s.today.of(_jan, now: now);
    final plan = s.plan.days(_jan, now: now);
    final estimate = RaceEstimate(
      seconds: 9000,
      basis: NormalizedSession(
        id: 'b',
        athleteId: _jan,
        source: NormalizedSessionSource.manual,
        sourceId: 'b',
        startedAtUtcUs: 0,
        durationSeconds: 1,
        movingTimeSeconds: 1,
        modality: XcModality.skiSkating,
        isIndoor: false,
        title: 'b',
      ),
      basisSeconds: 5000,
      basisKm: 30,
      basisHeartRatePercent: 88,
      basisClimbMetres: 300,
    );
    final p = PerformanceProfile.of(s, _jan, day, today, plan, estimate, 8400);
    final byName = {for (final a in p.abilities) a.name: a};
    expect(byName.keys, [
      'Umfang',
      'Aerobe Kapazität',
      'Grundlage',
      'Skitechnik',
      'Langzeitausdauer',
      'Schwelle',
      'Anaerobe Kapazität',
      'Schnelligkeit',
    ]);
    // Realistic target: back to last year's 56,0, not all of the gap.
    expect(byName['Aerobe Kapazität']!.now, '54,0');
    expect(byName['Aerobe Kapazität']!.target, '≥ 56,0 (Vorjahr)');
    expect(byName['Aerobe Kapazität']!.trend, contains('Vorjahr 56,0'));
    expect(byName['Aerobe Kapazität']!.status, AbilityStatus.gap);
    expect(byName['Skitechnik']!.status, AbilityStatus.gap);
    // 2:30 h estimated, 2:20 h wanted: 6,7 % less race time.
    final gap = p.gap!;
    expect(gap.percent, closeTo(6.67, .01));
    expect(gap.reference, ('Platz 3 AK (Median 2015–2026)', 8558));
    expect(gap.levers.map((l) => l.name), [
      'VO₂max',
      'Skitechnik und Skikilometer',
      'Schwelle und Ausdauer im letzten Renndrittel',
    ]);
    expect(gap.levers.first.highPercent, closeTo(3.57, .01));
    expect(gap.low, closeTo(7.14, .01));
    expect(gap.high, greaterThan(gap.percent));
    expect(byName['Grundlage']!.status, AbilityStatus.gap);
    expect(byName['Langzeitausdauer']!.status, AbilityStatus.gap);
    // Training recordings are no maximal test: no green, no trend.
    expect(byName['Schnelligkeit']!.now, '400 W');
    expect(byName['Schnelligkeit']!.status, AbilityStatus.unknown);
    expect(byName['Schnelligkeit']!.trend, isNull);
    expect(byName['Anaerobe Kapazität']!.now, 'nicht gemessen');
    // Without any base training the coach names it as a development need.
    expect(p.focus.join(), contains('Aerobe Grundlage'));
    final planned = plan.fold(0, (a, d) => a + d.minutes);
    expect(p.planByPurpose.values.fold(0, (a, m) => a + m), planned);
  });

  testWidgets('profile card and alternatives sheet render', (tester) async {
    final s = store();
    addTearDown(s.db.dispose);
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final today = s.today.of(_jan, now: now);
    final plan = s.plan.days(_jan, now: now);
    final profile = PerformanceProfile.of(
      s,
      _jan,
      day,
      today,
      plan,
      null,
      8400,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: xcTheme(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: Column(
              children: [
                PerformanceProfileCard(profile: profile, narrow: false),
                ErcolinaPowerCard(store: s, athlete: _jan, day: day),
                Builder(
                  builder: (context) => TextButton(
                    onPressed: () => showAlternatives(
                      context,
                      store: s,
                      athlete: _jan,
                      day: plan.first,
                    ),
                    child: const Text('Alternativen'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    expect(
      find.textContaining('Fähigkeiten: Ist und Soll', findRichText: true),
      findsOneWidget,
    );
    expect(find.text('Aerobe Kapazität'), findsOneWidget);
    await tester.ensureVisible(find.text('Alternativen'));
    await tester.tap(find.text('Alternativen'));
    await tester.pumpAndSettle();
    expect(find.text('Diese Einheit machen'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
