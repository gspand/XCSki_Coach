import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_ski_coach/coach_store.dart';
import 'package:xc_ski_coach/ski_candidates.dart';

const _karina = 'karina-puercher';
const _loipe = (47.53, 14.89), _city = (47.07, 15.44);

void main() {
  late CoachStore s;
  setUp(() => s = CoachStore(GiuliaDatabase.inMemory())..createProfiles());
  tearDown(() => s.db.dispose());

  void save(
    String id,
    DateTime at, {
    XcModality modality = XcModality.other,
    int minutes = 70,
    double? km = 12,
    double? hr = 138,
    (double, double)? place = _loipe,
    double? loss,
    double? gain,
  }) => s.storage.saveNormalizedSession(
    NormalizedSession(
      id: id,
      athleteId: _karina,
      source: NormalizedSessionSource.garmin,
      sourceId: id,
      startedAtUtcUs: at.toUtc().microsecondsSinceEpoch,
      durationSeconds: minutes * 60,
      movingTimeSeconds: minutes * 60,
      modality: modality,
      isIndoor: false,
      title: 'Sonstiges',
      distanceMetres: km == null ? null : km * 1000,
      elevationGainMetres: gain ?? (loss == null ? null : 80),
      elevationLossMetres: loss,
      internalMetrics: SessionInternalMetrics(averageHeartRateBpm: hr),
      rawMetadata: {
        'originalSportType': modality == XcModality.other ? 'other' : null,
        'garmin': {
          if (place != null) 'startLatitude': place.$1,
          if (place != null) 'startLongitude': place.$2,
        },
      },
    ),
    nowUtcUs: DateTime(2026, 11, 29).microsecondsSinceEpoch,
  );

  List<String> ids() => [
    for (final c in SkiCandidates(s, _karina).find()) c.id,
  ];
  XcModality modalityOf(String id) => s.storage
      .loadNormalizedSessions(_karina, limit: null)
      .firstWhere((x) => x.id == id)
      .modality;

  test('only winter sessions at ski speed are proposed, with reasons', () {
    save('winter', DateTime(2025, 1, 12, 10));
    save('summer', DateTime(2025, 7, 12, 10));
    save('walk', DateTime(2025, 1, 13, 10), km: 4); // 3.4 km/h
    save('car', DateTime(2025, 1, 14, 10), km: 60); // 51 km/h
    save('short', DateTime(2025, 1, 15, 10), minutes: 10);
    save('indoor-ish', DateTime(2025, 1, 17, 10), km: null, hr: null);
    save('ride', DateTime(2025, 1, 18, 10), modality: XcModality.cycling);
    expect(ids(), ['winter']);
    final reason = SkiCandidates(s, _karina).find().single.reason;
    expect(reason, contains('Winter'));
    expect(reason, contains('10,3 km/h'));
    expect(reason, contains('Puls 138'));
  });

  test('confirming makes it ski, "kein Langlauf" is remembered', () {
    save('a', DateTime(2025, 2, 1, 10));
    save('b', DateTime(2025, 2, 2, 10), place: _city);
    final c = SkiCandidates(s, _karina);
    c.confirm(['a'], pickClassic);
    expect(modalityOf('a'), XcModality.skiClassic);
    expect(ids(), ['b']);
    c.dismiss(['b']);
    expect(ids(), isEmpty);
    expect(modalityOf('b'), XcModality.other);
  });

  test(
    'the place of confirmed ski sessions counts, ruled-out places count against',
    () {
      // No distance: speed gives no evidence, heart rate alone is not enough.
      save('first', DateTime(2025, 1, 5, 10), km: null);
      expect(ids(), isEmpty);
      save(
        'known',
        DateTime(2024, 12, 20, 10),
        modality: XcModality.skiSkating,
      );
      expect(ids(), ['first']);
      expect(
        SkiCandidates(s, _karina).find().single.reason,
        contains('wo du schon Langlauf hattest'),
      );
      // Ruled out in the city: a similar session there is not proposed.
      save('city-1', DateTime(2025, 1, 6, 10), place: _city, km: null, hr: 150);
      save('city-2', DateTime(2025, 1, 7, 10), place: _city, hr: null, km: 12);
      SkiCandidates(s, _karina).dismiss(['city-1']);
      expect(ids(), ['first']);
    },
  );

  test('a confirmed session stays ski after the technique rules run again', () {
    save('a', DateTime(2025, 3, 1, 10));
    SkiCandidates(s, _karina).confirm(['a'], pickSkating);
    expect(modalityOf('a'), XcModality.skiSkating);
  });

  testWidgets('the card asks and "alle bestätigen" decides at once', (
    tester,
  ) async {
    save('a', DateTime(2025, 2, 1, 10));
    save('b', DateTime(2025, 2, 3, 10));
    var changed = 0;
    Future<void> show() => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SkiCandidateCard(
              candidates: SkiCandidates(s, _karina),
              onChanged: () => changed++,
            ),
          ),
        ),
      ),
    );
    await show();
    expect(find.text('2 „Sonstiges“ zuordnen'), findsOneWidget);
    await tester.tap(find.text('Alle 2 wie vorgeschlagen'));
    await show();
    expect(changed, 1);
    expect(modalityOf('a'), XcModality.skiNordicUnknown);
    expect(modalityOf('b'), XcModality.skiNordicUnknown);
    expect(find.textContaining('zuordnen'), findsNothing);
  });

  test('ski touring and downhill are proposed as such, not as Langlauf', () {
    save('alpin', DateTime(2025, 2, 8, 10), km: 40, loss: 4200);
    save(
      'tour',
      DateTime(2025, 3, 8, 8),
      minutes: 240,
      km: 14,
      gain: 1300,
      loss: 1300,
    );
    final found = {for (final f in SkiCandidates(s, _karina).find()) f.id: f};
    expect(found['alpin']!.suggestion, pickAlpine);
    expect(found['alpin']!.reason, contains('4.200 Hm bergab'));
    expect(found['tour']!.suggestion, pickTour);
    expect(found['tour']!.reason, contains('1.300 Hm bergauf'));
  });

  test('another sport counts like a Garmin activity of that sport', () {
    save('tour', DateTime(2025, 3, 8, 8));
    save('hike', DateTime(2025, 3, 9, 8));
    final c = SkiCandidates(s, _karina);
    c.confirm(['tour'], pickTour);
    c.confirm(['hike'], morePicks.firstWhere((p) => p.label == 'Wandern'));
    String? sport(String id) =>
        s.db.raw.select(
              r"SELECT json_extract(data_json, '$.rawMetadata.originalSportType') AS s FROM normalized_session_record WHERE id = ?",
              [id],
            ).single['s']
            as String?;
    expect(sport('tour'), 'backcountry_skiing');
    expect(modalityOf('tour'), XcModality.other);
    expect(sport('hike'), 'hiking');
    expect(modalityOf('hike'), XcModality.running);
    expect(ids(), isEmpty);
  });
}
