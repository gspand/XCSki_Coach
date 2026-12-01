// Audit of the whole control loop on a copy of a real coach database: each
// feedback path (Kontrolltest, HRV trend, measured zones, thresholds, goal
// Soll) with the values it reads and what it does to the plan.
//
//   XC_DIAG_DB=/path/to/copy/of/xc-coach.db XC_DIAG_OUT=/tmp/loop.md \
//   flutter test test/audit/real_loop_audit_test.dart
//
// Optional: XC_DIAG_ATHLETE (default own-athlete), XC_DIAG_NOW (ISO time).
// Works on a copy: the coach persists its decisions. The report stays on the
// machine (personal values never go into the repository).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/app/control_test.dart';
import 'package:xc_coach/app/threshold_field_test.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_ski_coach/coach_store.dart';
import 'package:xc_ski_coach/measured_zones.dart';
import 'package:xc_ski_coach/race_estimate.dart';
import 'package:xc_ski_coach/training_targets.dart';

void main() {
  final path = Platform.environment['XC_DIAG_DB'];
  final athlete = Platform.environment['XC_DIAG_ATHLETE'] ?? 'own-athlete';
  test(
    'audit the control loop on real data',
    () {
      final fresh = !File(path!).existsSync();
      final s = CoachStore(GiuliaDatabase.open(path));
      // A path without a database: a fresh install, for a smoke run.
      if (fresh) s.createProfiles();
      final now =
          DateTime.tryParse(Platform.environment['XC_DIAG_NOW'] ?? '') ??
          DateTime.now();
      final today = CalendarDay.ofLocal(now);
      final out = StringBuffer('# Regelkreis-Prüfung $athlete, ${today.key}\n');
      final problems = <String>[];
      void h(String t) => out.writeln('\n## $t\n');

      // Goal and Soll (XC-SOLL-1/2).
      h('Ziel und Soll');
      final goals = s.goals.goalsOf(athlete);
      for (final g in goals) {
        out.writeln(
          '- Ziel ${g.name} ${g.day?.key} ${g.distanceKm} km, '
          'Zielzeit ${g.targetSeconds} s',
        );
      }
      final soll = s.goalWeeklyMinutes(athlete, now: now);
      out.writeln('- Soll: $soll');
      out.writeln('- Wochenumfang: ${s.weeklyVolume(athlete)}');
      final main = goals.where((g) => g.day != null && !g.day!.isBefore(today));
      final km = main.firstOrNull?.distanceKm;
      if (main.isNotEmpty &&
          main.first.targetSeconds != null &&
          soll == null &&
          s.ownWeeklyMinutes(athlete) == null) {
        problems.add(
          'Zielzeit gesetzt, aber kein Soll und kein eigener Umfang',
        );
      }

      // Form and forecast (XC-KONTROLLE-3, XC-FORM-1).
      h('Form und Rennprognose');
      final controls = s.controlTests(athlete);
      out.writeln('- Kontrolltests: ${controls.length}');
      for (final c in controls) {
        out.writeln(
          '  - ${c.day.key} ${c.device.name} ${c.watts} W → ${c.heartRates} bpm',
        );
      }
      final form = ControlTestForm.of(controls);
      out.writeln(
        '- Form der Reihe: ${form == null ? '–' : '${form.factor.toStringAsFixed(3)} · ${form.note}'}',
      );
      if (km != null) {
        final e = RaceEstimate.of(s, athlete, distanceKm: km, now: now);
        out.writeln(
          '- Prognose $km km: ${e == null ? 'keine Basis' : '${e.seconds} s, Basis ${e.basisEstimate} s, Formfaktor ${e.formFactor.toStringAsFixed(3)} (${e.formNote})'}',
        );
        if (e != null && controls.length >= 2 && form != null) {
          if (!(e.formNote ?? '').contains('Kontrolltest') &&
              !(e.formNote ?? '').startsWith('Stufentest')) {
            problems.add(
              'Kontrollreihe vorhanden, wirkt nicht auf die Prognose',
            );
          }
        }
      }

      // Thresholds (XC-SCHWELLE-1).
      h('Schwellen');
      out.writeln(
        '- Laktatgerät: ${s.lactateDevice(athlete, now: now)} '
        '(Einstellung ${s.lactateDeviceSetting(athlete)})',
      );
      out.writeln(
        '- Schwellentests ohne Laktat: ${[for (final f in s.fieldTests(athlete)) '${f.day.key} ${f.sport} ${f.lt1Hr}/${f.lt2Hr}']}',
      );
      final refs = IntensityReferences.load(s, athlete, now: now);
      out.writeln('- HFmax ${refs.maxHr} (geschätzt ${refs.maxHrEstimated})');
      for (final m in [
        XcModality.skiSkating,
        XcModality.skiClassic,
        XcModality.rollerSkiSkating,
        XcModality.running,
        XcModality.cycling,
        XcModality.ercolinaDoublePoling,
      ]) {
        final t = heartThresholdsOf(refs, m);
        out.writeln(
          '- ${m.label}: ${t == null ? 'keine eigenen (HFmax-Schätzung)' : '${t.lt1}/${t.lt2} bpm, ${t.origin}'}',
        );
        if (t != null && t.lt1 >= t.lt2) {
          problems.add('${m.label}: LT1 ≥ LT2');
        }
      }

      // Measured zones (XC-ZONEN-2).
      h('Gemessene Verteilung, 28 Tage');
      final z = MeasuredZones.of(s, athlete, to: today);
      out.writeln(
        '- ${z.lowPercent}/${z.midPercent}/${z.highPercent} % aus '
        '${z.total.round()} min, grob ${z.roughMinutes.round()} min, '
        'eigene Schwellen ${z.personalMinutes.round()} min',
      );
      final mi = s.today.measuredIntensity(athlete, today);
      out.writeln(
        '- Vergleich: ${mi == null ? 'unter 10 h oder keine Daten' : 'Richtwert ${100 - mi.targetMid - mi.targetHigh}/${mi.targetMid}/${mi.targetHigh}, Lücke Mitte ${mi.midGap}, zu viel oben ${mi.highOver} · ${mi.action}'}',
      );

      // HRV and early deload (XC-UMFANG-5).
      h('Erholung und vorgezogene Entlastung');
      final hist = s.today.recoveryHistoryOf?.call(athlete, today, 21);
      if (hist != null) {
        final n = hist.hrvMs.whereType<double>().length;
        out.writeln('- Nächte mit HRV in 21 Tagen: $n');
      }
      for (var k = -2; k <= 1; k++) {
        final monday = today.weekStart.addDays(7 * k);
        out.writeln(
          '- Woche ${monday.key}: ${s.today.earlyDeloadSignal(athlete, monday) ?? 'kein Signal'}',
        );
      }

      // Season arc: blocks, threshold weeks (XC-HART-1: at most 3).
      h('Saisonbogen');
      final arc = s.today.seasonArc(athlete, now: now);
      var run = 0, longest = 0;
      out.writeln(
        '| Woche | Phase | Fokus | Plan-min | hart | Entl. | Taper | Grenze |',
      );
      out.writeln('|---|---|---|---|---|---|---|---|');
      for (final w in arc.weeks) {
        final hard = [
          for (final sl in w.slots)
            if (sl.kind.isHard) sl.kind.label,
        ];
        final thr = hard.where((k) => k == 'Schwelle').length >= 2;
        run = thr ? run + 1 : 0;
        if (run > longest) longest = run;
        out.writeln(
          '| ${w.monday.key} | ${w.phase} | ${w.focus.title} | '
          '${w.plannedMinutes} | ${hard.join('+')} | ${w.prescription.deload} | '
          '${w.prescription.taper} | ${w.prescription.limit} |',
        );
      }
      out.writeln('\nLängste Folge mit 2 × Schwelle: $longest Wochen');
      if (longest > 3) {
        problems.add('Schwellenblock länger als 3 Wochen ($longest)');
      }
      for (var i = 1; i < arc.weeks.length; i++) {
        final a = arc.weeks[i - 1], b = arc.weeks[i];
        if (a.prescription.deload && b.prescription.deload) {
          problems.add(
            'Zwei Entlastungswochen hintereinander ab ${a.monday.key}',
          );
        }
      }

      // The plan as shown, 14 days.
      h('Plan, 14 Tage');
      out.writeln('| Tag | min | hart | Einheit | Grund | Verfügbarkeit |');
      out.writeln('|---|---|---|---|---|---|');
      final week = s.today.week(athlete, now: now, days: 14);
      for (final c in week) {
        out.writeln(
          '| ${c.day.key} | ${c.minutes} | ${c.isIntense} | ${c.title} | '
          '${c.reason.replaceAll('\n', ' ').replaceAll('|', '/')} | '
          '${s.today.dayDiagnostics(athlete, c.day)} |',
        );
        if (ThresholdFieldTest.isFieldTest(c.prescription) &&
            s.lactateDevice(athlete, now: now)) {
          problems.add(
            'Feldtest ohne Laktat trotz Laktatgerät am ${c.day.key}',
          );
        }
      }

      h('Befund');
      out.writeln(
        problems.isEmpty
            ? 'Keine Widersprüche gefunden.'
            : [for (final p in problems) '- $p'].join('\n'),
      );
      // ignore: avoid_print
      print(out);
      final target = Platform.environment['XC_DIAG_OUT'];
      if (target != null) File(target).writeAsStringSync(out.toString());
    },
    skip: path == null ? 'XC_DIAG_DB not set' : false,
    timeout: const Timeout(Duration(minutes: 20)),
  );
}
