// XC-INTERVALL-FOLGE-1 · Jan (Build 95): «es sind alle Intervallblöcke
// zusammen und dann kommen die Erholungseinheiten erst danach». Jede Ansicht
// einer Einheit zeigt Intervall und Pause im Wechsel, so wie man sie macht.
// Fiktive Werte, keine echten Gesundheitsdaten.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/intelligence/workout_selection/specific_families.dart';
import 'package:xc_coach/intelligence/workout_selection/workout_family.dart';
import 'package:xc_coach/intelligence/xc_athlete_state/diagnostics_state.dart';
import 'package:xc_ski_coach/main.dart' show xcTheme;
import 'package:xc_ski_coach/session_profile.dart';
import 'package:xc_ski_coach/session_sheet.dart';
import 'package:xc_ski_coach/training_targets.dart';
import 'package:xc_ski_coach/targets_view.dart';
import 'package:xc_ski_coach/unit_kind.dart';
import 'package:xc_ski_coach/xc_design.dart';

import 'layout/phone_fit.dart';

void main() {
  final refs = IntensityReferences(
    maxHr: 190,
    maxHrEstimated: true,
    tests: {
      'running': StepTestReference(
        id: 'synthetic-run',
        date: DateTime(2026, 10, 1),
        sport: 'running',
        lt1Hr: 140,
        lt2Hr: 168,
        lt1Lactate: 1.8,
        lt2Lactate: 4.2,
        baselineLactate: 1.2,
        lt1Load: 11,
        lt2Load: 14,
        unit: 'km/h',
        method: 'synthetic',
      ),
    },
    bike: null,
    ercolinaThreshold: 90,
    ercolinaDate: DateTime(2026, 11, 20),
    today: DateTime(2026, 12, 1),
  );

  final families = [...WorkoutFamily.standardFamilies, ...sharpeningFamilies()];
  // Jede Variante jeder Familie mit Wiederholungen: Schwelle, VO2max,
  // Renntempo, 30/15 und die Ercolina-Protokolle.
  final cases = <(String, UnitKind, TrainingTargets, int)>[];
  for (final f in families) {
    final seen = <String>{};
    for (final v in f.allowedVariants) {
      final p = f.buildPrescription(
        availableMinutes: v.totalDurationMinutes,
        diagnostics: const DiagnosticsState(),
        doseCeilingMinutes: v.totalDurationMinutes,
      );
      final t = targetsFor(p, refs);
      if (t == null || !t.phases.any((x) => x.isInterval && x.repeats > 1)) {
        continue;
      }
      if (!seen.add(p.title)) continue;
      final unit = switch (f.type.name) {
        final n when n.contains('vo2') => UnitKind.vo2max,
        _ => UnitKind.threshold,
      };
      cases.add(('${f.id} · ${p.title}', unit, t, p.totalDurationMinutes));
    }
  }

  test('die Bibliothek hat alle Intervalltypen', () {
    final ids = cases.map((c) => c.$1).join('\n');
    for (final kind in [
      'thresh',
      'vo2',
      'vo2short',
      'racepace',
      'fam_ercolina_vo2',
      'fam_ercolina_threshold',
      'fam_ercolina_speed',
    ]) {
      expect(ids, contains(kind), reason: ids);
    }
    expect(cases.length, greaterThan(25));
  });

  test('Ablauf: nach jedem Intervall seine Pause, nie alle Pausen danach', () {
    for (final (id, _, t, total) in cases) {
      final line = targetTimeline(t.phases);
      // Dieselbe Zeit wie die Vorgabe, nur in Reihenfolge.
      expect(
        line.fold(0, (a, p) => a + p.secondsEach),
        t.phases.fold(0, (a, p) => a + p.secondsEach * p.repeats),
        reason: id,
      );
      expect(t.totalMinutes, total, reason: id);
      for (final b in targetBlocks(t.phases)) {
        final rest = b.rest;
        if (rest == null) continue;
        final at = line.indexWhere((p) => identical(p.band, b.phase.band));
        final names = [
          for (final p in line.skip(at).take(b.repeats + rest.repeats)) p.name,
        ];
        expect(names, [
          for (var r = 0; r < b.repeats; r++) ...[
            b.phase.name,
            if (r < rest.repeats) 'Pause',
          ],
        ], reason: id);
      }
      // Zwei Pausen hintereinander gibt es nie.
      for (var i = 1; i < line.length; i++) {
        expect(
          line[i].name == 'Pause' && line[i - 1].name == 'Pause',
          isFalse,
          reason: '$id: ${line.map((p) => p.name).join(', ')}',
        );
      }
      // Das Profil zeigt dieselbe Folge.
      final seg = profileSegments(t);
      expect(seg.map((s) => s.name).toList(), [
        for (final p in line)
          if (p.secondsEach > 0) p.name,
      ], reason: id);
    }
  });

  test('Einheitenansicht: Intervall und Pause als ein Block im Wechsel', () {
    for (final (id, unit, t, total) in cases) {
      final sheet = SessionSheet.of(
        description: null,
        targets: t,
        unit: unit,
        modality: null,
        title: id,
        minutes: total,
      );
      final lines = sheet.steps.map((s) => s.line).toList();
      // Keine Pausenzeile für sich, wenn sie zu einem Intervall gehört.
      final paired = targetBlocks(t.phases).where((b) => b.rest != null);
      expect(
        sheet.steps.where((s) => s.rest != null).length,
        paired.length,
        reason: '$id\n${lines.join('\n')}',
      );
      expect(
        sheet.steps.where((s) => s.label == 'Pause'),
        isEmpty,
        reason: '$id\n${lines.join('\n')}',
      );
      for (final s in sheet.steps.where((s) => s.rest != null)) {
        expect(s.line, startsWith('${s.repeats} × im Wechsel: '), reason: id);
        expect(s.line, contains(', Pause '), reason: id);
      }
      // Genau ein Hauptteil, keine «0 min».
      expect(sheet.steps.where((s) => s.main), hasLength(1), reason: id);
      expect(lines.join(' '), isNot(contains(' 0 min')), reason: id);
    }
  });

  test('Hauptteil ist der Intervallblock mit der meisten Arbeit', () {
    final e10 = cases.firstWhere((c) => c.$1.contains('E10')).$3;
    final main = e10.mainPhase!;
    expect((main.repeats, main.minutes), (5, 5));
    final sheet = SessionSheet.of(
      description: null,
      targets: e10,
      unit: UnitKind.vo2max,
      modality: null,
      title: 'E10',
      minutes: e10.totalMinutes,
    );
    expect(sheet.steps.map((s) => s.line).toList(), [
      startsWith('Aufwärmen 12 min'),
      startsWith('3 × im Wechsel: Intervall 20 s'),
      startsWith('5 × im Wechsel: Intervall 5 min'),
      startsWith('Ausklang 10 min'),
    ]);
    expect(sheet.steps[2].main, isTrue);
    expect(sheet.steps[1].rest!.duration, '40 s');
  });

  test('30/15: drei Serien, dazwischen je 3 min', () {
    final t = cases.firstWhere((c) => c.$1.contains('ski_skating_vo2short')).$3;
    expect(
      targetTimeline(t.phases).map((p) => '${p.name} ${p.durationLabel}'),
      [
        'Einrollen 20 min',
        'Intervall (13 × 30/15 s) 9:45 min',
        'Pause 3 min',
        'Intervall (13 × 30/15 s) 9:45 min',
        'Pause 3 min',
        'Intervall (13 × 30/15 s) 9:45 min',
        'Ausrollen 35 min',
      ],
    );
    final sheet = SessionSheet.of(
      description: null,
      targets: t,
      unit: UnitKind.vo2max,
      modality: null,
      title: 'Skating kurze Intervalle',
      minutes: 90,
    );
    expect(
      sheet.steps[1].line,
      startsWith('3 × im Wechsel: Serie 13 × 30/15 s 9:45 min'),
    );
  });

  testWidgets('auf dem Handy: Intervall über Pause über Auslaufen', (
    tester,
  ) async {
    final t = cases
        .firstWhere(
          (c) => c.$1.startsWith('fam_skate_thresh') && c.$1.contains('4 × 8'),
          orElse: () =>
              cases.firstWhere((c) => c.$1.startsWith('fam_skate_thresh')),
        )
        .$3;
    final sheetData = SessionSheet.of(
      description: null,
      targets: t,
      unit: UnitKind.threshold,
      modality: 'Skating',
      title: 'Skating Schwelle',
      minutes: t.totalMinutes,
    );
    usePhone(tester, phones.first, 1);
    await tester.pumpWidget(
      phoneApp(
        Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                SessionSheetView(sheet: sheetData, framed: true),
                const SizedBox(height: 16),
                TrainingTargetsView(targets: t),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    double y(Finder f) => tester.getTopLeft(f.first).dy;
    final sheet = find.byType(SessionSheetView);
    Finder inSheet(Pattern text) =>
        find.descendant(of: sheet, matching: find.textContaining(text));
    expect(inSheet(RegExp(r'^\d × im Wechsel$')), findsOneWidget);
    expect(
      y(inSheet(sheetData.steps.first.label)),
      lessThan(y(inSheet(RegExp(r'^Intervall$')))),
    );
    expect(
      y(inSheet(RegExp(r'^Intervall$'))),
      lessThan(y(inSheet(RegExp(r'^Pause$')))),
    );
    expect(y(inSheet(RegExp(r'^Pause$'))), lessThan(y(inSheet(sheetData.steps.last.label))));
    // Vorgabentabelle: die Pause steht direkt unter dem Intervall.
    final table = find.byType(TrainingTargetsView);
    final rows = find.descendant(
      of: table,
      matching: find.textContaining(
        RegExp(r'im Wechsel|danach Pause|Ausrollen ·'),
      ),
    );
    final texts = [
      for (final e in rows.evaluate()) (e.widget as Text).data!.trim(),
    ];
    expect(texts, [
      startsWith('${t.mainPhase!.repeats} × im Wechsel: Intervall'),
      startsWith('danach Pause'),
      startsWith('Ausrollen'),
    ]);
    // Im Profil folgt auf jeden Intervallbalken ein Pausenbalken.
    expect(find.byType(SessionProfile), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Bild für Jan (XC_SHEET_OUT)', (tester) async {
    final out = Platform.environment['XC_SHEET_OUT'];
    if (out == null) return;
    await loadAppFonts();
    for (final (name, match, unit) in [
      ('schwelle', 'fam_skate_thresh', UnitKind.threshold),
      ('ercolina-vo2', 'fam_ercolina_vo2', UnitKind.vo2max),
      ('30-15', 'fam_ski_skating_vo2short', UnitKind.vo2max),
    ]) {
      final t = cases.firstWhere((c) => c.$1.startsWith(match)).$3;
      tester.view.devicePixelRatio = 2;
      tester.view.physicalSize = const Size(390, 1400) * 2;
      addTearDown(tester.view.reset);
      final key = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: xcTheme(),
          home: Scaffold(
            body: RepaintBoundary(
              key: key,
              child: PaletteScope(
                child: Container(
                  color: Colors.white,
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SessionSheetView(
                        sheet: SessionSheet.of(
                          description: null,
                          targets: t,
                          unit: unit,
                          modality: null,
                          title: name,
                          minutes: t.totalMinutes,
                        ),
                        framed: true,
                      ),
                      const SizedBox(height: 12),
                      SessionProfile(targets: t),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        final b =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final img = await b.toImage(pixelRatio: 2);
        final png = await img.toByteData(format: ui.ImageByteFormat.png);
        File('$out/intervalle-$name.png')
          ..createSync(recursive: true)
          ..writeAsBytesSync(png!.buffer.asUint8List());
      });
    }
  });
}
