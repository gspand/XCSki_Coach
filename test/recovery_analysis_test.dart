import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_ski_coach/coach_store.dart';
import 'package:xc_ski_coach/garmin_personal.dart';
import 'package:xc_ski_coach/health_trend.dart';
import 'package:xc_ski_coach/recovery_analysis.dart';

const _jan = 'own-athlete';

void main() {
  test('recovery analysis: normal range, trend and response to training', () {
    final s = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
    addTearDown(s.db.dispose);
    final end = const CalendarDay(2026, 11, 28);
    final garmin = GarminArchive(s, _jan);
    // 40 nights: HRV 70 ms, but 60 ms on the morning after a long day.
    for (var i = 0; i < 40; i++) {
      final d = end.addDays(-i);
      final afterLong = i % 4 == 0;
      garmin.save(d.key, 'hrv', {
        'hrvSummary': {'lastNightAvg': afterLong ? 60 : 70},
      });
      if (afterLong) {
        final before = d.addDays(-1);
        s.storage.saveNormalizedSession(
          NormalizedSession(
            id: 'long-$i',
            athleteId: _jan,
            source: NormalizedSessionSource.manual,
            sourceId: 'long-$i',
            startedAtUtcUs: DateTime(
              before.year,
              before.month,
              before.day,
              9,
            ).toUtc().microsecondsSinceEpoch,
            durationSeconds: 7200,
            movingTimeSeconds: 7200,
            modality: XcModality.running,
            isIndoor: false,
            title: 'lang',
          ),
          nowUtcUs: DateTime(2026, 11, 28).microsecondsSinceEpoch,
        );
      }
    }
    final a = RecoveryAnalysis.of(s, _jan, end, RecoveryRange.weeks4);
    final hrv = a.measures[HealthMeasure.hrv]!;
    expect(hrv.values, hasLength(28));
    expect(hrv.measured, 28);
    expect(hrv.normal, isNotNull);
    expect(hrv.normal!.mean, closeTo(67.5, 0.6));
    expect(a.trainingMinutes.where((m) => m == 120), hasLength(7));
    final rest = a.responses.firstWhere((r) => r.label == 'nach Ruhetag');
    final long = a.responses.firstWhere((r) => r.label.contains('langem'));
    expect(rest.hrv, 70);
    expect(long.hrv, 60);
    expect(long.mornings, 7);
    // Missing nights stay gaps, not zeros.
    final empty = RecoveryAnalysis.of(
      s,
      _jan,
      end.addDays(-60),
      RecoveryRange.weeks4,
    );
    expect(empty.measures[HealthMeasure.hrv]!.measured, 0);
    expect(empty.measures[HealthMeasure.hrv]!.recent, isNull);
  });
}
