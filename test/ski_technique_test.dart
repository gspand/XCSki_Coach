import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_ski_coach/coach_store.dart';
import 'package:xc_ski_coach/ski_technique.dart';

const _jan = 'own-athlete';

void main() {
  final now = DateTime(2026, 11, 28, 18);

  void ski(CoachStore s, String id, DateTime at, String sport, String title) {
    final c = (
      modality: sport.startsWith('skate')
          ? XcModality.skiSkating
          : XcModality.skiClassic,
    );
    s.storage.saveNormalizedSession(
      NormalizedSession(
        id: id,
        athleteId: _jan,
        source: NormalizedSessionSource.garmin,
        sourceId: id,
        startedAtUtcUs: at.toUtc().microsecondsSinceEpoch,
        durationSeconds: 100 * 60,
        movingTimeSeconds: 100 * 60,
        modality: c.modality,
        classificationProvenance: ClassificationProvenance.titleInferred,
        isIndoor: false,
        title: title,
        rawMetadata: {'originalSportType': sport},
      ),
      nowUtcUs: now.microsecondsSinceEpoch,
    );
  }

  XcModality modalityOf(CoachStore s, String id) => s.storage
      .loadNormalizedSessions(_jan, limit: null)
      .firstWhere((x) => x.id == id)
      .modality;

  test('a watch without skating leaves the technique open until assigned', () {
    final s = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
    addTearDown(s.db.dispose);
    // Old watch: skating recorded as skating, classic as classic.
    ski(
      s,
      'old-skate',
      DateTime(2026, 2, 1, 10),
      'skate_skiing_ws',
      'Langlauf Freistil',
    );
    ski(
      s,
      'old-classic',
      DateTime(2026, 1, 31, 10),
      'cross_country_skiing_ws',
      'Klassischer Langlauf',
    );
    // New watch (Forerunner 265): everything arrives as classic.
    ski(
      s,
      'new-1',
      DateTime(2026, 11, 28, 11),
      'cross_country_skiing',
      'Eisenerz Klassischer Langlauf',
    );
    ski(
      s,
      'new-2',
      DateTime(2026, 11, 29, 11),
      'cross_country_skiing',
      'Ramsau Klassischer Langlauf',
    );
    final book = SkiTechniqueBook(s, _jan);
    expect(book.watchRecordsSkating, isNull);
    // Unanswered: only the classifier's own reading of the type keys.
    book.apply();
    expect(book.apply(), 0);
    expect(modalityOf(s, 'new-1'), XcModality.skiClassic);

    book.setWatchRecordsSkating(false);
    expect(book.classicOnlySince, DateTime(2026, 2, 2));
    expect(modalityOf(s, 'new-1'), XcModality.skiNordicUnknown);
    expect(modalityOf(s, 'new-2'), XcModality.skiNordicUnknown);
    // Recorded with skating on the old watch the classic session stays.
    expect(modalityOf(s, 'old-skate'), XcModality.skiSkating);
    expect(modalityOf(s, 'old-classic'), XcModality.skiClassic);
    expect(book.open().map((o) => o.id), ['new-2', 'new-1']);

    book.assign(['new-1'], XcModality.skiSkating);
    expect(modalityOf(s, 'new-1'), XcModality.skiSkating);
    // A re-import writes the watch's classic again; the assignment wins.
    ski(
      s,
      'new-1',
      DateTime(2026, 11, 28, 11),
      'cross_country_skiing',
      'Eisenerz Klassischer Langlauf',
    );
    expect(modalityOf(s, 'new-1'), XcModality.skiClassic);
    book.apply();
    expect(modalityOf(s, 'new-1'), XcModality.skiSkating);
    expect(
      s.storage
          .loadNormalizedSessions(_jan, limit: null)
          .firstWhere((x) => x.id == 'new-1')
          .classificationProvenance,
      ClassificationProvenance.manual,
    );

    book.assign(['new-2'], XcModality.skiClassic);
    expect(book.open(), isEmpty);

    // Watch can record skating: the type key is evidence again.
    book.setWatchRecordsSkating(true);
    expect(modalityOf(s, 'new-1'), XcModality.skiSkating);
  });
}
