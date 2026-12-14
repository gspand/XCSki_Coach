// XC-FRISCH-1 · Frisch installiert ohne Schnee in den letzten 14 Tagen
// (Release-Gate auf Jans echter Historie, 14.12.2026): Ohne gespeicherte
// Trainingswoche plante der Coach nur mit den Geräten. Die Ercolina trug
// dann jede Einheit, auch die lange (50 min) und die Schwelle. Jetzt kommen
// Lauf und Rad dazu, wenn der Athlet sie regelmäßig macht.
//
// Synthetische Athleten, keine echten Werte.
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/app/canonical_today.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_coach/intelligence/planning/week_composer.dart';
import 'package:xc_ski_coach/coach_store.dart';

const _a = 'own-athlete';
final _now = DateTime(2026, 12, 14, 7); // Montag
final _today = CalendarDay.ofLocal(_now);

/// Ski on weekends until 16 days ago, Ercolina, and on the other days
/// running (when [runs]) or cycling.
CoachStore _athlete({bool runs = true}) {
  final s = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
  s.goals.saveGoal(
    TrainingGoal(
      name: 'Volkslauf',
      day: const CalendarDay(2027, 1, 30),
      modality: TrainingModality.skiSkating,
      distanceKm: 50,
      targetSeconds: 9000,
    ),
    id: 'g',
    organizationId: organization,
    athleteId: _a,
    nowUtcUs: 1,
  );
  var n = 0;
  void add(int d, XcModality m, int min) {
    n++;
    final start = DateTime(
      _today.year,
      _today.month,
      _today.day,
      9,
    ).subtract(Duration(days: d));
    s.storage.saveNormalizedSession(
      NormalizedSession(
        id: 's$n',
        athleteId: _a,
        source: NormalizedSessionSource.manual,
        sourceId: 's$n',
        startedAtUtcUs: start.toUtc().microsecondsSinceEpoch,
        durationSeconds: min * 60,
        movingTimeSeconds: min * 60,
        modality: m,
        isIndoor: m == XcModality.ercolinaDoublePoling,
        title: 'E$n',
        distanceMetres: 10000,
        internalMetrics: const SessionInternalMetrics(averageHeartRateBpm: 135),
      ),
      nowUtcUs: 1,
    );
  }

  for (var d = 1; d <= 84; d++) {
    final day = _today.addDays(-d);
    final wd = DateTime(day.year, day.month, day.day).weekday;
    if (wd >= 6) {
      add(d, d >= 16 ? XcModality.skiSkating : XcModality.cycling, 120);
    } else if (wd == 4) {
      continue;
    } else if (wd.isOdd) {
      add(d, XcModality.ercolinaDoublePoling, 45);
    } else {
      add(d, runs ? XcModality.running : XcModality.cycling, 60);
    }
  }
  s.today.invalidate(_a);
  return s;
}

String _show(List<CoachDay> plan) => [
  for (final d in plan)
    '${d.day.key} ${d.slot?.kind.name} ${d.slot?.minutes} '
        '${d.slot?.sport?.name} ${d.prescription?.modality.name}',
].join('\n');

void main() {
  test('Frisch installiert, kein Schnee: Lauf und Rad aus der Historie, die '
      'lange Einheit nicht auf der Ercolina', () {
    final s = _athlete();
    addTearDown(s.db.dispose);
    expect(s.goals.availabilityOf(_a), isNull);
    expect(s.historySports(_a, now: _now), {
      XcModality.running,
      XcModality.cycling,
    });
    final plan = s.today.week(_a, now: _now, days: 14);
    final why = _show(plan);
    final sports = {for (final d in plan) d.slot?.sport};
    expect(sports, contains(SlotSport.ercolina), reason: why);
    expect(
      sports.intersection({SlotSport.running, SlotSport.cycling}),
      isNotEmpty,
      reason: why,
    );
    for (final d in plan.where((d) => d.slot?.kind == SlotKind.long)) {
      expect(d.slot!.sport, isNot(SlotSport.ercolina), reason: why);
      expect(d.slot!.minutes, greaterThanOrEqualTo(90), reason: why);
    }
    final hard = plan.where((d) => d.slot?.kind.isHard ?? false).toList();
    expect(hard, isNotEmpty, reason: why);
    expect(
      hard.every((d) => d.slot!.sport == SlotSport.ercolina),
      isFalse,
      reason: why,
    );
  });

  test('Wer nicht läuft, bekommt keinen Lauf', () {
    final s = _athlete(runs: false);
    addTearDown(s.db.dispose);
    expect(s.historySports(_a, now: _now), {XcModality.cycling});
    final plan = s.today.week(_a, now: _now, days: 14);
    expect(
      plan.any((d) => d.prescription?.modality == XcModality.running),
      isFalse,
      reason: _show(plan),
    );
  });
}
