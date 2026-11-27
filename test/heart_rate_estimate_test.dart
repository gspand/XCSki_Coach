import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/platform.dart';
import 'package:xc_ski_coach/coach_store.dart';
import 'package:xc_ski_coach/garmin_personal.dart';
import 'package:xc_ski_coach/heart_rate_estimate.dart';
import 'package:xc_ski_coach/provider_import.dart';

void main() {
  const athlete = 'own-athlete';
  final now = DateTime(2026, 11, 27, 8);

  CoachStore fixture(List<int> peaks, {bool fill = true}) {
    final store = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
    final all = [...peaks, if (fill) for (var i = 0; i < 30; i++) 150];
    for (final (i, peak) in all.indexed) {
      final session = garminSession({
        'providerActivityId': 'run-$i',
        'activityType': 'running',
        'title': 'Lauf',
        'startedAt': now.subtract(Duration(days: 3 + i)).toIso8601String(),
        'elapsedTime': 3600,
      }, athlete);
      store.storage.saveNormalizedSession(
        session.copyWith(
          internalMetrics: session.internalMetrics.copyWith(
            peakHeartRateBpm: peak,
          ),
        ),
        nowUtcUs: now.microsecondsSinceEpoch,
      );
    }
    final garmin = GarminArchive(store, athlete);
    for (final (day, rest) in [
      ('2026-11-24', 44),
      ('2026-11-25', 41),
      ('2026-11-26', 46),
    ]) {
      garmin.save(day, 'summary', {'restingHeartRate': rest});
    }
    return store;
  }

  double? value(CoachStore store, AthleteAttribute a) =>
      store.platform.attributeAt(
        athleteId: athlete,
        attribute: a,
        asOfUtcUs: now.microsecondsSinceEpoch,
      );

  test('HFmax ignores single spikes and needs three confirming sessions', () {
    final store = fixture([214, 201, 198, 197, 198, 185, 170]);
    addTearDown(store.db.dispose);
    final estimate = applyHeartRateEstimate(store, athlete, now: now);
    expect(estimate.maxBpm, 198);
    expect(estimate.restBpm, 44);
    expect(value(store, AthleteAttribute.maxHeartRateBpm), 198);
    expect(value(store, AthleteAttribute.restingHeartRateBpm), 44);
    expect(
      isEstimated(store, athlete, AthleteAttribute.maxHeartRateBpm),
      isTrue,
    );
  });

  test('an entered value is never replaced by the estimate', () {
    final store = fixture([198, 198, 197]);
    addTearDown(store.db.dispose);
    store.platform.recordAttribute(
      id: 'manual',
      athleteId: athlete,
      attribute: AthleteAttribute.maxHeartRateBpm,
      value: 192,
      unit: 'bpm',
      effectiveFromUtcUs: 0,
      recordedAtUtcUs: 1,
    );
    applyHeartRateEstimate(store, athlete, now: now);
    applyHeartRateEstimate(store, athlete, now: now);
    expect(value(store, AthleteAttribute.maxHeartRateBpm), 192);
    expect(
      isEstimated(store, athlete, AthleteAttribute.maxHeartRateBpm),
      isFalse,
    );
    expect(
      store.db.raw
          .select(
            "SELECT COUNT(*) AS n FROM athlete_attribute WHERE source='xc-estimate' AND attribute='restingHeartRateBpm'",
          )
          .single['n'],
      1,
    );
  });

  test('too few sessions give no HFmax estimate', () {
    final store = fixture([138, 137, 138, 120, 110, 136, 138], fill: false);
    addTearDown(store.db.dispose);
    expect(applyHeartRateEstimate(store, athlete, now: now).maxBpm, isNull);
    expect(value(store, AthleteAttribute.maxHeartRateBpm), isNull);
  });
}
