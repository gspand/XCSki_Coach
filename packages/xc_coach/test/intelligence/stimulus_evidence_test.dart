import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/load/load_calculator.dart';
import 'package:xc_coach/intelligence/load/stimulus_models.dart';
import 'package:xc_coach/intelligence/xc_athlete_state/stimulus_history_state.dart';

// Software-Test: Herkunft der Intensitätsaussage je Reiz. Die
// Klassifikationsschwellen bleiben unverändert (Z5 ≥ 5 min, RPE ≥ 8,5,
// mittlere HF ≥ 85 % HFmax, Leistung ≥ 105 % der DP-Schwelle).

NormalizedSession _session({
  String title = 'Einheit',
  XcModality modality = XcModality.running,
  double? hr,
  double? rpe,
  Map<String, int> zones = const {},
  double? intervalWatt,
  double? sessionWatt,
}) => NormalizedSession(
  id: 's',
  athleteId: 'a',
  source: NormalizedSessionSource.manual,
  sourceId: 's',
  startedAtUtcUs: DateTime.utc(2026, 11, 20, 8).microsecondsSinceEpoch,
  durationSeconds: 2700,
  movingTimeSeconds: 2700,
  modality: modality,
  isIndoor: false,
  title: title,
  internalMetrics: SessionInternalMetrics(
    averageHeartRateBpm: hr,
    rpe: rpe,
    timeInHrZonesSeconds: zones,
  ),
  externalMetrics: SessionExternalMetrics(
    intervalAveragePowerWatt: intervalWatt,
    sessionAveragePowerWatt: sessionWatt,
  ),
);

TrainingStimulus? _of(StimulusLedger l, StimulusType t) =>
    l.stimuli.where((s) => s.type == t).firstOrNull;

void main() {
  const calc = LoadCalculator();
  const physiology = AthletePhysiology(maxHeartRateBpm: 190);

  test('Zone-5-Zeit: VO2max sensorgemessen über Herzfrequenz', () {
    final l = calc.calculateStimuli(
      _session(hr: 165, zones: const {'z5': 600}),
      physiology: physiology,
    );
    final s = _of(l, StimulusType.vo2max)!;
    expect(s.sources, {StimulusEvidenceSource.heartRate});
    expect(s.sensorMeasured, isTrue);
  });

  test(
    'RPE 9 und Titel «Intervall» ohne Sensor: intensiv, nicht sensorgemessen',
    () {
      final l = calc.calculateStimuli(
        _session(title: 'Intervall 5x4', rpe: 9),
        physiology: physiology,
      );
      final s = _of(l, StimulusType.vo2max)!;
      expect(s.sources, {StimulusEvidenceSource.selfReport});
      expect(s.sensorMeasured, isFalse);
      expect(s.evidence, contains('nicht sensorgemessen'));
    },
  );

  test(
    'RPE 9 mit Intervallleistung: Struktur aus Leistung, Intensität aus RPE',
    () {
      final l = calc.calculateStimuli(
        _session(rpe: 9, intervalWatt: 250),
        physiology: physiology,
      );
      final s = _of(l, StimulusType.vo2max)!;
      expect(s.sources, {
        StimulusEvidenceSource.selfReport,
        StimulusEvidenceSource.powerIntervals,
      });
      expect(s.sensorMeasured, isFalse);
    },
  );

  test('Titel «Intervall» ohne RPE und ohne Sensor: kein intensiver Reiz', () {
    final l = calc.calculateStimuli(
      _session(title: 'Intervall 5x4'),
      physiology: physiology,
    );
    expect(_of(l, StimulusType.vo2max), isNull);
    expect(_of(l, StimulusType.threshold), isNull);
  });

  test('hohe mittlere HF: Schwelle sensorgemessen über Herzfrequenz', () {
    final l = calc.calculateStimuli(_session(hr: 168), physiology: physiology);
    final s = _of(l, StimulusType.threshold)!;
    expect(s.sources, {StimulusEvidenceSource.heartRate});
    expect(s.sensorMeasured, isTrue);
  });

  test(
    'Doppelstock-Leistung über der Schwelle: sensorgemessen über Leistung',
    () {
      final l = calc.calculateStimuli(
        _session(modality: XcModality.ercolinaDoublePoling, sessionWatt: 260),
        physiology: const AthletePhysiology(
          sportSpecificThresholdPowerWatt: {
            XcModality.ercolinaDoublePoling: 220,
          },
        ),
      );
      final s = _of(l, StimulusType.doublePolingPower)!;
      expect(s.sources, {StimulusEvidenceSource.power});
      expect(s.sensorMeasured, isTrue);
    },
  );

  test('Herkunft übersteht JSON in Reiz und Reizhistorie', () {
    const stim = TrainingStimulus(
      type: StimulusType.vo2max,
      modality: XcModality.running,
      evidence: 'x',
      confidence: 0.85,
      sources: {StimulusEvidenceSource.selfReport},
    );
    expect(TrainingStimulus.fromJson(stim.toJson()).sources, stim.sources);
    const entry = StimulusHistoryEntry(
      type: StimulusType.vo2max,
      recentSessionIds: ['s1'],
      recentSessionSources: {
        's1': {
          StimulusEvidenceSource.heartRate,
          StimulusEvidenceSource.selfReport,
        },
      },
    );
    expect(
      StimulusHistoryEntry.fromJson(entry.toJson()).recentSessionSources,
      entry.recentSessionSources,
    );
  });
}
