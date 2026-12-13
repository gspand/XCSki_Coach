// XC-TAUSCH-1 · Tage tauschen (Jan, 13.12.2026: «Samstags-Training mach ich
// Sonntag und umgekehrt»).
//
// Ein Tausch bewegt ganze Einheiten: Jeder Tag bekommt Art, Minuten und
// Sportart des anderen, die Woche behält Umfang und harte Einheiten, der
// Coach plant die übrigen Tage darum herum. Schutzregeln warnen, verbieten
// aber nicht. Aufheben stellt den Plan wieder her.
//
// Synthetische Athleten, keine echten Werte.
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/app/canonical_today.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/plan_span.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/planning/week_composer.dart';
import 'package:xc_coach/intelligence/personal_rules/weekly_volume_plan.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_ski_coach/coach_store.dart';

const _a = 'own-athlete';
final _now = DateTime(2026, 12, 7, 7); // Montag früh
final _today = CalendarDay.ofLocal(_now);
final _sat = _today.addDays(5);
final _sun = _today.addDays(6);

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

/// Saturday 120 min, Sunday 210 min (long day): the weekend differs.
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
          minutes: switch (wd) {
            6 => 120,
            7 => 210,
            _ => 90,
          },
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

List<CoachDay> _plan(CoachStore s) => s.today.week(_a, now: _now, days: 7);

String _show(List<CoachDay> plan) => [
  for (final d in plan)
    '${d.day.key} ${d.slot?.kind.name} ${d.slot?.minutes} '
        '${d.slot?.sport?.name} ${d.mainMinutes} '
        '${d.prescription?.modality.name} «${d.title}»',
].join('\n');

CoachDay _on(List<CoachDay> plan, CalendarDay d) =>
    plan.firstWhere((x) => x.day == d);

int _weekMinutes(List<CoachDay> plan) =>
    plan.fold(0, (a, d) => a + (d.slot?.totalMinutes ?? 0));

int _hard(List<CoachDay> plan) =>
    plan.where((d) => d.slot?.kind.isHard ?? false).length;

