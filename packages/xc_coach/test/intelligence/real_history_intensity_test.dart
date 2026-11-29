// Hard sessions in real Garmin data (replay 29.11.2026): five years without a
// single detected hard day, because the history has no provider zones and
// the HR samples of the FIT import were dropped.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/database/coach_storage_repository.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/normalized_session_stream_analysis.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/load/load_calculator.dart';
import 'package:xc_coach/intelligence/load/stimulus_models.dart';

const hrMax = AthletePhysiology(maxHeartRateBpm: 196);

NormalizedSession session({
  required int minutes,
  double? mean,
  int? peak,
  Map<String, dynamic> raw = const {},
}) => NormalizedSession(
  id: 'g',
  athleteId: 'a',
  source: NormalizedSessionSource.garmin,
  sourceId: 'g',
  startedAtUtcUs: DateTime.utc(2026, 11, 20, 9).microsecondsSinceEpoch,
  durationSeconds: minutes * 60,
  movingTimeSeconds: minutes * 60,
  modality: XcModality.running,
  technique: XcTechnique.unknown,
  isIndoor: false,
  title: 'Lauf',
  internalMetrics: SessionInternalMetrics(
    averageHeartRateBpm: mean,
    peakHeartRateBpm: peak,
  ),
  rawMetadata: raw,
);

/// 15 min easy at 130, 5 × 4 min at 182 with 3 min at 140, 10 min at 125.
Map<String, dynamic> garminIntervals() {
  final start = DateTime.utc(2026, 11, 20, 9);
  final samples = <Map<String, dynamic>>[];
  var t = 0;
  void block(int minutes, int hr) {
    for (var i = 0; i < minutes * 60; i += 5) {
      samples.add({
        'timestamp': start.add(Duration(seconds: t)).toIso8601String(),
        'heartRate': hr,
      });
      t += 5;
    }
  }

  block(15, 130);
  for (var r = 0; r < 5; r++) {
    block(4, 182);
    block(3, 140);
  }
  block(10, 125);
  return {
    'garmin': {'samples': samples},
  };
}

void main() {
  const calc = LoadCalculator();

  test('Garmin HR samples give a histogram and a hard stimulus', () {
    final full = session(minutes: 60, mean: 148, peak: 184, raw: garminIntervals());
    final compact = NormalizedSession.fromJson(
      compactNormalizedSessionForAnalysis(full.toJson()),
    );
    expect(compact.rawMetadata.containsKey('garmin'), isFalse);
    final zones = heartRateZonesFromStreamFeatures(
      compact.rawMetadata[normalizedStreamFeaturesKey],
      maxHeartRateBpm: 196,
    );
    // 182 bpm = 92.9 % HFmax: Z5; 20 min of it.
    expect((zones['z5'] ?? 0) ~/ 60, inInclusiveRange(19, 20));
    final l = calc.calculateStimuli(compact, physiology: hrMax);
    expect(l.hasStimulus(StimulusType.vo2max), isTrue);
  });

  test('without an individual HFmax the histogram is not used', () {
    final compact = NormalizedSession.fromJson(
      compactNormalizedSessionForAnalysis(
        session(minutes: 60, mean: 148, peak: 184, raw: garminIntervals()).toJson(),
      ),
    );
    final l = calc.calculateStimuli(
      compact,
      physiology: hrMax,
      allowGenericHeartRateReference: false,
    );
    expect(l.hasStimulus(StimulusType.vo2max), isFalse);
    expect(l.hasStimulus(StimulusType.threshold), isFalse);
  });

  test('only mean and peak HR: interval session is an estimated threshold', () {
    final l = calc.calculateStimuli(
      session(minutes: 60, mean: 156, peak: 184),
      physiology: hrMax,
    );
    final t = l.stimuliOfType(StimulusType.threshold);
    expect(t, hasLength(1));
    expect(t.first.confidence, lessThan(.7));
    expect(t.first.evidence, contains('Geschätzt'));
    expect(l.hasStimulus(StimulusType.vo2max), isFalse);
  });

  test('only mean and peak HR: easy sessions stay easy', () {
    // Easy run, Jan's real values (Ø 126–134).
    expect(
      calc
          .calculateStimuli(session(minutes: 60, mean: 132, peak: 158), physiology: hrMax)
          .hasStimulus(StimulusType.threshold),
      isFalse,
    );
    // Long ride with one hard climb: the peak is high, the mean is not.
    expect(
      calc
          .calculateStimuli(session(minutes: 146, mean: 144, peak: 183), physiology: hrMax)
          .hasStimulus(StimulusType.threshold),
      isFalse,
    );
    // Sensor artefact: peak 254 bpm.
    expect(
      calc
          .calculateStimuli(session(minutes: 60, mean: 156, peak: 254), physiology: hrMax)
          .hasStimulus(StimulusType.threshold),
      isFalse,
    );
  });

  test('existing Garmin rows are re-analysed once at start', () {
    final dir = Directory.systemTemp.createTempSync('xc_backfill');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = '${dir.path}/db.sqlite';
    var db = GiuliaDatabase.open(path);
    db.raw.execute(
      "INSERT INTO organization(id, name, kind, created_at_utc_us, updated_at_utc_us) VALUES ('o', 'o', 'club', 0, 0)",
    );
    db.raw.execute(
      "INSERT INTO athlete(id, organization_id, name, created_at_utc_us, updated_at_utc_us) VALUES ('a', 'o', 'A', 0, 0)",
    );
    SqliteCoachStorageRepository(db).saveNormalizedSession(
      session(minutes: 60, mean: 148, peak: 184, raw: garminIntervals()),
      nowUtcUs: 1,
    );
    // As built by an older version: no features.
    final row = db.raw.select('SELECT id, analysis_json FROM normalized_session_record').first;
    final old = jsonDecode(row['analysis_json'] as String) as Map<String, dynamic>;
    (old['rawMetadata'] as Map).remove(normalizedStreamFeaturesKey);
    db.raw.execute('UPDATE normalized_session_record SET analysis_json = ? WHERE id = ?', [jsonEncode(old), row['id']]);
    db.dispose();
    db = GiuliaDatabase.open(path);
    addTearDown(db.dispose);
    final s = SqliteCoachStorageRepository(db).loadNormalizedSessions('a').single;
    expect(
      heartRateZonesFromStreamFeatures(
        s.rawMetadata[normalizedStreamFeaturesKey],
        maxHeartRateBpm: 196,
      )['z5'],
      greaterThan(1000),
    );
  });
}
