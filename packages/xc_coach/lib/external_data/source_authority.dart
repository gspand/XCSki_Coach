/// Explicit source-of-truth and conservative cross-provider deduplication.
///
/// Provider data is never silently averaged. Each metric has an authority
/// order and every original provider record remains stored. The order answers
/// only which copy GIULIA uses for analysis when Garmin and Strava describe
/// the same real workout.
library;

import '../domain/source_authority.dart';
import 'activity_import.dart';

export '../domain/source_authority.dart';

class CanonicalActivitySignature {
  const CanonicalActivitySignature({
    required this.sport,
    required this.startedAtUtcUs,
    required this.elapsedSeconds,
    this.distanceMetres,
  });

  factory CanonicalActivitySignature.fromImport(ExternalActivityImport value) {
    final elapsed = value.summary.elapsedSeconds > 0
        ? value.summary.elapsedSeconds
        : ((value.activity.endedAtUtcUs - value.activity.startedAtUtcUs) /
                  Duration.microsecondsPerSecond)
              .round();
    return CanonicalActivitySignature(
      sport: normalizeExternalSport(value.activity.sport),
      startedAtUtcUs: value.activity.startedAtUtcUs,
      elapsedSeconds: elapsed,
      distanceMetres: value.summary.distanceMetres,
    );
  }

  final String sport;
  final int startedAtUtcUs;
  final int elapsedSeconds;
  final double? distanceMetres;

  RecordedActivityIdentity get identity => (
    sport: sport,
    startedAtUtcUs: startedAtUtcUs,
    elapsedSeconds: elapsedSeconds,
    distanceMetres: distanceMetres,
  );
}

class ActivityDeduplicator {
  const ActivityDeduplicator();

  /// See [isSameRecordedActivity].
  bool isSameActivity(
    CanonicalActivitySignature left,
    CanonicalActivitySignature right,
  ) => isSameRecordedActivity(left.identity, right.identity);
}
