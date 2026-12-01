/// Heart-rate reference values estimated from the athlete's own recordings.
///
/// Load (Banister TRIMP) and heart-rate zones need HFmax and resting heart
/// rate. Without a lab test they are estimated from the training book and the
/// Garmin nights, stored with source `xc-estimate`, and never replace a value
/// the athlete entered (any non-estimate value wins).
library;

import 'package:clock/clock.dart';
import 'package:xc_coach/domain/platform.dart';
import 'package:xc_coach/domain/training_plan.dart';

import 'coach_store.dart';
import 'garmin_personal.dart';
import 'health_trend.dart';

const estimateSource = 'xc-estimate';

typedef HeartRateEstimate = ({
  int? maxBpm,
  int peaks,
  int? restBpm,
  int nights,
});

/// HFmax = (with at least 30 sessions) highest session peak confirmed by three sessions within
/// ±2 bpm in the last three years, so single strap/optical spikes are ignored.
/// Resting HR = median of Garmin resting values of the last 60 days (≥ 3).
HeartRateEstimate estimateHeartRate(
  CoachStore store,
  String athlete, {
  DateTime? now,
}) {
  final today = now ?? clock.now();
  final from = DateTime(today.year - 3, today.month, today.day);
  final peaks =
      store.db.raw
          .select(
            r"""SELECT CAST(json_extract(COALESCE(analysis_json, data_json),
                     '$.internalMetrics.peakHeartRateBpm') AS INTEGER) AS p
                  FROM xc_normalized_session
                 WHERE athlete_id = ? AND started_at_utc_us >= ? AND p BETWEEN 120 AND 230""",
            [athlete, from.microsecondsSinceEpoch],
          )
          .map((r) => r['p'] as int)
          .toList()
        ..sort((a, b) => b.compareTo(a));
  int? max;
  // Too few sessions (e.g. a handful of short ergometer recordings) never
  // reach the true maximum; then there is no estimate.
  for (final p in peaks.length < 30 ? const <int>[] : peaks) {
    if (peaks.where((q) => (q - p).abs() <= 2).length >= 3) {
      max = p;
      break;
    }
  }
  final rest =
      HealthMeasure.pulse
          .series(
            GarminArchive(store, athlete),
            CalendarDay(today.year, today.month, today.day),
            days: 60,
          )
          .nonNulls
          .where((v) => v >= 25 && v <= 100)
          .toList()
        ..sort();
  return (
    maxBpm: max,
    peaks: peaks.length,
    restBpm: rest.length >= 3 ? rest[rest.length ~/ 2].round() : null,
    nights: rest.length,
  );
}

/// Stores the estimate where the athlete has no own value. Returns the
/// estimate so the caller can report it.
HeartRateEstimate applyHeartRateEstimate(
  CoachStore store,
  String athlete, {
  DateTime? now,
}) {
  final at = now ?? clock.now();
  final estimate = estimateHeartRate(store, athlete, now: at);
  final us = at.microsecondsSinceEpoch;
  for (final (attribute, value) in [
    (AthleteAttribute.maxHeartRateBpm, estimate.maxBpm),
    (AthleteAttribute.restingHeartRateBpm, estimate.restBpm),
  ]) {
    if (value == null) {
      store.db.raw.execute(
        'DELETE FROM athlete_attribute WHERE athlete_id = ? AND attribute = ? AND source = ?',
        [athlete, attribute.name, estimateSource],
      );
      continue;
    }
    final rows = store.db.raw.select(
      '''SELECT value_numeric, source FROM athlete_attribute
          WHERE athlete_id = ? AND attribute = ?
          ORDER BY effective_from_utc_us DESC, recorded_at_utc_us DESC LIMIT 1''',
      [athlete, attribute.name],
    );
    final current = rows.firstOrNull;
    if (current != null && current['source'] != estimateSource) continue;
    if ((current?['value_numeric'] as num?)?.round() == value) continue;
    store.platform.recordAttribute(
      id: 'xc-estimate-${attribute.name}-$athlete-$us',
      athleteId: athlete,
      attribute: attribute,
      value: value.toDouble(),
      unit: 'bpm',
      effectiveFromUtcUs: 0,
      recordedAtUtcUs: us,
      source: estimateSource,
    );
  }
  store.today.invalidate(athlete);
  return estimate;
}

bool isEstimated(CoachStore store, String athlete, AthleteAttribute a) =>
    store.db.raw
        .select(
          '''SELECT source FROM athlete_attribute WHERE athlete_id = ? AND attribute = ?
              ORDER BY effective_from_utc_us DESC, recorded_at_utc_us DESC LIMIT 1''',
          [athlete, a.name],
        )
        .firstOrNull?['source'] ==
    estimateSource;