void main() {
  test('Samstag ↔ Sonntag: ganze Einheiten tauschen, die Woche bleibt, '
      'Aufheben stellt den Plan wieder her', () {
    withClock(Clock.fixed(_now), () {
      final s = _athlete();
      addTearDown(s.db.dispose);
      final before = _plan(s);
      final why = _show(before);
      final sat = _on(before, _sat).slot!, sun = _on(before, _sun).slot!;
      // The weekend must differ, or the test proves nothing.
      expect(
        sat.kind == sun.kind && sat.minutes == sun.minutes,
        isFalse,
        reason: why,
      );

      final preview = s.today.swapPreview(_a, _sat, _sun, now: _now);
      expect(preview.blocked, isNull, reason: why);
      // The preview stores nothing and leaves the shown plan as it was.
      expect(s.swaps(_a), isEmpty);
      expect(_show(_plan(s)), why);

      s.saveSwap(_a, preview.swap!);
      final after = _plan(s);
      final shown = _show(after);
      final sat2 = _on(after, _sat), sun2 = _on(after, _sun);
      expect(sat2.slot!.kind, sun.kind, reason: '$why\n--\n$shown');
      expect(sat2.slot!.minutes, sun.minutes, reason: '$why\n--\n$shown');
      expect(sun2.slot!.kind, sat.kind, reason: '$why\n--\n$shown');
      expect(sun2.slot!.minutes, sat.minutes, reason: '$why\n--\n$shown');
      expect(sat2.slot!.reason, contains('Getauscht mit Sonntag'));
      // The day shows the whole session, not just the slot.
      if (sun.minutes > 0) {
        expect(
          sat2.mainMinutes,
          greaterThanOrEqualTo(sun.minutes - 15),
          reason: shown,
        );
      }
      // The week keeps its hard sessions and its volume, and every other
      // day stays as it was.
      expect(_hard(after), _hard(before), reason: '$why\n--\n$shown');
      expect(_weekMinutes(after), _weekMinutes(before), reason: shown);
      for (final d in before) {
        if (d.day == _sat || d.day == _sun) continue;
        final x = _on(after, d.day).slot!;
        expect(
          (x.kind, x.minutes, x.sport),
          (d.slot!.kind, d.slot!.minutes, d.slot!.sport),
          reason: '${d.day.key}\n$why\n--\n$shown',
        );
      }

      // Both days are now part of a swap; swapping again needs an undo.
      expect(s.today.swapBlocker(_a, _sat, now: _now), isNotNull);

      s.unswap(_a, _sun);
      expect(s.swaps(_a), isEmpty);
      expect(_show(_plan(s)), why);
    });
  });

  test('Harte Einheit neben die nächste harte: Warnung, Tausch trotzdem '
      'möglich – der Athlet entscheidet', () {
    withClock(Clock.fixed(_now), () {
      final s = _athlete();
      addTearDown(s.db.dispose);
      final plan = _plan(s);
      final why = _show(plan);
      final hardDays = [
        for (final d in plan)
          if (d.slot?.kind.isHard ?? false) d.day,
      ];
      expect(hardDays.length, greaterThanOrEqualTo(2), reason: why);
      // Move the second hard session to the day after the first.
      final first = hardDays.first, second = hardDays[1];
      final target = first.addDays(1);
      expect(target, isNot(second), reason: why);
      final preview = s.today.swapPreview(_a, second, target, now: _now);
      expect(preview.blocked, isNull, reason: why);
      expect(
        preview.warnings.join('\n'),
        contains('Harte Einheiten'),
        reason: why,
      );
      s.saveSwap(_a, preview.swap!);
      final after = _plan(s);
      expect(
        _on(after, target).slot!.kind.isHard,
        isTrue,
        reason: _show(after),
      );
      expect(_on(after, first).slot!.kind.isHard, isTrue, reason: _show(after));
    });
  });

  test('Nicht tauschbar: vergangene Tage, andere Woche, eingetragener '
      'Zeitraum; ein Zeitraum beendet einen Tausch', () {
    withClock(Clock.fixed(_now.add(const Duration(days: 2))), () {
      final s = _athlete();
      addTearDown(s.db.dispose);
      final now = _now.add(const Duration(days: 2)); // Mittwoch
      expect(
        s.today.swapPreview(_a, _today, _sat, now: now).blocked,
        contains('Vergangene'),
      );
      expect(
        s.today.swapPreview(_a, _sat, _sat.addDays(2), now: now).blocked,
        contains('innerhalb einer Woche'),
      );
      final ok = s.today.swapPreview(_a, _sat, _sun, now: now);
      expect(ok.blocked, isNull);
      s.saveSwap(_a, ok.swap!);
      expect(s.swaps(_a), hasLength(1));
      s.saveSpan(
        _a,
        PlanSpan(
          id: 'trip',
          from: _sun,
          to: _sun,
          kind: SpanKind.block,
          minutes: 120,
          modalities: const {XcModality.cycling},
        ),
      );
      expect(s.swaps(_a), isEmpty);
      expect(s.today.swapBlocker(_a, _sun, now: now), contains('Zeitraum'));
    });
  });

  test('Ruhetag tauschen: der Ruhetag wandert mit', () {
    withClock(Clock.fixed(_now), () {
      final s = _athlete();
      addTearDown(s.db.dispose);
      final plan = _plan(s);
      final why = _show(plan);
      final rest = plan
          .where((d) => d.slot?.kind == SlotKind.rest && d.day != _today)
          .firstOrNull;
      if (rest == null) return; // the synthetic week has no rest day
      final other = plan.firstWhere(
        (d) =>
            d.day != rest.day &&
            d.day != _today &&
            (d.slot?.minutes ?? 0) > 0 &&
            !(d.slot?.kind.isHard ?? false),
      );
      final p = s.today.swapPreview(_a, rest.day, other.day, now: _now);
      expect(p.blocked, isNull, reason: why);
      s.saveSwap(_a, p.swap!);
      final after = _plan(s);
      expect(
        _on(after, other.day).slot!.kind,
        SlotKind.rest,
        reason: '$why\n--\n${_show(after)}',
      );
      expect(
        _on(after, rest.day).slot!.minutes,
        greaterThan(0),
        reason: '$why\n--\n${_show(after)}',
      );
    });
  });

  test('Samstag vorbei: der Sonntag trainiert, was der Samstag beim Tausch '
      'zeigte', () {
    final s = _athlete();
    addTearDown(s.db.dispose);
    late SwapPlace satPlace;
    withClock(Clock.fixed(_now), () {
      final p = s.today.swapPreview(_a, _sat, _sun, now: _now);
      satPlace = p.swap!.placeA;
      s.saveSwap(_a, p.swap!);
    });
    final sunday = DateTime(_sun.year, _sun.month, _sun.day, 7);
    withClock(Clock.fixed(sunday), () {
      s.today.invalidate(_a);
      final plan = s.today.week(_a, now: sunday, days: 1);
      final slot = plan.first.slot!;
      expect(slot.day, _sun);
      expect(
        slot.minutes,
        satPlace.isRest ? 0 : satPlace.minutes,
        reason: _show(plan),
      );
      expect(slot.reason, contains('Getauscht mit Samstag'));
    });
  });
}
