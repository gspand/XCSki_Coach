// XC-SCHWELLE-1: a threshold field test without lactate sets the heart-rate
// thresholds of its sport until a newer lactate measurement or twelve weeks.
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/app/threshold_field_test.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/platform.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_ski_coach/coach_store.dart';
import 'package:xc_ski_coach/threshold_field.dart';
import 'package:xc_ski_coach/training_targets.dart';

const athlete = 'own-athlete';

void main() {
  final now = DateTime(2026, 12, 1, 12);
  final today = CalendarDay.ofLocal(now);
  late CoachStore store;

  setUp(() {
    store = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
    store.platform.recordAttribute(
      id: 'hf',
      athleteId: athlete,
      attribute: AthleteAttribute.maxHeartRateBpm,
      value: 190,
      unit: 'bpm',
      effectiveFromUtcUs: 0,
      recordedAtUtcUs: 1,
    );
  });
  tearDown(() => store.db.dispose());

  ThresholdFieldResult result(int daysAgo) => ThresholdFieldResult(
    day: today.addDays(-daysAgo),
    sport: 'ski',
    lt2Hr: 168,
    lt1Hr: 151,
    lt1Basis: '90 % von LT2 (Trainingspraxis)',
  );

  test('a current field test sets the ski thresholds', () {
    expect(
      heartThresholdsOf(
        IntensityReferences.load(store, athlete, now: now),
        XcModality.skiSkating,
      ),
      isNull,
    );
    store.saveFieldTest(athlete, result(10));
    final th = heartThresholdsOf(
      IntensityReferences.load(store, athlete, now: now),
      XcModality.skiSkating,
    )!;
    expect((th.lt1, th.lt2), (151, 168));
    expect(th.origin, contains('Schwellentest ohne Laktat'));
    // Not for another sport.
    expect(
      heartThresholdsOf(
        IntensityReferences.load(store, athlete, now: now),
        XcModality.running,
      ),
      isNull,
    );
  });

  test('older than twelve weeks it no longer counts', () {
    store.saveFieldTest(athlete, result(90));
    expect(
      heartThresholdsOf(
        IntensityReferences.load(store, athlete, now: now),
        XcModality.skiSkating,
      ),
      isNull,
    );
  });

  test('the athlete takes a recording over and back', () {
    final s = NormalizedSession(
      id: 'test',
      athleteId: athlete,
      source: NormalizedSessionSource.manual,
      sourceId: 'test',
      startedAtUtcUs: DateTime(2026, 11, 29, 10).toUtc().microsecondsSinceEpoch,
      durationSeconds: 70 * 60,
      movingTimeSeconds: 70 * 60,
      modality: XcModality.skiSkating,
      isIndoor: false,
      title: 'Test',
    );
    final hr = [
      for (var t = 0.0; t < 70 * 60; t += 5)
        (t, t < 1200 ? 130.0 : (t < 3000 ? 168.0 : 125.0)),
    ];
    final r = fieldTestOf(store, athlete, s, hr)!;
    expect(r.lt2Hr, 168);
    expect(r.lt1Hr, 151);
    expect(r.sport, 'ski');
    expect(r.day, const CalendarDay(2026, 11, 29));
    store.saveFieldTest(athlete, r);
    expect(store.fieldTests(athlete), hasLength(1));
    store.deleteFieldTest(athlete, r);
    expect(store.fieldTests(athlete), isEmpty);
    // An easy session gives none.
    expect(
      fieldTestOf(store, athlete, s, [
        for (var t = 0.0; t < 70 * 60; t += 5) (t, 135.0),
      ]),
      isNull,
    );
  });

  test('the lactate device: own setting, else the history', () {
    expect(store.lactateDevice(athlete, now: now), isFalse);
    store.setLactateDevice(athlete, true);
    expect(store.lactateDevice(athlete, now: now), isTrue);
    store.setLactateDevice(athlete, null);
    expect(store.lactateDeviceSetting(athlete), isNull);
  });
}
