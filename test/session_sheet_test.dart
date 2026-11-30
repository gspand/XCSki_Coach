// XC-EINHEIT-1: die aufgeklappte Einheit (Jan, Build 76: «das ist ja 90 %
// Müll»). Fiktive Werte, keine echten Gesundheitsdaten.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/intelligence/workout_selection/workout_description.dart';
import 'package:xc_ski_coach/main.dart' show xcTheme;
import 'package:xc_ski_coach/session_sheet.dart';
import 'package:xc_ski_coach/training_targets.dart';
import 'package:xc_ski_coach/unit_kind.dart';
import 'package:xc_ski_coach/xc_design.dart';

import 'layout/phone_fit.dart';

/// So stand die Ercolina-Einheit in Build 76 auf dem Handy.
const _diagonal = WorkoutDescription(
  goal: 'Doppelstock-Ausdauer: Aerobe Basisausdauer',
  warmup:
      'Die ersten 10 min davon ruhig beginnen, Z1 Aktive Erholung · 50–65% '
      'HRmax · RPE 1.5–2.5 (extrem locker)',
  main:
      'Ohne Geräteprogramm, im freien Fahren. Ziel: Armarbeit des klassischen '
      'Diagonalschritts und Ausdauer jeder Seite für sich. 10 min einrollen im '
      'lockeren Doppelstock. 35 min im Wechsel: 5 min Diagonal-Armzug – die '
      'Arme ziehen abwechselnd wie beim Diagonalschritt, Schulter tief, Zug '
      'bis zur Hüfte, gleichmäßiger Rhythmus –, dann 2 min lockerer '
      'Doppelstock. Puls in Zone 1. Zieht eine Seite deutlich schwächer, das '
      'Tempo nach der schwächeren richten',
  intensity:
      'Z2 Grundlagenausdauer (RPE) · RPE 2.0–3.0 (sehr locker bis locker). '
      'Volle Sätze mühelos möglich',
  pauses: 'Keine Pausen: durchgehend im angegebenen Bereich.',
  cooldown: '5 min ausrollen im Doppelstock mit sehr leichten Zügen',
  place:
      'Ercolina-Doppelstockgerät; Pulsgurt oder Uhr. Flaches bis welliges '
      'Gelände, Steigungen drosseln',
);

TrainingTargets _targets({required List<String> sources, double? la = 2.0}) =>
    TrainingTargets(
      phases: [
        const TargetPhase(
          name: 'Einrollen',
          minutes: 10,
          band: TargetBand(hrLow: 118, hrHigh: 133),
        ),
        TargetPhase(
          name: 'Hauptteil',
          minutes: 35,
          band: TargetBand(hrLow: 127, hrHigh: 141, lactateHigh: la),
        ),
        const TargetPhase(
          name: 'Ausrollen',
          minutes: 5,
          band: TargetBand(hrLow: 118, hrHigh: 133),
        ),
      ],
      steering: 'Puls und Sprechtest geben die Belastung vor.',
      deviations: const [
        'Puls über 141 bpm bei gewohntem Tempo: langsamer, besonders an '
            'Anstiegen.',
      ],
      sources: sources,
      lactate: const LactateAdvice(
        measure: 'optional',
        why: 'Prüft die Grundlage.',
        when:
            'Lactate Scout: eine Probe nach 27 min im Hauptteil, ohne lange '
            'anzuhalten. Ziel ≤ 2,0 mmol/L.',
      ),
    );

const _hfmax = [
  'Laktatbereich nach der Olympiatoppen-Intensitätsskala (I1–I5).',
  'Puls aus HFmax 190 bpm (aus eigenen Aufzeichnungen geschätzt) nach der '
      'Olympiatoppen-Skala; keine sportartspezifische Schwelle gemessen.',
];

SessionSheet _sheet(TrainingTargets t) => SessionSheet.of(
  description: _diagonal,
  targets: t,
  unit: UnitKind.easy,
  modality: 'Ercolina Doppelstock',
  title: 'Diagonal-Armzug 50 min (freies Fahren)',
  minutes: 50,
  reason:
      'Dient dem Erhalt vorhandener Fähigkeiten: Doppelstock-Ausdauer. Hohe '
      'skispezifische Verwandtschaft (Ercolina Doppelstock). Entspricht '
      'Athleten-Präferenz',
);

void main() {
  test('Ercolina: drei Zeilen, ein Pulsbereich, kein Gelände, kein Laktat '
      'aus der Tabelle', () {
    final s = _sheet(_targets(sources: _hfmax));
    expect(
      [for (final x in s.steps) '${x.label} ${x.duration} ${x.target}'],
      [
        'Einrollen 10 min unter 127 bpm',
        'Hauptteil 35 min 127–141 bpm',
        'Ausrollen 5 min unter 127 bpm',
      ],
    );
    expect(s.steps[1].zone, 'Zone 1');
    final text = s.paragraphs.join('\n');
    expect(text, isNot(matches(indoorWrongWords)));
    expect(text, isNot(contains('RPE')));
    expect(text, isNot(contains('HRmax')));
    expect(text, isNot(contains('Z2')));
    expect(text, isNot(contains('Athleten-Präferenz')));
    expect(text, isNot(contains('Ohne Geräteprogramm')));
    expect(s.how, startsWith('Im Wechsel: 5 min Diagonal-Armzug'));
    expect(s.fits, contains('141 bpm'));
    expect(s.lactate, isNull, reason: 'Tabellenwert, keine eigene Messung');
    expect(s.basis, contains('HFmax 190 bpm'));
    expect(s.basis, contains('Ercolina Doppelstock'));
    expect(s.summary, '35 min · 127–141 bpm');
  });

  test(
    'Laktat als eine Zeile, wenn der Bereich aus dem eigenen Test kommt',
    () {
      final s = _sheet(
        _targets(
          sources: const [
            'Radtest 12.10.2026: LTP1 150 bpm / 2,0 mmol/L, LTP2 170 bpm / '
                '4,0 mmol/L.',
          ],
        ),
      );
      expect(
        s.lactate,
        'Laktat, falls du misst: ≤ 2,0 mmol/L, Probe nach 27 min im Hauptteil.',
      );
      expect(s.basis, 'Bereiche aus deinem Radtest vom 12.10.2026.');
    },
  );

  testWidgets('Bild der aufgeklappten Einheit (XC_SHEET_OUT)', (tester) async {
    final out = Platform.environment['XC_SHEET_OUT'];
    if (out == null) return;
    await loadAppFonts();
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(390, 900) * 2;
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        theme: xcTheme(),
        home: Scaffold(
          body: RepaintBoundary(
            key: key,
            child: PaletteScope(
              child: Container(
                color: Colors.white,
                padding: const EdgeInsets.all(16),
                child: SessionSheetView(
                  sheet: _sheet(_targets(sources: _hfmax)),
                  framed: true,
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
      File('$out/einheit.png')
        ..createSync(recursive: true)
        ..writeAsBytesSync(png!.buffer.asUint8List());
    });
  });
}
