// XC-ALTERNATIVE-1 · Alternativen nach Belastung (6.12.2026).
//
// Vorher: Die Alternativen wurden ohne den Wochenplatz gerechnet (am
// Schwellentag zwei lockere Vorschläge), und eine Wahl machte den Tag immer
// locker mit bis zu 120 min – die Schwelle wanderte auf einen anderen Tag.
// Jetzt ersetzt die Wahl die Sportart, nicht den Reiz, und die Karte zeigt
// genau, was danach im Plan steht.
//
// Synthetische Athleten, keine echten Werte.
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/app/canonical_today.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/planning/week_composer.dart';
import 'package:xc_coach/intelligence/personal_rules/weekly_volume_plan.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_ski_coach/coach_store.dart';

const _a = 'own-athlete';
final _now = DateTime(2026, 12, 7, 7); // Montag früh
final _today = CalendarDay.ofLocal(_now);

NormalizedSession _session(String id, DateTime start, int min, XcModality m) =>
    NormalizedSession(
      id: id,
      athleteId: _a,
      source: NormalizedSessionSource.manual,
      sourceId: id,
      startedAtUtcUs: start.toUtc().microsecondsSinceEpoch,
      durationSeconds: min * 60,
      movingTimeSeconds: min * 60,
      modality: m,
      isIndoor: m == XcModality.ercolinaDoublePoling,
      title: id,
      distanceMetres: 5000,
      internalMetrics: const SessionInternalMetrics(averageHeartRateBpm: 135),
    );

