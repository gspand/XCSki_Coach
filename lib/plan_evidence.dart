/// Shared look of a sport and the study findings behind a planned session.
library;

import 'package:flutter/material.dart';

import 'coach_plan.dart';

/// Icon for a modality label («Radfahren», «Langlauf Skating», …).
IconData sportIcon(String? label) {
  final l = (label ?? '').toLowerCase();
  if (l.contains('ercolina') || l.contains('doppelstock')) {
    return Icons.fitness_center;
  }
  if (l.contains('ski') || l.contains('langlauf') || l.contains('roller')) {
    return Icons.downhill_skiing;
  }
  if (l.contains('rad') || l.contains('cycl') || l.contains('bike')) {
    return Icons.directions_bike;
  }
  if (l.contains('lauf') || l.contains('run')) return Icons.directions_run;
  if (l.contains('kraft') || l.contains('strength')) {
    return Icons.sports_gymnastics;
  }
  return Icons.timer_outlined;
}

/// A finding of a source in `docs/evidence` and what follows for the plan.
class StudyNote {
  const StudyNote(this.claim, this.cite, this.finding, this.consequence);

  /// Claim id in `docs/evidence/claims.json`.
  final String claim;
  final String cite, finding, consequence;
}

const _spacing = StudyNote(
  'C-XC05',
  'Walther et al. 2025',
  'Bei Langläufern lagen im Mittel 3,6 Tage (Vorbereitung) bzw. 3,0 Tage '
      '(Wettkampfperiode) zwischen intensiven Einheiten.',
  'Darum plant der Coach mindestens zwei lockere Tage zwischen harten Einheiten.',
);
const _thresholds = StudyNote(
  'C-LA01',
  'Faude et al. 2009',
  'Verschiedene Schwellendefinitionen messen verschiedene Merkmale.',
  'Deine Bereiche stammen aus LTP1/LTP2 deines eigenen Tests; nicht mit anderen '
      'Schwellen (z. B. 4 mmol/L) vermischen.',
);
const _scout = StudyNote(
  'C-LA04',
  'Mentzoni et al. 2024',
  'Der Lactate Scout 4 zeigte im Mittel rund 10 % niedrigere Werte als das '
      'Laborgerät Biosen.',
  'Für deinen Scout Sport ist das nicht geprüft; eine Probe knapp unter dem '
      'Zielbereich ist daher kein Grund, schneller zu werden.',
);
const _strength = StudyNote(
  'C-XC10',
  'Losnegard et al. 2011',
  'Krafttraining steigerte das Maximum im Zug um 19 %; der Doppelstocktest '
      'profitierte stärker als der Gesamttest.',
  'Doppelstock-Kraftausdauer auf der Ercolina überträgt am direktesten auf den Skating-Oberkörper.',
);
const _strengthMeta = StudyNote(
  'C-XC09',
  'Stöggl et al. 2022',
  'Über Studien gemittelt lag der Effekt von Krafttraining auf skispezifische '
      'Leistung bei 0,56 – mit großer Streuung.',
  'Kraft wirkt, aber nicht bei jedem gleich; die App vergleicht Kraft- und Skitest getrennt.',
);
const _durability = StudyNote(
  'C-M16',
  'Maunder et al. 2021',
  'Wann und wie stark die Leistung unter Vorermüdung nachlässt, ist eine '
      'eigene Eigenschaft der Ausdauer.',
  'Lange Einheiten trainieren genau das, was auf den letzten 15 km der 50 km entscheidet.',
);
const _blocks = StudyNote(
  'C-XC04',
  'Rønnestad et al. 2016',
  'Mit gebündelten Intensitätsblöcken verbesserte sich die relative '
      'Spitzenleistung um 4 ± 4 % (Vergleich −3 ± 6 %).',
  'Intensive Einheiten wirken über die Folge der Wochen, nicht als Einzelreiz.',
);

/// Study findings that apply to [d]; empty for rest days.
List<StudyNote> studiesFor(PlanDay d) {
  if (d.isRest || d.isUnplanned) return const [];
  final modality = (d.modality ?? '').toLowerCase();
  return [
    if (d.intense) ...[_spacing, _blocks],
    if (modality.contains('ercolina') || modality.contains('doppelstock')) ...[
      _strength,
      _strengthMeta,
    ],
    if (d.minutes >= 90) _durability,
    if (d.targets?.phases.any((p) => p.band.lactateHigh != null) ?? false) ...[
      _thresholds,
      _scout,
    ],
  ];
}
