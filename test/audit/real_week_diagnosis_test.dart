// Diagnosis of the coming weeks on a copy of a real coach database: the
// plan as the app shows it, with the volume limits and the training that
// feeds them.
//
//   XC_DIAG_DB=/path/to/copy/of/xc-coach.db \
//   flutter test test/audit/real_week_diagnosis_test.dart
//
// Optional: XC_DIAG_ATHLETE (default own-athlete), XC_DIAG_NOW (ISO time).
// Works on a copy: the coach persists its decisions.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_coach/intelligence/personal_rules/weekly_volume_plan.dart';
import 'package:xc_ski_coach/coach_store.dart';

void main() {
  final path = Platform.environment['XC_DIAG_DB'];
  final athlete = Platform.environment['XC_DIAG_ATHLETE'] ?? 'own-athlete';
  test(
    'diagnose the coming weeks',
    () {
      final s = CoachStore(GiuliaDatabase.open(path!));
      final now = DateTime.tryParse(Platform.environment['XC_DIAG_NOW'] ?? '') ??
          DateTime.now();
      final today = CalendarDay.ofLocal(now);
      final out = StringBuffer('# Diagnose $athlete, ${today.key}\n\n');

      // Training the coach counts, per calendar week and sport.
      final sessions = s.storage.loadNormalizedSessions(
        athlete,
        fromUtcUs: DateTime(today.year, today.month, today.day)
            .subtract(const Duration(days: 70))
            .microsecondsSinceEpoch,
        limit: null,
      );
      final bySource = <String, int>{};
      final weeks = <String, Map<String, int>>{};
      for (final x in sessions) {
        bySource[x.source.toString()] = (bySource[x.source.toString()] ?? 0) + 1;
        final d = CalendarDay.ofLocal(x.startedAtLocal);
        final w = DeloadWeek.mondayOf(d).key;
        final m = weeks.putIfAbsent(w, () => {});
        m[x.modality.key] = (m[x.modality.key] ?? 0) + x.movingTimeSeconds ~/ 60;
      }
      out.writeln('Sessions last 70 days by source: $bySource\n');
      out.writeln('| Week | min by sport | total |\n|---|---|---|');
      for (final w in (weeks.keys.toList()..sort())) {
        final m = weeks[w]!;
        out.writeln('| $w | $m | ${m.values.fold(0, (a, b) => a + b)} |');
      }
      out.writeln();

      out.writeln('volumeStatus: ${s.today.volumeStatus(athlete, now: now)}');
      out.writeln('goals: ${[for (final g in s.goals.goalsOf(athlete)) '${g.name} ${g.day?.key} ${g.distanceKm} km target ${g.targetSeconds}']}');
      out.writeln('Soll (XC-SOLL-1): ${s.goalWeeklyMinutes(athlete, now: now)}; weeklyVolume ${s.weeklyVolume(athlete)}');
      final av = s.goals.availabilityOf(athlete);
      out.writeln('availability:');
      for (final d in av?.days ?? const <WeekdayAvailability>[]) {
        out.writeln('- wd ${d.weekday}: ${d.minutes} min ${d.modalities.map((m) => m.name)} rest=${d.restDay} long=${d.longDay}');
      }
      final rules = s.today.personalRulesOf(athlete);
      out.writeln('volume: ${rules.volume.toJson()}');
      for (final r in rules.rules) {
        out.writeln('- rule ${r.toJson()}');
      }
      out.writeln();

      out.writeln('| Day | min | intense | title | modality | note/reason |');
      out.writeln('|---|---|---|---|---|---|');
      for (final c in s.today.week(athlete, now: now, days: 14)) {
        out.writeln(
          '| ${c.day.key} | ${c.minutes} | ${c.isIntense} | ${c.title} | '
          '${c.prescription?.modality.key ?? (c.fixed == null ? '-' : 'fixed')} | '
          '${c.reason.replaceAll('\n', ' ')} |',
        );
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