CoachStore _athlete() {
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
          minutes: wd >= 6 ? 180 : 90,
          modalities: const {
            TrainingModality.running,
            TrainingModality.bikeIndoor,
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
  final base = DateTime(_today.year, _today.month, _today.day, 9);
  for (var d = 2; d <= 70; d++) {
    final m = switch (d % 3) {
      0 => XcModality.ercolinaDoublePoling,
      1 => XcModality.running,
      _ => XcModality.cycling,
    };
    s.storage.saveNormalizedSession(
      _session(
        'h${n++}',
        base.subtract(Duration(days: d)),
        m.isErcolina ? 45 : 70,
        m,
      ),
      nowUtcUs: 1,
    );
  }
  s.today.invalidate(_a);
  return s;
}

String _show(List<CoachDay> plan) => [
  for (final d in plan)
    '${d.day.key} ${d.slot?.kind.name} ${d.mainMinutes} ${d.prescription?.modality.name} «${d.title}» hard=${d.isIntense}',
].join('\n');

int _decisions(CoachStore s) =>
    s.db.raw
            .select('SELECT COUNT(*) AS n FROM coach_decision_record')
            .first['n']
        as int;

bool _hard(CoachDay d) => d.isIntense;

void main() {
  test('Schwellentag: Alternative behält den Reiz, die Belastung und den '
      'Platz; gewählt = gezeigt; die harten Tage der Woche bleiben', () {
    final s = _athlete();
    addTearDown(s.db.dispose);
    final plan = s.today.week(_a, now: _now, days: 13);
    final why = _show(plan);
    final hard = plan.skip(1).firstWhere(_hard);
    final stored = _decisions(s);
    final opts = s.today.alternatives(_a, hard.day, now: _now);
    // The trials store nothing and leave the shown plan as it was.
    expect(_decisions(s), stored);
    expect(_show(s.today.week(_a, now: _now, days: 13)), why);
    expect(opts, isNotEmpty, reason: why);
    final best = opts.first;
    expect(best.modality, isNot(hard.prescription!.modality));
    expect(best.keepsStimulus && best.hard, isTrue, reason: best.comparison);
    expect(
      best.loadGapPercent.abs(),
      lessThanOrEqualTo(10),
      reason: best.comparison,
    );
    s.chooseModality(_a, hard.day, best.modality);
    s.today.invalidate(_a);
    final after = s.today.week(_a, now: _now, days: 13);
    final chosen = after.firstWhere((d) => d.day == hard.day);
    expect(
      chosen.prescription!.title,
      best.workout.title,
      reason: _show(after),
    );
    expect(chosen.mainMinutes, best.workout.totalDurationMinutes);
    expect(_hard(chosen), isTrue);
    // The week keeps its hard days where they were.
    expect(
      [
        for (final d in after)
          if (_hard(d)) d.day,
      ],
      [
        for (final d in plan)
          if (_hard(d)) d.day,
      ],
      reason: '${_show(plan)}\n--\n${_show(after)}',
    );
  });

  test('Lockerer Tag: Alternativen locker, gleiche Belastung, gewählt = '
      'gezeigt; heute genauso', () {
    final s = _athlete();
    addTearDown(s.db.dispose);
    final plan = s.today.week(_a, now: _now, days: 13);
    for (final easy in [
      plan.skip(1).firstWhere((d) => !_hard(d) && d.mainMinutes > 0),
      if (!_hard(plan.first) && plan.first.mainMinutes > 0) plan.first,
    ]) {
      s.today.invalidate(_a);
      final opts = s.today.alternatives(_a, easy.day, now: _now);
      expect(opts, isNotEmpty, reason: _show(plan));
      for (final o in opts) {
        expect(o.hard, isFalse, reason: o.comparison);
        expect(o.keepsStimulus, isTrue);
      }
      final best = opts.first;
      s.chooseModality(_a, easy.day, best.modality);
      s.today.invalidate(_a);
      final after = s.today.week(_a, now: _now, days: 13);
      final chosen = after.firstWhere((d) => d.day == easy.day);
      expect(
        chosen.prescription!.title,
        best.workout.title,
        reason: _show(after),
      );
      expect(_hard(chosen), isFalse);
      s.chooseModality(_a, easy.day, null);
    }
  });

  test('Ercolina am Tag nach Ercolina kommt zuletzt und sagt warum', () {
    final s = _athlete();
    addTearDown(s.db.dispose);
    final plan = s.today.week(_a, now: _now, days: 13);
    final i = [
      for (var k = 1; k < plan.length - 1; k++)
        if (plan[k].prescription?.modality.isErcolina ?? false) k,
    ].first;
    final next = plan[i + 1];
    final opts = s.today.alternatives(_a, next.day, now: _now, count: 4);
    final erc = opts.where((o) => o.modality.isErcolina);
    expect(erc, isNotEmpty, reason: _show(plan));
    expect(erc.first.sequenceNote, isNotNull);
    expect(opts.last.modality.isErcolina, isTrue);
  });

  test('Heute (harter Tag): die Wahl gilt für heute mit demselben Reiz', () {
    final s = _athlete();
    addTearDown(s.db.dispose);
    final today = s.today.week(_a, now: _now, days: 1).first;
    expect(_hard(today), isTrue);
    final best = s.today.alternatives(_a, today.day, now: _now).first;
    expect(best.hard, isTrue, reason: best.comparison);
    s.chooseModality(_a, today.day, best.modality);
    s.today.invalidate(_a);
    final after = s.today.week(_a, now: _now, days: 1).first;
    expect(after.prescription!.title, best.workout.title);
    expect(
      s.today.of(_a, now: _now).decision.prescribedWorkout?.title,
      best.workout.title,
    );
  });

  test('Lange Einheit: die Alternative bleibt in der eigenen Verträglichkeit '
      'der Sportart und sagt, dass die Belastung kleiner ist', () {
    final s = _athlete();
    addTearDown(s.db.dispose);
    final plan = s.today.week(_a, now: _now, days: 13);
    final long = plan.firstWhere((d) => d.slot?.kind == SlotKind.long);
    final opts = s.today.alternatives(_a, long.day, now: _now, count: 3);
    for (final o in opts) {
      // Ercolina dose 45 min of history; never the long day's minutes.
      if (o.modality.isErcolina) {
        expect(
          o.workout.totalDurationMinutes,
          lessThan(long.mainMinutes),
          reason: o.comparison,
        );
      }
      if (o.loadGapPercent < -10) {
        expect(o.comparison, contains('weniger Belastung'));
      }
    }
  });

  test('Eigener Umfang ohne Steigerungsgrenze: ein 4-h-Skitag wird als '
      'Alternative kein Vierstundenlauf und keine vier Stunden Ercolina, '
      'und eine Wahl am Ruhetag bleibt in der Dosis', () {
    final now = DateTime(2026, 12, 6, 7); // Sonntag, Ruhetag
    final s = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
    addTearDown(s.db.dispose);
    s.goals.saveGoal(
      TrainingGoal(
        name: 'Volkslauf',
        day: const CalendarDay(2027, 1, 30),
        modality: TrainingModality.skiSkating,
        distanceKm: 50,
        targetSeconds: 8100,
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
            minutes: wd >= 6 ? 300 : 90,
            modalities: const {
              TrainingModality.running,
              TrainingModality.bikeIndoor,
              TrainingModality.ercolina,
              TrainingModality.skiSkating,
            },
            longDay: wd == 7,
          ),
      ]),
      organizationId: organization,
      athleteId: _a,
      nowUtcUs: 1,
    );
    for (var d = 1; d <= 120; d++) {
      final m = d % 7 == 0
          ? XcModality.skiSkating
          : switch (d % 3) {
              0 => XcModality.ercolinaDoublePoling,
              1 => XcModality.running,
              _ => XcModality.cycling,
            };
      final min = m == XcModality.skiSkating
          ? 180
          : m.isErcolina
          ? 45
          : 60;
      s.storage.saveNormalizedSession(
        _session(
          'h$d',
          DateTime(2026, 12, 6, 9).subtract(Duration(days: d)),
          min,
          m,
        ),
        nowUtcUs: 1,
      );
    }
    s.setOwnWeeklyMinutes(_a, 720);
    s.rules.save(
      _a,
      s.rules.rulesOf(_a).withVolume(const VolumeSettings(autoRampUp: false)),
      nowUtcUs: 2,
    );
    s.today.invalidate(_a);
    final plan = s.today.week(_a, now: now, days: 8);
    final long = plan.firstWhere(
      (d) => d.slot?.kind == SlotKind.long && d.mainMinutes >= 180,
    );
    for (final day in [plan.first.day, long.day]) {
      for (final o in s.today.alternatives(_a, day, now: now, count: 3)) {
        if (o.modality == XcModality.running || o.modality.isErcolina) {
          expect(
            o.workout.totalDurationMinutes,
            lessThanOrEqualTo(90),
            reason: '${day.key}: ${o.workout.title}',
          );
        }
      }
    }
  });
}
