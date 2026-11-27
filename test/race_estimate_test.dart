import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/platform.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_ski_coach/coach_store.dart';
import 'package:xc_ski_coach/race_estimate.dart';

const athlete = 'own-athlete';

void main() {
  final now = DateTime(2026, 11, 27, 12);
  late CoachStore store;
  var n = 0;
  void session({
    required DateTime start,
    required double km,
    required int elapsed,
    int? moving,
    double? hr,
    XcModality modality = XcModality.skiNordicUnknown,
  }) {
    n++;
    store.storage.saveNormalizedSession(
      NormalizedSession(
        id: 's$n',
        athleteId: athlete,
        source: NormalizedSessionSource.manual,
        sourceId: 's$n',
        startedAtUtcUs: start.toUtc().microsecondsSinceEpoch,
        durationSeconds: elapsed,
        movingTimeSeconds: moving ?? elapsed,
        modality: modality,
        isIndoor: false,
        title: 'Ski $n',
        distanceMetres: km * 1000,
        elevationGainMetres: 312,
        internalMetrics: SessionInternalMetrics(averageHeartRateBpm: hr),
      ),
      nowUtcUs: 1,
    );
  }

  setUp(() {
    store = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
    store.platform.recordAttribute(
      id: 'hf',
      athleteId: athlete,
      attribute: AthleteAttribute.maxHeartRateBpm,
      value: 196,
      unit: 'bpm',
      effectiveFromUtcUs: 0,
      recordedAtUtcUs: 1,
    );
  });
  tearDown(() => store.db.dispose());

  test('the best race-like ski effort is carried over with Riegel', () {
    // The race: 32.4 km in 1:37:17 at 88 % HFmax.
    session(start: DateTime(2026, 1, 31, 11), km: 32.4, elapsed: 5837, hr: 172);
    // Not race-like: easy long run, stops, roller skis, GPS error, too short,
    // too old, Ercolina.
    session(start: DateTime(2026, 1, 1, 11), km: 50.2, elapsed: 10440, hr: 146);
    session(
      start: DateTime(2026, 2, 6, 9),
      km: 33.7,
      elapsed: 12060,
      moving: 10140,
      hr: 175,
    );
    session(
      start: DateTime(2026, 9, 1, 9),
      km: 30,
      elapsed: 4000,
      hr: 180,
      modality: XcModality.rollerSkiSkating,
    );
    session(start: DateTime(2025, 12, 29, 9), km: 38.5, elapsed: 4300, hr: 175);
    session(start: DateTime(2026, 2, 1, 9), km: 10, elapsed: 1500, hr: 185);
    session(start: DateTime(2024, 1, 20, 9), km: 50, elapsed: 8000, hr: 175);
    session(
      start: DateTime(2026, 11, 20, 9),
      km: 20,
      elapsed: 3000,
      hr: 180,
      modality: XcModality.ercolinaDoublePoling,
    );
    final e = RaceEstimate.of(
      store,
      athlete,
      distanceKm: 50,
      targetSeconds: 8100,
      now: now,
    )!;
    expect(e.basisSeconds, 5837);
    expect(e.basisHeartRatePercent, 88);
    expect(RaceEstimate.clock(e.seconds), '2:34:05');
    expect(e.gapSeconds, e.seconds - 8100);
    expect(e.verdict, contains('fehlen rund 19 min'));
    expect(e.basisLabel, startsWith('31.1.2026: 32,4 km in 1:37:17'));
  });

  test('without HFmax or a race-like effort there is no estimate', () {
    session(start: DateTime(2026, 1, 1, 11), km: 50.2, elapsed: 10440, hr: 146);
    expect(RaceEstimate.of(store, athlete, distanceKm: 50, now: now), isNull);
    expect(
      RaceEstimate.of(store, 'karina-puercher', distanceKm: 50, now: now),
      isNull,
    );
  });

  test('a target slower than the estimate is called reachable', () {
    session(start: DateTime(2026, 1, 31, 11), km: 32.4, elapsed: 5837, hr: 172);
    final e = RaceEstimate.of(
      store,
      athlete,
      distanceKm: 50,
      targetSeconds: 9600,
      now: now,
    )!;
    expect(e.verdict, contains('erreichbar'));
  });
}
