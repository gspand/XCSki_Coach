import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/normalized_session_stream_analysis.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/load/load_calculator.dart';
import 'package:xc_coach/intelligence/xc_athlete_state/xc_athlete_state_builder.dart';
import 'package:xc_coach/intelligence/xc_athlete_state/elite_analysis_state.dart';

// XC-FORM-1: Fitness, Ermüdung und Form aus dem Trainingsprotokoll.
// Synthetische Werte, keine echten Athletendaten.

const _athlete = 'form_model_test';
const _physiology = AthletePhysiologyState(
  maxHeartRateBpm: 190,
  restingHeartRateBpm: 50,
);

NormalizedSession _session(
  String id,
  DateTime at,
  int minutes, {
  double? hr,
  int? movingMinutes,
  XcModality modality = XcModality.cycling,
  NormalizedSessionSource source = NormalizedSessionSource.garmin,
  Map<int, int>? histogram,
}) => NormalizedSession(
  id: id,
  athleteId: _athlete,
  source: source,
  sourceId: id,
  startedAtUtcUs: at.microsecondsSinceEpoch,
  durationSeconds: minutes * 60,
  movingTimeSeconds: (movingMinutes ?? minutes) * 60,
  modality: modality,
  isIndoor: false,
  title: id,
  internalMetrics: SessionInternalMetrics(averageHeartRateBpm: hr),
  rawMetadata: histogram == null
      ? const {}
      : {
          normalizedStreamFeaturesKey: {
            heartRateSecondsByBpmKey: {
              for (final e in histogram.entries) '${e.key}': e.value,
            },
          },
        },
);

double _banister(double minutes, double hr) {
  final d = (hr - 50) / (190 - 50);
  return minutes * d * 0.64 * math.exp(1.92 * d);
}

void main() {
  const builder = XCAthleteStateBuilder();
  const calculator = LoadCalculator();
  const physiology = AthletePhysiology(
    maxHeartRateBpm: 190,
    restingHeartRateBpm: 50,
  );
  final asOf = DateTime(2026, 11, 28, 20).toUtc();
  DateTime daysAgo(int d) => DateTime(2026, 11, 28 - d, 9).toUtc();

  group('Tage ohne Einheit', () {
    // Viel Last vor 60–31 Tagen, danach 30 Tage nichts.
    final sessions = [
      for (var d = 60; d > 30; d--) _session('s$d', daysAgo(d), 120, hr: 150),
    ];

    test('lassen Fitness und Ermüdung abklingen, wenn die Uhr alles sieht', () {
      final state = builder.buildState(
        athleteId: _athlete,
        asOf: asOf,
        sessions: sessions,
        physiology: _physiology,
        hasCompleteTrainingHistory: true,
        completeTrainingHistoryThrough: asOf,
      );
      final series = state.trainingLoad.banisterTrimpSeries!.states;
      final peak = series.firstWhere(
        (s) => s.date.month == 10 && s.date.day == 28,
      );
      final last = series.last;
      // 30 Tage Abklingen: Fitness e^(-30/42) ≈ 0,49, Ermüdung e^(-30/7).
      expect(last.chronicLoad / peak.chronicLoad, closeTo(0.49, 0.03));
      expect(last.acuteLoad, lessThan(peak.acuteLoad * 0.02));
    });

    test('Training ohne Uhr hält die Fitness als Schätzung', () {
      final state = builder.buildState(
        athleteId: _athlete,
        asOf: asOf,
        sessions: sessions,
        physiology: _physiology,
        hasCompleteTrainingHistory: true,
        completeTrainingHistoryThrough: asOf,
        untrackedMinutesByDay: {
          for (var d = 30; d >= 1; d--) DateTime(2026, 11, 28 - d): 120,
        },
      );
      final load = state.trainingLoad;
      final series = load.banisterTrimpSeries!.states;
      final peak = series.firstWhere(
        (s) => s.date.month == 10 && s.date.day == 28,
      );
      // Gleiche Minuten mit dem persönlichen TRIMP/min: Die Fitness wächst
      // weiter statt abzuklingen.
      expect(
        series[series.length - 2].chronicLoad,
        greaterThan(peak.chronicLoad),
      );
      expect(load.imputedTrimpDays28d, greaterThan(20));
    });

    test('ohne vollständiges Protokoll bleiben sie unbekannt', () {
      final state = builder.buildState(
        athleteId: _athlete,
        asOf: asOf,
        sessions: sessions,
        physiology: _physiology,
      );
      expect(
        state.trainingLoad.banisterTrimpSeries!.states.last.isUnknownDay,
        isTrue,
      );
    });
  });

  group('Last je Einheit', () {
    test('Rolle mit 0 Bewegungsminuten zählt mit der Aufzeichnungsdauer', () {
      final load = calculator.calculateLoad(
        _session('rolle', daysAgo(1), 60, hr: 135, movingMinutes: 0),
        physiology: physiology,
      );
      expect(load.internal.trimpBanister, closeTo(_banister(60, 135), 1e-6));
      expect(
        loadDurationMinutes(
          _session('rolle', daysAgo(1), 60, hr: 135, movingMinutes: 0),
        ),
        60,
      );
    });

    test('HF-Histogramm gewichtet Intervalle je Sekunde', () {
      // 30 min bei 120 und 30 min bei 176: Mittel 148.
      final session = _session(
        'intervalle',
        daysAgo(1),
        60,
        hr: 148,
        histogram: {120: 1800, 176: 1800},
      );
      final load = calculator.calculateLoad(session, physiology: physiology);
      final expected = _banister(30, 120) + _banister(30, 176);
      expect(load.internal.trimpBanister, closeTo(expected, 1e-6));
      // Der Mittelwert-TRIMP unterschätzt die Einheit.
      expect(_banister(60, 148), lessThan(expected * 0.95));
    });

    test('Artefakte über 220 bpm zählen im Histogramm nicht', () {
      final session = _session(
        'artefakt',
        daysAgo(1),
        60,
        hr: 140,
        histogram: {140: 3540, 250: 60},
      );
      final load = calculator.calculateLoad(session, physiology: physiology);
      expect(load.internal.trimpBanister, closeTo(_banister(60, 140), 1e-6));
    });

    test('Einheit ohne HF neben Einheit mit HF zählt am selben Tag mit', () {
      final sessions = [
        for (final d in [20, 15, 10])
          _session('rad$d', daysAgo(d), 60, hr: 140),
        _session('rad', daysAgo(2), 60, hr: 140),
        // Sportart ohne eigene HF-Referenz: Median über alle Sportarten.
        _session(
          'lauf',
          daysAgo(2).add(const Duration(hours: 5)),
          30,
          modality: XcModality.running,
        ),
      ];
      final state = builder.buildState(
        athleteId: _athlete,
        asOf: asOf,
        sessions: sessions,
        physiology: _physiology,
      );
      final day = state.trainingLoad.banisterTrimpSeries!.states.firstWhere(
        (s) => s.date.month == 11 && s.date.day == 26,
      );
      expect(day.dailyLoad, closeTo(_banister(90, 140), 1e-6));
    });
  });
}
