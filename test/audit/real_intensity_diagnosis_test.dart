// What the real sessions carry for intensity detection: zones, the HR
// histogram from the streams, mean/peak HR, power – and what the coach
// detects from them. Counts only.
//
//   XC_DIAG_DB=/path/to/copy/of/xc-coach.db \
//   flutter test test/audit/real_intensity_diagnosis_test.dart
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/database/platform_repository.dart';
import 'package:xc_coach/domain/platform.dart';
import 'package:xc_coach/domain/normalized_session_stream_analysis.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/intelligence/load/load_calculator.dart';
import 'package:xc_ski_coach/coach_store.dart';

void main() {
  final path = Platform.environment['XC_DIAG_DB'];
  final athlete = Platform.environment['XC_DIAG_ATHLETE'] ?? 'own-athlete';
  test(
    'intensity data of the real sessions',
    () {
      final s = CoachStore(GiuliaDatabase.open(path!));
      final now = DateTime.now();
      final out = StringBuffer('# Intensitätsdaten $athlete\n\n');
      final platform = PlatformRepository(s.db);
      final hrMax = platform
          .attributeAt(
            athleteId: athlete,
            attribute: AthleteAttribute.maxHeartRateBpm,
            asOfUtcUs: now.microsecondsSinceEpoch,
          )
          ?.round();
      final hrRest = platform.attributeAt(
        athleteId: athlete,
        attribute: AthleteAttribute.restingHeartRateBpm,
        asOfUtcUs: now.microsecondsSinceEpoch,
      );
      out.writeln('stored maxHR $hrMax, restHR $hrRest');
      final st = s.today.of(athlete, now: now).state;
      out.writeln('state stimulus history: ${st.stimulusHistory.toJson()}');
      final all = s.storage.loadNormalizedSessions(athlete, limit: null);
      final calc = LoadCalculator();
      final rows = <String, List<int>>{};
      var observedMax = 0;
      for (final x in all) {
        final year = x.startedAtLocal.year;
        final key = '$year ${x.source.name} ${x.modality.key}';
        final r = rows.putIfAbsent(key, () => List.filled(10, 0));
        final im = x.internalMetrics;
        final feats = x.rawMetadata[normalizedStreamFeaturesKey];
        final hist = feats is Map && feats[heartRateSecondsByBpmKey] is Map;
        final derived = heartRateZonesFromStreamFeatures(
          feats,
          maxHeartRateBpm: hrMax ?? 190,
        );
        final z45 = (derived['z4'] ?? 0) + (derived['z5'] ?? 0);
        if ((im.peakHeartRateBpm ?? 0) > observedMax && x.movingTimeSeconds > 600) {
          observedMax = im.peakHeartRateBpm!;
        }
        r[0]++;
        if (im.timeInHrZonesSeconds.isNotEmpty) r[1]++;
        if (hist) r[2]++;
        if (x.rawMetadata['streams'] is Map) r[3]++;
        if (im.averageHeartRateBpm != null) r[4]++;
        if (im.peakHeartRateBpm != null) r[5]++;
        if (x.externalMetrics.hasPower) r[6]++;
        if (z45 >= 600) r[7]++;
        try {
          final l = calc.calculateStimuli(x);
          if (l.stimuli.any((t) => t.type.name == 'vo2max' || t.type.name == 'threshold')) r[8]++;
        } catch (_) {
          r[9]++;
        }
      }
      out.writeln('observed peak HR (sessions > 10 min): $observedMax\n');
      out.writeln('| year source sport | n | zones | HR histogram | raw streams | avgHR | peakHR | power | ≥10 min Z4+Z5 from histogram | coach hard (generic) | ineligible |');
      out.writeln('|---|---|---|---|---|---|---|---|---|---|---|');
      for (final k in (rows.keys.toList()..sort())) {
        out.writeln('| $k | ${rows[k]!.join(' | ')} |');
      }
      // Rawmetadata keys of the latest five Garmin sessions.
      final garmin = all.where((x) => x.source.name == 'garmin').toList()
        ..sort((a, b) => b.startedAtUtcUs.compareTo(a.startedAtUtcUs));
      out.writeln('\nrawMetadata keys, latest Garmin sessions:');
      for (final x in garmin.take(5)) {
        out.writeln('- ${CalendarDay.ofLocal(x.startedAtLocal).key} ${x.modality.key} '
            '${x.movingTimeSeconds ~/ 60} min avgHR ${x.internalMetrics.averageHeartRateBpm} '
            'keys ${x.rawMetadata.keys.toList()}');
      }
      // ignore: avoid_print
      print(out);
      final target = Platform.environment['XC_DIAG_OUT'];
      if (target != null) File(target).writeAsStringSync(out.toString());
    },
    skip: path == null ? 'XC_DIAG_DB not set' : false,
    timeout: const Timeout(Duration(minutes: 20)),
  );
}
