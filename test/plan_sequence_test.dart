// XC-FOLGE-1 · Der Plan baut auf gestern auf (1.12.2026).
//
// Karina: gestern 1 h gelaufen, ohne Laufpraxis, nur Laufen und Ski
// eingetragen, kein Schnee – der Plan sagte heute wieder 1 h Laufen, die
// Empfehlung 15 h, die Woche 2,5 h, eigene 7,5 h änderten nichts, das
// Wochenende blieb leer.
// Jan: gestern Ercolina, heute wieder Ercolina; Dosis 50 min, heute 1 h.
//
// Synthetische Athleten, keine echten Werte.
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/app/canonical_today.dart';
import 'package:xc_coach/app/week_volume.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/platform.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_coach/intelligence/personal_rules/weekly_volume_plan.dart';
import 'package:xc_coach/intelligence/planning/week_composer.dart';
import 'package:xc_ski_coach/coach_store.dart';
import 'package:xc_ski_coach/training_week_page.dart';

const _a = 'own-athlete';

final _now = DateTime(2026, 12, 1, 7); // Dienstag früh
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

DateTime _daysAgo(int d, [int hour = 9]) => DateTime(
  _today.year,
  _today.month,
  _today.day,
  hour,
).subtract(Duration(days: d));

void _goal(CoachStore s) => s.goals.saveGoal(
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

/// Karinas Lage: wenig aufgezeichnet (Ski als «Sonstiges»), nie gelaufen,
/// gestern 1 h Laufen; keine Trainingswoche gespeichert (Vorgabe: Ski und
/// Laufen), kein Schnee.
CoachStore _nonRunner() {
  final s = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
  _goal(s);
  var n = 0;
  for (var d = 2; d <= 40; d += 4) {
    s.storage.saveNormalizedSession(
      _session('o${n++}', _daysAgo(d), 40, XcModality.other),
      nowUtcUs: 1,
    );
  }
  s.storage.saveNormalizedSession(
    _session('run', _daysAgo(1, 17), 60, XcModality.running),
    nowUtcUs: 1,
  );
  s.today.invalidate(_a);
  return s;
}

/// Jans Lage: viel Ercolina, Laufen und Rad, jeden Tag alle drei möglich.
CoachStore _ercolinaAthlete({bool yesterday = true}) {
  final s = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
  _goal(s);
  s.goals.saveAvailability(
    WeeklyAvailability([
      for (var wd = 1; wd <= 7; wd++)
        WeekdayAvailability(
          weekday: wd,
          minutes: wd >= 6 ? 180 : 75,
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
  for (var d = 2; d <= 56; d++) {
    final m = switch (d % 3) {
      0 => XcModality.ercolinaDoublePoling,
      1 => XcModality.running,
      _ => XcModality.cycling,
    };
    s.storage.saveNormalizedSession(
      _session('h${n++}', _daysAgo(d), m.isErcolina ? 45 : 60, m),
      nowUtcUs: 1,
    );
  }
  if (yesterday) {
    s.storage.saveNormalizedSession(
      _session('erc', _daysAgo(1, 18), 45, XcModality.ercolinaDoublePoling),
      nowUtcUs: 1,
    );
  }
  s.today.invalidate(_a);
  return s;
}

bool _isRun(CoachDay d) =>
    d.mainMinutes > 0 && d.prescription?.modality == XcModality.running;

bool _isErc(CoachDay d) =>
    (d.mainMinutes > 0 && (d.prescription?.modality.isErcolina ?? false)) ||
    (d.secondMinutes > 0 &&
        (d.second?.prescription?.modality.isErcolina ?? false));

String _show(List<CoachDay> plan) => [
  for (final d in plan)
    '${d.day.key} ${d.mainMinutes} ${d.prescription?.modality.name} '
        '«${d.title}»${d.secondMinutes > 0 ? ' + ${d.secondMinutes} ${d.second?.prescription?.modality.name}' : ''}',
].join('\n');

void main() {
  group('Karina: gestern gelaufen, ohne Laufpraxis', () {
    test('heute kein zweiter Lauf, nie zwei Lauftage am Stück, '
        'kein harter Lauf, die Laufgrenze hält', () {
      final s = _nonRunner();
      addTearDown(s.db.dispose);
      final plan = s.today.week(_a, now: _now, days: 13);
      final why = _show(plan);
      expect(_isRun(plan.first), isFalse, reason: why);
      // Today trains another sport, or rests and says why.
      if (plan.first.minutes == 0) {
        expect(plan.first.reason, isNotEmpty, reason: why);
      }
      for (var k = 1; k < plan.length; k++) {
        expect(
          _isRun(plan[k - 1]) && _isRun(plan[k]),
          isFalse,
          reason: '${plan[k].day.key}\n$why',
        );
      }
      for (final d in plan.where(_isRun)) {
        expect(d.isIntense, isFalse, reason: '${d.day.key}\n$why');
      }
      // Running per calendar week: 60 min this Monday, then at most the
      // floor (90) plus a quarter hour.
      final week1 = plan
          .where((d) => d.day.weekStart == _today.weekStart && _isRun(d))
          .fold(60, (a, d) => a + d.mainMinutes);
      expect(
        week1,
        lessThanOrEqualTo(CanonicalTodayService.runningFloorMinutes + 15),
        reason: why,
      );
    });

    test('Empfehlung = was der Plan hält; eigene 7,5 h ab sofort (Grenze '
        'aus) stehen im Plan, so weit die Tage sie tragen, und die Seite sagt '
        'warum', () {
      final s = _nonRunner();
      addTearDown(s.db.dispose);
      final before = s.today.weekVolume(_a, _today.weekStart, now: _now);
      expect(before.binding, VolumeLimit.ramp);
      // The recommendation is what the plan holds, not the target's Soll.
      expect(coachWeeklyMinutes(s, _a, before), before.prescribedMinutes);
      // «Ab dieser Woche» in the dialog: own value, Steigerungsgrenze off.
      s.setOwnWeeklyMinutes(_a, 450);
      s.rules.save(
        _a,
        s.rules.rulesOf(_a).withVolume(const VolumeSettings(autoRampUp: false)),
        nowUtcUs: 2,
      );
      s.today.invalidate(_a);
      final w = s.today.weekVolume(_a, _today.weekStart, now: _now);
      expect(w.prescribedMinutes, 450);
      expect(w.plannedMinutes, greaterThan(before.plannedMinutes));
      // Only ski without snow and little running: the days cannot carry
      // 7,5 h, and the week line says so instead of claiming 7,5 h.
      final next = s.today.weekVolume(
        _a,
        _today.weekStart.addDays(7),
        now: _now,
      );
      final plan = s.today.week(_a, now: _now, days: 13);
      final planned = plan
          .where((d) => d.day.weekStart == next.monday)
          .fold(0, (a, d) => a + d.minutes);
      expect(next.plannedMinutes, planned, reason: _show(plan));
      if (planned < 450 - 70) {
        expect(next.binding, VolumeLimit.sports);
        expect(
          limitSentence(next, 450),
          contains('Rad, Rollski oder Ercolina'),
        );
      }
    });
  });

  group('Jan: gestern Ercolina', () {
    test('heute keine Ercolina, nie zwei Ercolina-Tage am Stück, '
        'jede Ercolina in ihrer Dosis', () {
      final s = _ercolinaAthlete();
      addTearDown(s.db.dispose);
      final plan = s.today.week(_a, now: _now, days: 13);
      final why = _show(plan);
      final dose = s.today.ercolinaDoseMinutes(_a, now: _now);
      expect(_isErc(plan.first), isFalse, reason: why);
      for (var k = 1; k < plan.length; k++) {
        expect(
          _isErc(plan[k - 1]) && _isErc(plan[k]),
          isFalse,
          reason: '${plan[k].day.key}\n$why',
        );
      }
      for (final d in plan) {
        if (d.prescription?.modality.isErcolina ?? false) {
          expect(d.mainMinutes, lessThanOrEqualTo(dose), reason: why);
        }
        if (d.second?.prescription?.modality.isErcolina ?? false) {
          expect(d.secondMinutes, lessThanOrEqualTo(dose), reason: why);
        }
      }
      // Ercolina is still in every week.
      expect(plan.where(_isErc), isNotEmpty, reason: why);
    });

    test(
      'Einheit noch nicht angekommen: zählt, was der Plan gestern zeigte',
      () {
        final s = _ercolinaAthlete(yesterday: false);
        addTearDown(s.db.dispose);
        final monday = _today.addDays(-1);
        // Yesterday morning the athlete chose the Ercolina; the plan showed
        // it and stored the decision. The session itself has not synced.
        s.chooseModality(_a, monday, XcModality.ercolinaDoublePoling);
        s.today.invalidate(_a);
        final shown = s.today.week(
          _a,
          now: DateTime(monday.year, monday.month, monday.day, 7),
          days: 1,
        );
        expect(shown.first.prescription?.modality.isErcolina, isTrue);
        s.today.invalidate(_a);
        final plan = s.today.week(_a, now: _now, days: 7);
        expect(_isErc(plan.first), isFalse, reason: _show(plan));
      },
    );
  });

  test('Composer: nur Laufen am Tag nach einem Lauf wird Ruhetag', () {
    const c = WeekComposer(runningFactor: 1.3);
    final monday = const CalendarDay(2026, 11, 30);
    final slots = c.compose(
      days: [
        for (var k = 1; k < 7; k++)
          ComposerDay(
            day: monday.addDays(k),
            availableMinutes: k >= 5 ? 120 : 60,
            sports: const {SlotSport.running},
          ),
      ],
      past: [
        PastDay(
          monday,
          60,
          runningMinutes: 60,
          sports: const {SlotSport.running},
        ),
      ],
      prescriptionOf: (_, _) => const WeekPrescription(minutes: 300),
    );
    expect(slots.first.minutes, 0, reason: slots.join('\n'));
    expect(slots.first.reason, contains('Gestern Laufen'));
    final run = slots.fold(60, (a, s) => a + s.minutes);
    expect(run, lessThanOrEqualTo(90 + 15), reason: slots.join('\n'));
  });
}
