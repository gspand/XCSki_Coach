import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_ski_coach/coach_plan.dart';
import 'package:xc_ski_coach/plan_actual.dart';
import 'package:xc_ski_coach/provider_import.dart';
import 'package:xc_ski_coach/session_analysis.dart';
import 'package:xc_ski_coach/session_review.dart';
import 'package:xc_ski_coach/training_targets.dart';

/// XC-AUSWERTUNG-1: the coach's verdict on one workout.
void main() {
  final start = DateTime(2026, 11, 29, 9);
  final day = CalendarDay.ofLocal(start);
  final session = garminSession({
    'providerActivityId': 'x',
    'title': 'Skating',
    'activityType': 'skate_skiing_ws',
    'startedAt': start.toUtc().toIso8601String(),
    'elapsedTime': 80 * 60,
    'movingTime': 80 * 60,
    'averageHr': 140,
  }, 'a');
  final thresholds = HeartThresholds(
    lt1: 150,
    lt2: 170,
    test: StepTestReference(
      id: 't',
      date: DateTime(2026, 10, 1),
      sport: 'ski',
      lt1Hr: 150,
      lt2Hr: 170,
      lt1Lactate: 2,
      lt2Lactate: 4,
      baselineLactate: 1,
      lt1Load: 0,
      lt2Load: 0,
      unit: '',
      method: 'test',
    ),
  );

  /// One heart-rate sample every 5 s for 80 min from [hr].
  List<SessionPoint> trace(double Function(double minute) hr) => [
    for (var s = 0; s <= 80 * 60; s += 5) SessionPoint(s / 60, hr: hr(s / 60)),
  ];

  PlanDay planned({
    required bool intense,
    TargetPhase? main,
    int minutes = 80,
  }) => PlanDay(
    day: day,
    kind: PlanDayKind.training,
    title: intense ? 'Schwelle 4 × 8 min' : 'Grundlage locker',
    minutes: minutes,
    revision: 1,
    computedFor: day,
    intense: intense,
    targets: main == null
        ? null
        : TrainingTargets(
            phases: [main],
            steering: '',
            deviations: const [],
            sources: const [],
          ),
  );

  SessionDetail detail(
    List<SessionPoint> points, {
    PlanDay? plan,
    HeartThresholds? th,
    int? maxHr,
    NormalizedSession? record,
  }) => SessionDetail(
    session: record ?? session,
    points: points,
    laps: const [],
    maxHr: maxHr,
    lactate: const [],
    thresholds: th ?? thresholds,
    plan: DayPlanActual(
      day: day,
      planned: plan,
      units: [
        TrainingUnit([record ?? session]),
      ],
      state: DayState.done,
      lactate: const [],
    ),
  );

  test('easy plan kept below LT1 is «Ziel erreicht»', () {
    final r = SessionReview.of(
      detail(trace((_) => 135), plan: planned(intense: false)),
      now: start,
    );
    expect(r.verdict, 'Ziel erreicht');
    expect(r.tone, ReviewTone.good);
    expect(r.split!.below / r.split!.total, greaterThan(.99));
  });

  test('easy plan with 30 min between the thresholds is «Zu intensiv»', () {
    final r = SessionReview.of(
      detail(
        trace((m) => m >= 20 && m < 50 ? 160 : 135),
        plan: planned(intense: false),
      ),
      now: start,
    );
    expect(r.verdict, 'Zu intensiv');
    expect(r.tone, ReviewTone.off);
    expect(r.split!.between, closeTo(30 * 60, 10));
  });

  test('threshold plan with the work in the band reaches the goal', () {
    final main = TargetPhase(
      name: 'Intervall',
      minutes: 8,
      repeats: 4,
      band: const TargetBand(hrLow: 158, hrHigh: 168),
    );
    final r = SessionReview.of(
      detail(
        trace((m) {
          final i = m - 15;
          return i >= 0 && i < 44 && i % 11 < 8 ? 163 : 135;
        }),
        plan: planned(intense: true, main: main),
      ),
      now: start,
    );
    expect(r.verdict, 'Ziel erreicht');
    expect(r.tone, ReviewTone.good);
    expect(
      r.findings.map((f) => f.title),
      contains(startsWith('32 min im Zielbereich')),
    );
  });

  // Bike threshold 3 × 10 min led by power (seen 1.12.2026, numbers made
  // up): the pulse drifts above the band at the planned watts. The plan
  // lowers the power only above band + 5 bpm, so the review must not call
  // this «Etwas zu hart».
  group('power-led threshold intervals', () {
    final bike = garminSession({
      'providerActivityId': 'b',
      'title': 'Rolle',
      'activityType': 'indoor_cycling',
      'startedAt': start.toUtc().toIso8601String(),
      'elapsedTime': 80 * 60,
      'movingTime': 80 * 60,
      'averageHr': 150,
    }, 'a');
    final main = TargetPhase(
      name: 'Intervall',
      minutes: 10,
      repeats: 3,
      band: const TargetBand(
        hrLow: 162,
        hrHigh: 167,
        wattLow: 190,
        wattHigh: 200,
      ),
    );
    double minuteIn(double m) => (m - 10) % 13;
    bool working(double m) => m >= 10 && m < 49 && minuteIn(m) < 10;
    List<SessionPoint> ride(double Function(double minute) drift) => [
      for (var s = 0; s <= 80 * 60; s += 5)
        SessionPoint(
          s / 60,
          hr: working(s / 60) ? drift(s / 60) : 125,
          power: working(s / 60) ? 195 : 90,
        ),
    ];

    test('drift inside the plan tolerance sets the stimulus', () {
      final r = SessionReview.of(
        detail(
          // 163 → 171 bpm over each interval.
          ride((m) => 163 + 8 * minuteIn(m) / 10),
          plan: planned(intense: true, main: main),
          record: bike,
        ),
        now: start,
      );
      expect(r.verdict, 'Ziel erreicht');
      expect(
        r.findings.map((f) => f.title),
        isNot(contains(contains('über dem Bereich'))),
      );
      expect(
        r.findings.where((f) => f.tone == ReviewTone.info).map((f) => f.title),
        contains(contains('unter 172 bpm')),
      );
    });

    test('no tolerance when the watts were above the band', () {
      final over = [
        for (final p in ride((_) => 170))
          SessionPoint(
            p.minute,
            hr: p.hr,
            power: (p.power ?? 0) > 100 ? 230 : 90,
          ),
      ];
      final r = SessionReview.of(
        detail(
          over,
          plan: planned(intense: true, main: main),
          record: bike,
        ),
        now: start,
      );
      expect(r.verdict, 'Etwas zu hart');
    });

    test('pulse beyond the tolerance is still «Etwas zu hart»', () {
      final r = SessionReview.of(
        detail(
          ride((_) => 178),
          plan: planned(intense: true, main: main),
          record: bike,
        ),
        now: start,
      );
      expect(r.verdict, 'Etwas zu hart');
      expect(r.findings.map((f) => f.title), contains(contains('(> 172 bpm)')));
    });
  });

  test('heart rate above 220 bpm is a sensor outlier and ignored', () {
    final r = SessionReview.of(
      detail(trace((m) => m < 20 ? 240 : 135), plan: planned(intense: false)),
      now: start,
    );
    expect(r.split!.above, 0);
    expect(r.verdict, 'Ziel erreicht');
  });

  test('without a plan the session is described, not graded', () {
    final r = SessionReview.of(
      detail(trace((m) => m < 30 ? 175 : 135)),
      now: start,
    );
    expect(r.verdict, 'Ohne Plan');
    expect(r.tone, ReviewTone.info);
    expect(r.headline, startsWith('Hochintensiver Reiz'));
  });

  test('without heart-rate references there is no «Ziel erreicht»', () {
    final r = SessionReview.of(
      SessionDetail(
        session: session,
        points: const [],
        laps: const [],
        maxHr: null,
        lactate: const [],
        plan: DayPlanActual(
          day: day,
          planned: planned(intense: false),
          units: [
            TrainingUnit([session]),
          ],
          state: DayState.done,
          lactate: const [],
        ),
      ),
      now: start,
    );
    expect(r.split, isNull);
    expect(r.verdict, 'Durchgeführt');
    expect(
      r.findings.map((f) => f.title),
      contains('Intensität nicht einzuordnen'),
    );
  });

  test('without own thresholds the HFmax zones set the borders', () {
    final r = SessionReview.of(
      SessionDetail(
        session: session,
        points: trace((_) => 140),
        laps: const [],
        maxHr: 190,
        lactate: const [],
        plan: null,
      ),
      now: start,
    );
    expect(r.split!.personal, isFalse);
    expect(r.split!.lt1, (190 * .82).round());
  });
}
