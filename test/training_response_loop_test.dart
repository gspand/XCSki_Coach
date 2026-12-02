// XC-REAKTION-1 im echten Planer: Dieselben Trainingsdaten, nur die
// gemessene Erholungsreaktion unterscheidet sich. Lernt der Coach eine
// anhaltend gesenkte HRV nach intensiven Tagen, ändert sich der Plan
// kausal – und nur für diesen Athleten.
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/platform.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_coach/intelligence/response/training_response.dart';
import 'package:xc_coach/intelligence/xc_athlete_state/subjective_readiness_state.dart';
import 'package:xc_ski_coach/coach_store.dart';

const _jan = 'own-athlete';
const _karina = 'karina-puercher';

void main() {
  final now = DateTime(2026, 11, 26, 8);
  final today = CalendarDay.ofLocal(now);
  // Letzter echter intensiver Tag: drei Tage vor heute.
  final lastHard = today.addDays(-3);

  NormalizedSession session(
    String id,
    CalendarDay d,
    int minutes,
    double hr, {
    Map<String, int> zones = const {},
  }) => NormalizedSession(
    id: id,
    athleteId: _jan,
    source: NormalizedSessionSource.manual,
    sourceId: id,
    startedAtUtcUs: DateTime(
      d.year,
      d.month,
      d.day,
      7,
    ).toUtc().microsecondsSinceEpoch,
    durationSeconds: minutes * 60,
    movingTimeSeconds: minutes * 60,
    modality: XcModality.running,
    isIndoor: false,
    title: id,
    internalMetrics: SessionInternalMetrics(
      averageHeartRateBpm: hr,
      peakHeartRateBpm: (hr + 12).round(),
      timeInHrZonesSeconds: zones,
    ),
  );

  /// 120 Tage Historie: jeden 7. Tag intensiv (HF-Zone 5), sonst 40 min
  /// locker. [slowRecovery]: HRV am nächsten und übernächsten Morgen nach
  /// intensiven Tagen deutlich unter der Basis.
  /// [tonight]: this morning's HRV against the usual 60 ms; null: no
  /// measurement last night (XC-ERHOLUNG-3).
  /// [hardAgo]: days since the last hard session; [pulse]: resting pulse
  /// series instead of HRV (today's value last); [checkIn]: today's
  /// check-in.
  CoachStore build({
    required bool slowRecovery,
    double? tonight = 1.0,
    int hardAgo = 3,
    bool hrv = true,
    double? pulseToday,
    SubjectiveReadinessState? checkIn,
    double? rideHrYesterday,
  }) {
    final s = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
    final us = now.microsecondsSinceEpoch;
    for (final a in [_jan, _karina]) {
      s.goals.saveAvailability(
        WeeklyAvailability([
          for (var weekday = 1; weekday <= 7; weekday++)
            WeekdayAvailability(
              weekday: weekday,
              minutes: 60,
              modalities: {
                TrainingModality.running,
                TrainingModality.bikeIndoor,
              },
            ),
        ]),
        organizationId: organization,
        athleteId: a,
        nowUtcUs: us,
      );
    }
    s.goals.saveGoal(
      TrainingGoal(
        name: 'Steiralauf',
        day: today.addDays(65),
        modality: TrainingModality.skiSkating,
        distanceKm: 50,
        targetSeconds: 8100,
      ),
      id: 'goal',
      organizationId: organization,
      athleteId: _jan,
      nowUtcUs: us,
    );
    s.platform.recordAttribute(
      id: 'hfmax',
      athleteId: _jan,
      attribute: AthleteAttribute.maxHeartRateBpm,
      value: 190,
      unit: 'bpm',
      effectiveFromUtcUs: DateTime(2026, 1, 1).microsecondsSinceEpoch,
      recordedAtUtcUs: us,
    );
    final hard = <CalendarDay>{
      for (var k = 0; k < 17; k++) today.addDays(-hardAgo).addDays(-7 * k),
    };
    for (var i = 1; i <= 120; i++) {
      final d = today.addDays(-i);
      // Yesterday was a rest day: after six training days in a row today
      // would be one (XC-WOCHE-1 applies to today since the audit).
      if (i == 1) continue;
      // With yesterday's ride the rest day moves to before the last hard
      // session.
      if (rideHrYesterday != null && i == hardAgo + 1) continue;
      s.storage.saveNormalizedSession(
        hard.contains(d)
            ? session(
                'hard${d.key}',
                d,
                45,
                172,
                zones: const {'z3': 600, 'z4': 600, 'z5': 1200},
              )
            : session('easy${d.key}', d, 40, 135),
        nowUtcUs: us,
      );
    }
    // XC-HRV-2: easy indoor rides with power every third day, heart rate
    // rising 0.4 bpm per watt; yesterday's ride at 150 W with the given
    // heart rate.
    if (rideHrYesterday != null) {
      for (var i = 1; i <= 42; i++) {
        final d = today.addDays(-i);
        if (i != 1 &&
            (i % 3 != 0 || hard.contains(d) || i == hardAgo + 1)) {
          continue;
        }
        final watts = i == 1 ? 150.0 : 130.0 + 10 * (i % 4);
        final hr = i == 1 ? rideHrYesterday : 70 + 0.4 * watts + (i % 2) - 0.5;
        s.storage.saveNormalizedSession(
          NormalizedSession(
            id: 'ride${d.key}',
            athleteId: _jan,
            source: NormalizedSessionSource.manual,
            sourceId: 'ride${d.key}',
            startedAtUtcUs: DateTime(
              d.year,
              d.month,
              d.day,
              17,
            ).toUtc().microsecondsSinceEpoch,
            durationSeconds: 3600,
            movingTimeSeconds: 3600,
            modality: XcModality.cycling,
            isIndoor: true,
            title: 'ride',
            externalMetrics: SessionExternalMetrics(averagePowerWatt: watts),
            internalMetrics: SessionInternalMetrics(averageHeartRateBpm: hr),
          ),
          nowUtcUs: us,
        );
      }
    }
    if (checkIn != null) {
      s.storage.saveCheckIn(
        athleteId: _jan,
        readiness: checkIn,
        recordedAtUtcUs: now.microsecondsSinceEpoch,
      );
    }
    if (pulseToday != null) {
      for (var i = 0; i <= 28; i++) {
        final d = today.addDays(-i);
        s.platform.setAppState(
          key: 'xc.personal.$_jan.day.${d.key}.summary',
          value: jsonEncode({
            'restingHeartRate': i == 0 ? pulseToday : 48 + (i % 3) - 1,
          }),
          nowUtcUs: us,
        );
      }
    }
    for (var i = 0; i <= 120; i++) {
      final d = today.addDays(-i);
      if (!hrv) break;
      if (i == 0 && tonight == null) continue;
      final factor = i == 0
          ? tonight!
          : !slowRecovery
          ? 1.0
          : hard.contains(d.addDays(-1))
          ? 0.8
          : hard.contains(d.addDays(-2))
          ? 0.85
          : 1.0;
      s.platform.setAppState(
        key: 'xc.personal.$_jan.day.${d.key}.hrv',
        value: jsonEncode({
          'hrvSummary': {
            'lastNightAvg': (60 * math.exp(0.08 * math.sin(i * 1.7)) * factor)
                .roundToDouble(),
          },
        }),
        nowUtcUs: us,
      );
    }
    return s;
  }

  List<String> karinaPlan(CoachStore s) => [
    for (final d in s.today.week(_karina, now: now, days: 14))
      '${d.day.key} ${d.minutes} ${d.reason}',
  ];

  test('slow recovery after hard days is learned and changes the plan', () {
    final fast = build(slowRecovery: false);
    // Without a measurement last night the learned spacing holds.
    final slow = build(slowRecovery: true, tonight: null);
    addTearDown(fast.db.dispose);
    addTearDown(slow.db.dispose);

    final learnedFast = fast.today.responseProfile(_jan, now: now);
    final learnedSlow = slow.today.responseProfile(_jan, now: now);
    final lag2 = learnedSlow.of(ResponseCategory.intense, 2)!;
    expect(lag2.n, greaterThanOrEqualTo(TrainingResponseModel.minimumN));
    expect(lag2.verdict, ResponseVerdict.costly);
    expect(learnedSlow.intenseNeedsThirdEasyDay, isTrue);
    expect(learnedFast.intenseNeedsThirdEasyDay, isFalse);
    expect(
      learnedFast.of(ResponseCategory.intense, 2)!.verdict,
      isNot(ResponseVerdict.costly),
    );

    // Heute ist der dritte Tag nach dem letzten echten intensiven Tag.
    final slowWeek = slow.today.week(_jan, now: now, days: 14);
    final fastWeek = fast.today.week(_jan, now: now, days: 14);
    final slowToday = slowWeek.first.decision!;
    expect(slowToday.backwardTrace['Wochenplanung'], contains('XC-REAKTION-1'));
    expect(
      slowToday.backwardTrace['Wochenplanung'],
      contains('Ohne HRV, Ruhepuls, Check-in von heute oder eine lockere'),
    );
    expect(slowWeek.first.isIntense, isFalse);
    expect(
      fastWeek.first.decision?.backwardTrace['Wochenplanung'] ?? '',
      isNot(contains('XC-REAKTION-1')),
    );

    // Im gelernten Plan liegen zwischen intensiven Tagen (echte und
    // geplante) mindestens drei lockere Tage.
    final intense = [
      lastHard,
      for (final d in slowWeek)
        if (d.isIntense) d.day,
    ];
    for (var i = 1; i < intense.length; i++) {
      expect(
        intense[i - 1].daysUntil(intense[i]),
        greaterThanOrEqualTo(4),
        reason: '${intense[i - 1].key} → ${intense[i].key}',
      );
    }
    expect([
      for (final d in fastWeek)
        if (d.reason.contains('XC-REAKTION-1')) d,
    ], isEmpty);
  });

  // XC-ERHOLUNG-3 (Jan, 30.11.2026: «ist eine fixe Tage Regel gut? sollten
  // wir nicht auf die Erholungsdaten schauen?»): the learned third easy day
  // is the planning assumption; this morning's data decide.
  test('a recovered night releases the hard day after two easy days', () {
    final s = build(slowRecovery: true);
    addTearDown(s.db.dispose);
    expect(
      s.today.responseProfile(_jan, now: now).intenseNeedsThirdEasyDay,
      isTrue,
    );
    final week = s.today.week(_jan, now: now, days: 14);
    final first = week.first;
    expect(first.isIntense, isTrue, reason: first.reason);
    expect(first.slot?.reason, contains('Heute freigegeben'));
    // One visible sentence says why.
    expect(first.reason, startsWith('Heute freigegeben: Nach 2 lockeren'));
    // The next hard day keeps the athlete's own spacing from today on.
    final intense = [
      for (final d in week)
        if (d.isIntense) d.day,
    ];
    for (var i = 1; i < intense.length; i++) {
      expect(
        intense[i - 1].daysUntil(intense[i]),
        greaterThanOrEqualTo(4),
        reason: '${intense[i - 1].key} → ${intense[i].key}',
      );
    }
  });

  // XC-HRV-1: the morning steers the hard session for every athlete.
  test('HRV ready: one easy day since the last hard one is enough', () {
    final s = build(slowRecovery: false, hardAgo: 2);
    addTearDown(s.db.dispose);
    final first = s.today.week(_jan, now: now, days: 14).first;
    expect(first.isIntense, isTrue, reason: first.reason);
    expect(first.reason, startsWith('Heute freigegeben: Nach einem lockeren'));
    expect(first.reason, contains('HRV'));
    // Without a measurement last night the planned spacing holds.
    final none = build(slowRecovery: false, hardAgo: 2, tonight: null);
    addTearDown(none.db.dispose);
    expect(none.today.week(_jan, now: now, days: 14).first.isIntense, isFalse);
  });

  test('without HRV the resting pulse steers, then the check-in', () {
    final calm = build(
      slowRecovery: false,
      hardAgo: 2,
      hrv: false,
      pulseToday: 48,
    );
    addTearDown(calm.db.dispose);
    final day = calm.today.week(_jan, now: now, days: 14).first;
    expect(day.isIntense, isTrue, reason: day.reason);
    expect(day.reason, contains('Ohne HRV steuert dein Ruhepuls'));

    final high = build(
      slowRecovery: false,
      hardAgo: 3,
      hrv: false,
      pulseToday: 56,
    );
    addTearDown(high.db.dispose);
    final held = high.today.week(_jan, now: now, days: 14).first;
    expect(held.isIntense, isFalse, reason: held.reason);
    expect(held.reason, startsWith('Heute locker: Dein Ruhepuls'));

    // No watch values at all (Karina): the morning check-in.
    final good = build(
      slowRecovery: false,
      hardAgo: 2,
      hrv: false,
      checkIn: SubjectiveReadinessState(
        perceivedRecovery: 8,
        legSoreness: 2,
        sleepQuality: 8,
        recordedAt: now.toUtc(),
      ),
    );
    addTearDown(good.db.dispose);
    final g = good.today.week(_jan, now: now, days: 14).first;
    expect(g.isIntense, isTrue, reason: g.reason);
    expect(g.reason, contains('Ohne Uhrwerte steuert dein Check-in'));

    final tired = build(
      slowRecovery: false,
      hardAgo: 3,
      hrv: false,
      checkIn: SubjectiveReadinessState(
        perceivedRecovery: 3,
        legSoreness: 8,
        recordedAt: now.toUtc(),
      ),
    );
    addTearDown(tired.db.dispose);
    final t = tired.today.week(_jan, now: now, days: 14).first;
    expect(t.isIntense, isFalse, reason: t.reason);
    expect(t.reason, startsWith('Heute locker: Dein Check-in'));

    // XC-HRV-2: no morning values, but yesterday's easy ride with power.
    final ride = build(
      slowRecovery: false,
      hardAgo: 2,
      hrv: false,
      rideHrYesterday: 130,
    );
    addTearDown(ride.db.dispose);
    final r = ride.today.week(_jan, now: now, days: 14).first;
    expect(r.isIntense, isTrue, reason: r.reason);
    expect(r.reason, contains('steuert dein Puls bei gleicher Leistung'));
    expect(r.reason, contains('130 bpm bei 150 W, sonst 130'));

    final strained = build(
      slowRecovery: false,
      hardAgo: 2,
      hrv: false,
      rideHrYesterday: 139,
    );
    addTearDown(strained.db.dispose);
    final st = strained.today.week(_jan, now: now, days: 14).first;
    expect(st.isIntense, isFalse, reason: st.reason);
    expect(st.reason, startsWith('Heute locker: Dein Puls lag gestern'));

    // Nothing at all: the planned spacing, two easy days.
    final plain = build(slowRecovery: false, hardAgo: 2, hrv: false);
    addTearDown(plain.db.dispose);
    expect(plain.today.week(_jan, now: now, days: 14).first.isIntense, isFalse);
  });

  test('a low night keeps the third easy day and says why', () {
    final s = build(slowRecovery: true, tonight: 0.7);
    addTearDown(s.db.dispose);
    final first = s.today.week(_jan, now: now, days: 14).first;
    expect(first.isIntense, isFalse);
    // XC-HRV-1: a night below the normal range holds the hard session,
    // and the day names the signal.
    expect(first.reason, startsWith('Heute locker: Deine HRV liegt unter'));
  });

  test('the learned response is persisted per athlete and does not leak', () {
    final s = build(slowRecovery: false);
    addTearDown(s.db.dispose);
    final karinaBefore = karinaPlan(s);

    final slow = build(slowRecovery: true);
    addTearDown(slow.db.dispose);
    expect(
      karinaPlan(slow),
      karinaBefore,
      reason: 'Jans Erholungsreaktion ändert Karinas Plan nicht',
    );
    expect(slow.today.responseProfile(_karina, now: now).nights, 0);

    final snap = slow.model.evaluate(_jan, now: now);
    final response = (snap.document['response'] as Map).cast<String, dynamic>();
    expect(response['intenseNeedsThirdEasyDay'], isTrue);
    expect(response['rule'], 'XC-REAKTION-1');
    final stored = slow.db.raw.select(
      "SELECT COUNT(*) AS n FROM athlete_model_snapshot "
      "WHERE athlete_id = ? AND document LIKE '%XC-REAKTION-1%'",
      [_jan],
    );
    expect(stored.single['n'], greaterThanOrEqualTo(1));
    final karina = slow.model.evaluate(_karina, now: now);
    expect(
      (karina.document['response'] as Map)['intenseNeedsThirdEasyDay'],
      isFalse,
    );
  });

  test('a new night updates what the coach has learned', () {
    final s = build(slowRecovery: true);
    addTearDown(s.db.dispose);
    final before = s.today.responseProfile(_jan, now: now);
    // Neuer Tag mit neuer Nacht: Der Datenstand ändert sich, der Coach
    // rechnet die Reaktion neu (nicht aus dem Speicher des Vortags).
    final tomorrow = now.add(const Duration(days: 1));
    s.platform.setAppState(
      key: 'xc.personal.$_jan.day.${today.addDays(1).key}.hrv',
      value: jsonEncode({
        'hrvSummary': {'lastNightAvg': 61.0},
      }),
      nowUtcUs: now.microsecondsSinceEpoch,
    );
    final after = s.today.responseProfile(_jan, now: tomorrow);
    expect(after.nights, before.nights + 1);
    expect(after.to, today.addDays(1));
  });
}
