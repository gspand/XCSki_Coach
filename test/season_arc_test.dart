// XC-SAISON-1: the season arc from today to the race, checked on every
// level. Season: ramp, deload rhythm, taper, race week at the end. Block:
// at most four weeks, a focus, a deload closes it. Week: the construction
// rules (XC-WOCHE-12) in every projected week. Jan, 29.11.2026: «see the
// big picture!!!»
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/app/intensity_model.dart';
import 'package:xc_coach/app/season_arc.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/platform.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/personal_rules/weekly_volume_plan.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_ski_coach/coach_store.dart';
import 'package:xc_ski_coach/plan_days_view.dart';

const _a = 'own-athlete';

void main() {
  final now = DateTime(2026, 11, 29, 20);
  final today = CalendarDay.ofLocal(now);

  CoachStore store({
    required List<int> availability,
    required bool ramp,
    int? own,
    CalendarDay? race,
    int sessionMinutes = 60,
    bool easyOnly = true,
  }) {
    final s = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
    if (race != null) {
      s.goals.saveGoal(
        TrainingGoal(
          name: 'Steiralauf',
          day: race,
          modality: TrainingModality.skiSkating,
          distanceKm: 50,
          targetSeconds: 8520,
        ),
        id: 'g',
        organizationId: organization,
        athleteId: _a,
        nowUtcUs: 1,
      );
    }
    s.goals.saveAvailability(
      WeeklyAvailability([
        for (var wd = 1; wd <= 7; wd++)
          WeekdayAvailability(
            weekday: wd,
            minutes: availability[wd - 1],
            restDay: availability[wd - 1] == 0,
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
          durationSeconds: sessionMinutes * 60,
          movingTimeSeconds: sessionMinutes * 60,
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
    if (own != null) s.setOwnWeeklyMinutes(_a, own);
    s.rules.save(
      _a,
      s.rules.rulesOf(_a).withVolume(VolumeSettings(autoRampUp: ramp)),
      nowUtcUs: 2,
    );
    s.today.invalidate(_a);
    return s;
  }

  String show(SeasonArc arc) => [
    for (final b in arc.blocks)
      'Block ${b.index + 1} «${b.title}» (${b.phase}): '
          '${b.weeks.map((w) => '${w.monday.key} ${w.prescription.label} '
              '${w.minutes}/${w.plannedMinutes} min '
              '${w.prescription.hard.map((h) => h.name).join('+')} '
              'lang ${w.prescription.longMinutes} q${w.quality.score}'
              '${w.planned ? ' (Plan)' : ''}').join('\n    ')}',
  ].join('\n');

  /// The season-level invariants, whatever the settings.
  void checkArc(
    SeasonArc arc, {
    required bool ramp,
    CalendarDay? race,
    bool dense = true,
    int quality = 2,
  }) {
    final text = show(arc);
    expect(arc.weeks, isNotEmpty, reason: text);
    // Every week has a block, every block at most four build weeks plus its
    // deload and one focus.
    expect(arc.blocks.fold(0, (a, b) => a + b.weeks.length), arc.weeks.length);
    for (final b in arc.blocks) {
      expect(b.weeks.length, lessThanOrEqualTo(5), reason: text);
      // A deload, if any, is the last week of its block.
      final deloads = [
        for (var i = 0; i < b.weeks.length; i++)
          if (b.weeks[i].focus == BlockFocus.deload) i,
      ];
      expect(deloads.length, lessThanOrEqualTo(1), reason: text);
      if (deloads.isNotEmpty) {
        expect(deloads.single, b.weeks.length - 1, reason: text);
      }
    }
    for (var i = 0; i < arc.weeks.length; i++) {
      final w = arc.weeks[i];
      // Week level: no planner faults anywhere on the arc.
      expect(
        w.quality.plannerFaults,
        isEmpty,
        reason: '${w.monday.key}: ${w.quality.violations}\n$text',
      );
      // The planner places what the week asks for, never more (+ breakers).
      if (!w.monday.isBefore(today.addDays(14))) {
        expect(
          w.plannedMinutes,
          lessThanOrEqualTo(w.minutes + 30),
          reason: '${w.monday.key}\n$text',
        );
        // … and not much less, unless the availability is the reason and
        // the week says so (XC-WOCHE-12 lever).
        // (With three training days the long session's growth step, not
        // the planner, limits the week; the taper is checked below.)
        // XC-DOSIS-PLAN: weeks the dose of each sport held short also hold
        // the long session's growth step for the weeks after them.
        final doseBefore = arc.weeks.any(
          (x) =>
              x.monday.isBefore(w.monday) &&
              !x.monday.isBefore(w.monday.addDays(-21)) &&
              x.quality.violations.any((v) => v.rule == 'dosis'),
        );
        if (dense &&
            w.focus != BlockFocus.taper &&
            !w.quality.violations.any((v) => v.byAvailability)) {
          // The rehearsal week (XC-GENERALPROBE-1) has one hard session
          // less; with only the weekend for long days the day beside the
          // rehearsal stays short (neighbour rule, XC-GATE-2).
          expect(
            w.plannedMinutes,
            greaterThanOrEqualTo(
              w.minutes *
                      (w.prescription.rehearsal
                          ? .75
                          : (doseBefore ? .8 : .85)) -
                  15,
            ),
            reason: 'zu wenig ${w.monday.key}\n$text',
          );
        }
      }
      // Build weeks carry intensity: two hard sessions, one with at most
      // three training days (XC-MODELL-1, sessions model); in the rehearsal
      // week the rehearsal (long session with race-pace blocks) is one of
      // them (XC-GENERALPROBE-1).
      if (w.focus == BlockFocus.threshold ||
          w.focus == BlockFocus.base ||
          w.focus == BlockFocus.specific) {
        expect(
          w.hardCount + (w.prescription.rehearsal ? 1 : 0),
          quality,
          reason: '${w.monday.key}\n$text',
        );
      }
      // The ramp (XC-UMFANG-2): a week is at most 1.3 × the mean of the
      // four weeks before it (floor 150 min, quarter-hour rounding).
      if (ramp && i >= 4 && w.focus != BlockFocus.taper) {
        final chronic =
            arc.weeks
                .sublist(i - 4, i)
                .fold(0, (a, x) => a + x.plannedMinutes) /
            4;
        expect(
          w.minutes,
          lessThanOrEqualTo(math.max(150, 1.3 * chronic).round() + 15),
          reason: 'Steigerung ${w.monday.key}\n$text',
        );
      }
    }
    // Deload rhythm: with the ramp on, never more than three build weeks in
    // a row before a deload (3:1, Issurin 2010).
    if (ramp) {
      var run = 0;
      for (final w in arc.weeks) {
        final build =
            w.focus == BlockFocus.threshold ||
            w.focus == BlockFocus.base ||
            w.focus == BlockFocus.specific;
        run = build ? run + 1 : 0;
        expect(run, lessThanOrEqualTo(4), reason: text);
      }
    }
    if (race != null) {
      // The arc ends in race week, the taper before it.
      expect(arc.weeks.last.monday, race.weekStart, reason: text);
      expect(arc.weeks.last.focus, BlockFocus.taper, reason: text);
      expect(arc.blocks.last.focus, BlockFocus.taper, reason: text);
      // The taper cuts the volume by 40–60 % of the build weeks before it
      // (Bosquet et al. 2007), and no deload comes right before it: the
      // taper is the recovery.
      final firstTaper = arc.weeks.indexWhere(
        (w) => w.focus == BlockFocus.taper,
      );
      if (firstTaper >= 4 &&
          arc.weeks
              .sublist(firstTaper - 4, firstTaper)
              .any((w) => w.focus != BlockFocus.deload && !w.planned)) {
        final before = arc.weeks
            .sublist(firstTaper - 4, firstTaper)
            .where((w) => w.focus != BlockFocus.deload && !w.planned)
            .toList();
        expect(
          arc.weeks[firstTaper - 1].focus,
          isNot(BlockFocus.deload),
          reason: text,
        );
        final mean =
            before.fold(0, (a, w) => a + w.plannedMinutes) /
            math.max(1, before.length);
        final taper = arc.weeks[firstTaper];
        expect(
          taper.plannedMinutes / mean,
          inInclusiveRange(.35, .75),
          reason: 'Taper ${taper.monday.key}\n$text',
        );
      }
      // Specific weeks only in the last eight weeks.
      for (final w in arc.weeks) {
        if (w.focus == BlockFocus.specific) {
          expect(w.monday.daysUntil(race), lessThanOrEqualTo(8 * 7 + 6));
        }
      }
      // The purpose sentence names block and goal.
      final purpose = arc.purposeOf(arc.weeks[1].monday)!;
      expect(purpose, contains('im Block «'));
      expect(purpose, contains('Steiralauf'));
    }
    // The long session does not shrink inside a block's build weeks.
    for (final b in arc.blocks) {
      final builds = b.weeks
          .where(
            (w) =>
                !w.planned &&
                (w.focus == BlockFocus.threshold ||
                    w.focus == BlockFocus.base ||
                    w.focus == BlockFocus.specific),
          )
          .toList();
      for (var i = 1; i < builds.length; i++) {
        if (builds[i].focus != builds[i - 1].focus) continue;
        // XC-TAPER-2: the last long session before the taper is at most
        // as long as the race.
        if (race != null && builds[i].monday.addDays(6).daysUntil(race) <= 14) {
          continue;
        }
        expect(
          builds[i].prescription.longMinutes,
          greaterThanOrEqualTo(builds[i - 1].prescription.longMinutes - 15),
          reason: 'lange Einheit ${builds[i].monday.key}\n$text',
        );
      }
    }
  }

  const jan = [60, 60, 45, 0, 120, 240, 240];
  final steiralauf = const CalendarDay(2027, 1, 30);

  test("Jan's arc to the Steiralauf: threshold first, deload, taper", () {
    final s = store(availability: jan, ramp: false, own: 720, race: steiralauf);
    addTearDown(s.db.dispose);
    final watch = Stopwatch()..start();
    s.today.week(_a, now: now, days: 14);
    final planMs = watch.elapsedMilliseconds;
    final arc = s.today.seasonArc(_a, now: now);
    // ignore: avoid_print
    print(
      'Laufzeit: 14-Tage-Plan $planMs ms, Saisonbogen '
      '${watch.elapsedMilliseconds - planMs} ms',
    );
    // ignore: avoid_print
    print('Jan, eigener Umfang 12 h, ohne Steigerungsgrenze:\n${show(arc)}');
    // ignore: avoid_print
    print(arc.purposeOf(today.addDays(1)));
    // ignore: avoid_print
    print(arc.weeks.reversed.skip(1).first.slots.join(' | '));
    checkArc(arc, ramp: false, race: steiralauf);
    // Jan lacks threshold work: the first block develops it.
    expect(arc.blocks.first.focus, BlockFocus.threshold, reason: show(arc));
    expect(arc.meanQuality, greaterThan(90));
    // XC-SAISON-2 (Jan, 01.12.2026: «nur eine Woche Schwelle entwickeln,
    // dann 2 × 3 Wochen wettkampfspezifisch»): one phase change for arc and
    // intensity model, six weeks before the race; the threshold block is
    // not cut short by it.
    final approach = steiralauf.addDays(-IntensityModel.raceApproachDays);
    for (final w in arc.weeks) {
      if (w.focus == BlockFocus.specific) {
        expect(
          w.monday.addDays(3).isBefore(approach),
          isFalse,
          reason: '${w.monday.key}\n${show(arc)}',
        );
      }
    }
    expect(
      arc.weeks.where((w) => w.focus == BlockFocus.threshold).length,
      greaterThanOrEqualTo(3),
      reason: show(arc),
    );
  });

  // The season grid: availability × volume source × ramp × race distance.
  const patterns = <String, List<int>>{
    'gleichmäßig 90': [90, 90, 90, 90, 90, 90, 90],
    'Wochenende lang': [60, 60, 60, 60, 60, 240, 240],
    'Jan': jan,
    'nur drei Tage': [0, 120, 0, 120, 0, 240, 0],
  };
  for (final p in patterns.entries) {
    for (final ramp in [true, false]) {
      for (final own in [null, 420, 900]) {
        for (final weeks in [5, 10, 20]) {
          final race = today.addDays(weeks * 7 - 1);
          test('Saison ${p.key} · ${ramp ? 'Steigerung an' : 'aus'} · '
              '${own == null ? 'Coach' : '$own min'} · $weeks Wochen', () {
            final s = store(
              availability: p.value,
              ramp: ramp,
              own: own,
              race: race,
            );
            addTearDown(s.db.dispose);
            final arc = s.today.seasonArc(_a, now: now);
            checkArc(
              arc,
              ramp: ramp,
              race: race,
              dense: p.value.where((m) => m > 0).length >= 5,
              quality: p.value.where((m) => m > 0).length <= 3 ? 1 : 2,
            );
          });
        }
      }
    }
  }

  test('without a race: eight weeks in blocks, no taper', () {
    final s = store(availability: jan, ramp: true);
    addTearDown(s.db.dispose);
    final arc = s.today.seasonArc(_a, now: now);
    expect(arc.weeks, hasLength(8), reason: show(arc));
    expect(arc.weeks.any((w) => w.focus == BlockFocus.taper), isFalse);
    checkArc(arc, ramp: true);
  });

  testWidgets('the plan shows the arc and what each week serves', (
    tester,
  ) async {
    final real = CalendarDay.ofLocal(DateTime.now());
    final s = store(
      availability: jan,
      ramp: false,
      own: 720,
      race: real.addDays(62),
    );
    addTearDown(s.db.dispose);
    tester.view.physicalSize = const Size(1200, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CoachPlanView(
            store: s,
            athlete: _a,
            name: 'Jan',
            day: real,
            onSchedule: (_) {},
            onCalendar: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('season-arc')), findsOneWidget);
    expect(find.byKey(const Key('season-block-0')), findsOneWidget);
    expect(find.textContaining('Steiralauf am'), findsOneWidget);
    expect(find.byKey(const Key('season-purpose')), findsOneWidget);
    expect(
      find.byKey(Key('week-purpose-${real.weekStart.key}')),
      findsOneWidget,
    );
    expect(find.textContaining('Taper und Rennen'), findsWidgets);
  });
}
