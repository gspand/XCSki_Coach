import 'normalized_session.dart';
import 'source_authority.dart';

/// Two provider records can represent one ski outing. Only collapse records in
/// the training calculation; each original remains visible in the archive.
/// Records from different sources merge under [isSameRecordedActivity];
/// two recordings from the same source always stay separate.
List<NormalizedSession> trainingSessions(Iterable<NormalizedSession> archive) {
  final eligible = [
    for (final session in archive)
      if (session.eligibleForCoach) session,
  ];
  final window = const Duration(minutes: 5).inMicroseconds;
  final order = List<int>.generate(eligible.length, (i) => i)
    ..sort((a, b) {
      final byStart = eligible[a].startedAtUtcUs.compareTo(
        eligible[b].startedAtUtcUs,
      );
      return byStart != 0 ? byStart : a.compareTo(b);
    });
  final dropped = List<bool>.filled(eligible.length, false);
  final open = <int>[];
  for (final index in order) {
    final session = eligible[index];
    open.removeWhere(
      (kept) => session.startedAtUtcUs - eligible[kept].startedAtUtcUs > window,
    );
    final match = open.where((kept) => _sameOuting(eligible[kept], session));
    if (match.isEmpty) {
      open.add(index);
      continue;
    }
    final kept = match.first;
    if (_priority(session) > _priority(eligible[kept])) {
      dropped[kept] = true;
      open
        ..remove(kept)
        ..add(index);
    } else {
      dropped[index] = true;
    }
  }
  return [
    for (final (index, session) in eligible.indexed)
      if (!dropped[index]) session,
  ];
}

bool _sameOuting(NormalizedSession a, NormalizedSession b) =>
    a.athleteId == b.athleteId &&
    _differentSource(a, b) &&
    isSameRecordedActivity(_identity(a), _identity(b));

bool _differentSource(NormalizedSession a, NormalizedSession b) =>
    a.source != b.source ||
    (a.source == NormalizedSessionSource.garmin &&
        a.sourceId.startsWith('fit:') != b.sourceId.startsWith('fit:'));

RecordedActivityIdentity _identity(NormalizedSession s) => (
  sport: s.modality.sportGroup,
  startedAtUtcUs: s.startedAtUtcUs,
  elapsedSeconds: s.durationSeconds,
  distanceMetres: s.distanceMetres,
);

int _priority(NormalizedSession s) =>
    (s.source == NormalizedSessionSource.ercolina ? 8 : 0) +
    (s.dataQuality.hasHeartRate ? 4 : 0) +
    (s.dataQuality.hasPower ? 2 : 0) +
    (s.source == NormalizedSessionSource.garmin ? 1 : 0);
