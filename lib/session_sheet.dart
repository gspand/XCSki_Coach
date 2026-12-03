/// XC-EINHEIT-1 · Eine Einheit auf einen Blick (Plan aufgeklappt und Heute).
///
/// Jan, Build 76: «das ist ja 90 % Müll». Die alte Ansicht zeigte denselben
/// Text dreimal (Karte, Beschreibung, Ablauf › Hauptteil), mischte fünf
/// Zonensysteme (Z1/Z2, I1–I5, RPE, % HFmax, zwei Pulsbereiche), sprach auf
/// der Ercolina von «Einlaufen» und «Steigungen drosseln» und füllte den
/// Rest mit einem Laktatblock und Begründungen in Coach-Sprache.
///
/// Jetzt steht jede Aussage genau einmal da, in dieser Reihenfolge:
///   1. Was: Aufwärmen, Hauptteil, Ausklang – Minuten und ein Pulsbereich
///      (aus den eigenen Schwellen, drei Zonen über LT1/LT2).
///   2. Wie: zwei, drei Sätze zur Ausführung.
///   3. Passt es: eine Regel zum Selbstprüfen.
///   4. Warum heute: ein Satz.
///   5. Klein darunter: Laktat (eine Zeile, nur mit eigenen Laktatwerten),
///      woher der Puls kommt, Studien.
///
/// [SessionSheet.of] ist rein und deterministisch; das Release-Gate prüft
/// damit jeden sichtbaren Tag (keine doppelten Absätze, keine Gelände- oder
/// Laufwörter auf Geräten drinnen).
library;

import 'package:flutter/material.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/workout_selection/workout_description.dart';

import 'coach_plan.dart';
import 'targets_view.dart';
import 'training_targets.dart';
import 'unit_kind.dart';
import 'xc_design.dart';

/// Eine Zeile im Ablauf: «Einrollen · 10 min · unter 127 bpm».
class SheetStep {
  const SheetStep({
    required this.label,
    required this.duration,
    required this.target,
    this.main = false,
    this.zone,
    this.each,
    this.repeats = 1,
    this.rest,
  });

  /// [duration] ist die ganze Angabe («4 × 8 min»), [each] eine
  /// Wiederholung («8 min»).
  final String label, duration, target;
  final bool main;

  /// «Zone 1» … «Zone 3», nur beim Hauptteil und bei Tempoteilen.
  final String? zone;

  final String? each;
  final int repeats;

  /// Die Erholung nach jeder Wiederholung: Intervall und Pause stehen als
  /// ein Block im Wechsel, so wie man sie macht.
  final SheetStep? rest;

  /// Die Zeile in Textform (Gate, Tests, Vorlesen).
  String get line => rest == null
      ? '$label $duration $target'
      : '$repeats × im Wechsel: $label ${each ?? duration} $target, '
            '${rest!.label} ${rest!.duration} ${rest!.target}';
}

class SessionSheet {
  const SessionSheet({
    required this.steps,
    this.how,
    this.test,
    this.fits,
    this.why,
    this.lactate,
    this.basis,
  });

  final List<SheetStep> steps;

  /// Zwei, drei Sätze zur Ausführung.
  final String? how;

  /// Bei Tests: genau wie getestet und was gemessen wird.
  final String? test;

  /// Eine Regel, an der man merkt, dass es passt.
  final String? fits;

  /// Ein Satz: warum diese Einheit heute.
  final String? why;

  /// Laktat in einer Zeile – nur, wenn der Bereich aus eigenen Werten kommt.
  final String? lactate;

  /// Woher der Pulsbereich kommt, in einer Zeile.
  final String? basis;

  /// Die Hauptzeile für die zugeklappte Karte: «35 min · 127–141 bpm».
  String? get summary {
    final m = steps.where((s) => s.main).firstOrNull;
    if (m == null || !m.target.contains(RegExp(r'\d'))) return null;
    return [m.duration, m.target].join(' · ');
  }

  /// Die Textabsätze ohne die Ablaufzeilen.
  List<String> get texts => [?how, ?test, ?fits, ?why, ?lactate, ?basis];

  /// Alle Absätze, wie sie auf dem Bildschirm stehen (für das Gate).
  List<String> get paragraphs => [
    for (final s in steps) s.line,
    ?how,
    ?test,
    ?fits,
    ?why,
    ?lactate,
    ?basis,
  ];

  static SessionSheet ofDay(PlanDay d) => of(
    description: d.description,
    targets: d.targets,
    unit: d.unit,
    modality: d.modality,
    title: d.title,
    minutes: d.mainMinutes,
    reason: d.reason,
  );

  static SessionSheet of({
    required WorkoutDescription? description,
    required TrainingTargets? targets,
    required UnitKind? unit,
    required String? modality,
    required String title,
    required int minutes,
    String? reason,
  }) {
    final m = XcModality.values.where((x) => x.label == modality).firstOrNull;
    final indoor = isIndoorSession(m, title);
    final words = _Words.of(m, indoor);
    final level = unit ?? UnitKind.easy;
    final steps = targets != null && targets.phases.isNotEmpty
        ? _stepsFromTargets(targets, level, words)
        : _stepsFromText(description, minutes, level, words);
    final main = targets?.mainPhase;
    final isTest = description?.isTest ?? false;
    // Ein Test hat sein Protokoll; ein zweites «So geht’s» wiederholt es.
    var how =
        description == null || (isTest && (description.test ?? '').isNotEmpty)
        ? null
        : _how(description, indoor, isTest);
    // Ercolina-Protokolle (E1 …): das Gerät führt durch die Abschnitte.
    final program = RegExp(r'^(E\d+)\b').firstMatch(title)?[1];
    if (program != null && m == XcModality.ercolinaDoublePoling) {
      how = [
        'Am Gerät das Programm $program wählen; die Watt pro Abschnitt gibt '
            'die Ercolina vor.',
        ?how,
      ].join(' ');
    }
    return SessionSheet(
      steps: steps,
      how: how,
      test: isTest ? _testText(description?.test ?? '') : null,
      fits: isTest
          ? null
          : steps.any((s) => s.label == 'Tempo')
          ? 'Im Grundteil ganze Sätze, in den Tempoteilen nur noch kurze – '
                'und am Ende noch sauber in der Technik.'
          : _fits(level, main?.band, words),
      why: _why(level, reason, how),
      lactate: _lactateLine(targets, main?.band),
      basis: _basis(targets),
    );
  }
}

/// Titel ohne Laborsprache: «E14 Progressiv I1-I5 60min» → «E14 Progressiv
/// 60 min».
String displayTitle(String title) => title
    .replaceAll('Zuegig', 'Zügig')
    .replaceAll(RegExp(r'\s*\bI[1-5](\s*[–-]\s*I[1-5])?\b'), '')
    .replaceAllMapped(RegExp(r'(\d+)min\b'), (m) => '${m[1]} min')
    .replaceAll(RegExp(r'\s{2,}'), ' ')
    .trim();

/// Drinnen: Ercolina, Kraft, Rolle. Dort gibt es kein Gelände und kein
/// Einlaufen.
bool isIndoorSession(XcModality? m, String title) =>
    m == XcModality.ercolinaDoublePoling ||
    m == XcModality.strength ||
    (m == XcModality.cycling && title.contains('Rolle'));

/// Wörter, die auf einem Gerät drinnen falsch sind.
final indoorWrongWords = RegExp(
  r'\b(Gelände|Anstieg\w*|Steigung\w*|bergauf|bergab|Loipe|Spur|Einlaufen|Auslaufen|einlaufen|auslaufen)\b',
);

class _Words {
  const _Words(this.warm, this.cool, this.slower);
  final String warm, cool, slower;

  static _Words of(XcModality? m, bool indoor) {
    if (m == XcModality.strength) {
      return const _Words('Aufwärmen', 'Ausklang', 'ruhiger');
    }
    if (m == XcModality.running) {
      return const _Words('Einlaufen', 'Auslaufen', 'langsamer');
    }
    if (m != null && m.sportGroup == 'skiing' && !m.isErcolina) {
      final roller = m.name.startsWith('rollerSki');
      return _Words(
        roller ? 'Einrollen' : 'Einlaufen',
        roller ? 'Ausrollen' : 'Auslaufen',
        'langsamer',
      );
    }
    if (m == XcModality.ercolinaDoublePoling) {
      return const _Words('Einrollen', 'Ausrollen', 'leichter ziehen');
    }
    if (m == XcModality.cycling) {
      return const _Words('Einrollen', 'Ausrollen', 'leichter treten');
    }
    return const _Words('Aufwärmen', 'Ausklang', 'langsamer');
  }
}

String _zoneOf(UnitKind k) => switch (k) {
  UnitKind.threshold || UnitKind.racePace => 'Zone 2',
  UnitKind.vo2max => 'Zone 3',
  _ => 'Zone 1',
};

String _hr(TargetBand b) => switch ((b.hrLow, b.hrHigh)) {
  (final lo?, final hi?) => '$lo–$hi bpm',
  (null, final hi?) => 'unter $hi bpm',
  (final lo?, null) => 'über $lo bpm',
  _ => '',
};

/// Ohne Puls: das Gefühl in einem Wort.
String _feelOf(UnitKind k) => switch (k) {
  UnitKind.threshold => 'kontrolliert hart',
  UnitKind.racePace => 'Renntempo',
  UnitKind.vo2max => 'hart',
  _ => 'locker',
};

int? _percentOf(String name) =>
    int.tryParse(RegExp(r'(\d+) %').firstMatch(name)?[1] ?? '');

/// «Abschnitt (65 % Schwelle)» → «Locker», «Zügig», «Schwelle», «Hart».
String _blockLabel(String name) => switch (_percentOf(name)) {
  null => 'Block',
  < 76 => 'Locker',
  < 100 => 'Zügig',
  < 115 => 'Schwelle',
  _ => 'Hart',
};

/// Zone einer Programmstufe aus %FTP, wie die Zonenzählung des Plans
/// (planned_zones.dart: unter 76 % Zone 1, 76–99 % Zone 2, ab 100 % Zone 3).
String? _blockZone(String name) => switch (_percentOf(name)) {
  null => null,
  < 76 => 'Zone 1',
  < 100 => 'Zone 2',
  _ => 'Zone 3',
};

/// Ohne Watt und Puls: die Stufe in Prozent der Schwelle, wie am Gerät.
String _blockTarget(String name) => switch (_percentOf(name)) {
  null => '',
  final pc => '$pc % der Schwelle',
};

String _watt(TargetBand b) => b.wattLow == null || b.wattHigh == null
    ? ''
    : '${b.wattLow}–${b.wattHigh} W';

List<SheetStep> _stepsFromTargets(TrainingTargets t, UnitKind level, _Words w) {
  final main = t.mainPhase;
  final easyMain = !level.isHard;
  // Ein Pulsbereich: Auf- und Abwärmen bleiben darunter. Bei lockeren
  // Einheiten heißt das «unter dem Hauptteil», nicht ein zweiter,
  // überlappender Bereich.
  // The main phase as shown: for an Ercolina protocol of easy blocks it is
  // the merged «Hauptteil» below, not [TrainingTargets.mainPhase] (null
  // there). Before, warm-up and cool-down of «E4 Lange locker» took the
  // main part's upper bound and overlapped it (gate, 03.12.2026).
  TargetPhase? shownMain;
  String easy(TargetBand b) {
    final top = [
      ?b.hrHigh,
      if (easyMain) ?(shownMain ?? main)?.band.hrLow,
    ].fold<int?>(null, (a, x) => a == null || x < a ? x : a);
    return top == null ? 'locker' : 'unter $top bpm';
  }

  // Gleiche Abschnitte hintereinander werden eine Zeile.
  final phases = <TargetPhase>[];
  for (final p in t.phases) {
    final last = phases.lastOrNull;
    if (last != null &&
        last.name == p.name &&
        last.repeats == 1 &&
        p.repeats == 1 &&
        p.name.startsWith('Abschnitt') &&
        _hr(last.band) == _hr(p.band) &&
        _watt(last.band) == _watt(p.band)) {
      phases[phases.length - 1] = TargetPhase(
        name: p.name,
        minutes: last.minutes + p.minutes,
        seconds: last.seconds == null && p.seconds == null
            ? null
            : last.secondsEach + p.secondsEach,
        band: p.band,
      );
    } else {
      phases.add(p);
    }
  }
  // Lauter lockere Abschnitte (Ercolina-Protokoll «lange locker»): ein
  // Hauptteil mit dem ganzen Bereich statt sieben Zeilen.
  final middle = phases
      .where((p) => p.name != 'Einrollen' && p.name != 'Ausrollen')
      .toList();
  if (main == null &&
      middle.length > 1 &&
      middle.every(
        (p) =>
            p.name.startsWith('Abschnitt') && (_percentOf(p.name) ?? 100) < 76,
      )) {
    int? lo(int? Function(TargetBand) f) => middle
        .map((p) => f(p.band))
        .nonNulls
        .fold<int?>(null, (a, x) => a == null || x < a ? x : a);
    int? hi(int? Function(TargetBand) f) => middle
        .map((p) => f(p.band))
        .nonNulls
        .fold<int?>(null, (a, x) => a == null || x > a ? x : a);
    final merged = TargetPhase(
      name: 'Hauptteil',
      minutes: middle.fold(0, (a, p) => a + p.totalMinutes),
      band: TargetBand(
        hrLow: lo((b) => b.hrLow),
        hrHigh: hi((b) => b.hrHigh),
        wattLow: lo((b) => b.wattLow),
        wattHigh: hi((b) => b.wattHigh),
      ),
    );
    final at = phases.indexOf(middle.first);
    phases
      ..removeWhere(middle.contains)
      ..insert(at, merged);
  }
  // Ohne Hauptteil (Ercolina-Protokolle in Abschnitten): der längste
  // Abschnitt ist der Hauptteil.
  final mainPhase =
      main ??
      phases.where((p) => p.name == 'Hauptteil').firstOrNull ??
      ([
        ...phases.where((p) => p.name != 'Einrollen' && p.name != 'Ausrollen'),
      ]..sort((a, b) => b.totalMinutes.compareTo(a.totalMinutes))).firstOrNull;
  shownMain = mainPhase;
  String range(TargetBand b) =>
      [_watt(b), _hr(b)].where((s) => s.isNotEmpty).join(' · ');
  String dur(TargetPhase p) =>
      p.repeats > 1 ? '${p.repeats} × ${p.durationLabel}' : p.durationLabel;
  SheetStep step(TargetPhase p) => switch (p.name) {
    'Einrollen' => SheetStep(
      label: w.warm,
      duration: p.durationLabel,
      target: easy(p.band),
    ),
    'Ausrollen' => SheetStep(
      label: w.cool,
      duration: p.durationLabel,
      target: easy(p.band),
    ),
    'Pause' => SheetStep(label: 'Pause', duration: dur(p), target: 'locker'),
    final n when identical(p, main) || n == 'Hauptteil' => SheetStep(
      label: n.startsWith('Intervall') ? _intervalLabel(n) : 'Hauptteil',
      duration: dur(p),
      each: p.durationLabel,
      repeats: p.repeats,
      target: range(p.band).isNotEmpty
          ? range(p.band)
          : _blockTarget(n).isNotEmpty
          ? _blockTarget(n)
          : _feelOf(level),
      main: true,
      zone: _blockZone(n) ?? _zoneOf(level),
    ),
    // Abschnitte eines Ercolina-Protokolls und Teile, die neue Einheiten
    // mitbringen (z. B. Tempoteil der langen Einheit): eigener Bereich.
    final n => SheetStep(
      label: n.startsWith('Abschnitt')
          ? _blockLabel(n)
          : n.startsWith('Intervall')
          ? _intervalLabel(n)
          : n.toLowerCase().contains('tempo')
          ? 'Tempo'
          : n,
      duration: dur(p),
      each: p.durationLabel,
      repeats: p.repeats,
      target: range(p.band).isNotEmpty
          ? range(p.band)
          : n == 'Endspurt'
          ? 'hart'
          : n.toLowerCase().contains('tempo')
          ? 'zügig'
          : _blockTarget(n).isNotEmpty
          ? _blockTarget(n)
          : identical(p, mainPhase)
          ? _feelOf(level)
          : '',
      main: identical(p, mainPhase),
      zone: n == 'Endspurt'
          ? 'Zone 3'
          : n.toLowerCase().contains('tempo')
          ? 'Zone 2'
          : _blockZone(n) ?? (identical(p, mainPhase) ? _zoneOf(level) : null),
    ),
  };
  // Intervall und Pause im Wechsel, in der Reihenfolge, in der man sie macht.
  return [
    for (final b in targetBlocks(phases))
      if (b.rest case final rest?)
        () {
          final work = step(b.phase);
          return SheetStep(
            label: work.label,
            duration: work.duration,
            target: work.target,
            main: work.main,
            zone: work.zone,
            each: work.each,
            repeats: work.repeats,
            rest: SheetStep(
              label: 'Pause',
              duration: rest.durationLabel,
              target: _restTarget(rest),
            ),
          );
        }()
      else
        step(b.phase),
  ];
}

/// «Intervall (13 × 30/15 s)» → «Serie 13 × 30/15 s»: Serien kurzer
/// Intervalle sagen, was in der Serie steckt.
String _intervalLabel(String name) {
  final m = RegExp(r'\((\d+ × [^)]*)\)').firstMatch(name);
  return m == null ? 'Intervall' : 'Serie ${m[1]}';
}

/// Pausen sind locker; Ercolina-Protokolle geben auch dort Watt vor.
String _restTarget(TargetPhase p) {
  final w = _watt(p.band);
  return w.isEmpty ? 'locker' : 'locker · $w';
}

final _minRe = RegExp(r'(\d+)\s*min');

/// Ohne Zielwerte (eigener Tag, Test, Zweiteinheit): Minuten aus dem Text.
List<SheetStep> _stepsFromText(
  WorkoutDescription? d,
  int minutes,
  UnitKind level,
  _Words w,
) {
  if (d == null || minutes <= 0) return const [];
  int? first(String s) => int.tryParse(_minRe.firstMatch(s)?[1] ?? '');
  final warm = first(d.warmup) ?? 0;
  final cool = first(d.cooldown) ?? 0;
  final main = minutes - warm - cool;
  return [
    if (warm > 0 && main > 0)
      SheetStep(label: w.warm, duration: '$warm min', target: 'locker'),
    SheetStep(
      label: d.isTest ? 'Test' : 'Hauptteil',
      duration: '${main > 0 ? main : minutes} min',
      target: d.isTest ? '' : _feelOf(level),
      main: true,
      zone: d.isTest ? null : _zoneOf(level),
    ),
    if (cool > 0 && main > 0)
      SheetStep(label: w.cool, duration: '$cool min', target: 'locker'),
  ];
}

/// Das Testprotokoll in Alltagssprache: «RPE» heißt Anstrengung 1–10.
String? _testText(String t) {
  final s = _clean(t)
      .replaceAll(RegExp(r'\bund RPE\b'), 'und wie anstrengend es war (1–10)')
      .replaceAll(RegExp(r'\bRPE\b'), 'Anstrengung');
  return s.isEmpty ? null : s;
}

/// Zonen anderer Systeme («Zone 3, kontrolliert hart», «im Z2-Bereich»,
/// RPE, % HFmax) aus einem Satz – der Bereich steht einmal oben.
String _clean(String s) => s
    .replaceAll(RegExp(r'\s*\([^)]*(Zone|RPE|HF|Z\d|Sätze)[^)]*\)'), '')
    .replaceAllMapped(
      RegExp(r', (Nach|Zwischen|Danach|Dann|Dazwischen) '),
      (m) => '. ${m[1]} ',
    )
    .replaceAll(RegExp(r'\s+(im|in) (Z\d|Zone \d)([–-]\d)?(-Bereich)?'), '')
    // «160 min Zone 2 für …» aus der Bibliothek (fünf Zonen): die Zone des
    // Drei-Zonen-Modells steht im Ablauf, hier bleibt nur «gleichmäßig».
    .replaceAllMapped(
      RegExp(r'(\d+\s*min) (Z\d|Zone \d)\b'),
      (m) => '${m[1]} gleichmäßig',
    )
    .replaceAll(RegExp(r'\s*\b(Zone \d|Z\d)\b(-Bereich)?'), '')
    .replaceAll(RegExp(r'\s{2,}'), ' ')
    .trim();

final _warmCoolRe = RegExp(
  r'^(\d+\s*min\s+)?(locker\s+)?(einlaufen|einrollen|einfahren|aufwärmen|'
  r'auslaufen|ausrollen|ausfahren|ausklingen)',
  caseSensitive: false,
);

/// Sätze, die oben schon stehen oder nur Steuerung sind.
bool _dropSentence(String s) =>
    s.startsWith('Ohne Geräteprogramm') ||
    s.startsWith('Ziel:') ||
    s.startsWith('Angepasst an deinen Wochenumfang') ||
    _warmCoolRe.hasMatch(s) ||
    RegExp(r'^Puls\b').hasMatch(s) ||
    RegExp(r'^(Du kannst|Alle Stufen bleiben locker)').hasMatch(s) ||
    // Nur Minuten und Stufen («2 × (10 min Regeneration / 5 min …)»): das
    // steht als Zeilen im Ablauf.
    RegExp(
      r'^[\d\s×x()/,.:;–-]*((min|s|Regeneration|Grundlage|Tempo|Schwelle|'
      r'VO2max|Maximal|Technik|locker)[\d\s×x()/,.:;–-]*)+$',
    ).hasMatch(s);

/// Teilsätze wie «Puls in Zone 1» oder «du kannst ganze Sätze sprechen»:
/// das sagt die Regel darunter.
String _dropClauses(String s) => s
    .split(', ')
    .where(
      (c) => !RegExp(
        r'^(Puls\b|du kannst ganze Sätze|keine Atemnot|höchstens untere Zone|'
        r'Angepasst an deinen Wochenumfang)',
      ).hasMatch(c.trim()),
    )
    .join(', ');

String _cap(String s) =>
    s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';

List<String> _sentencesOf(String text) => [
  for (final p in text.split(RegExp(r'(?<=[.!?])\s+(?=[A-ZÄÖÜ0-9«(])')))
    if (p.trim().isNotEmpty) p.trim(),
];

String? _how(WorkoutDescription d, bool indoor, bool isTest) {
  final out = <String>[];
  for (var s in _sentencesOf(_clean(d.main))) {
    s = s.replaceFirst(RegExp(r'^Dann\s+'), '');
    if (_dropSentence(s)) continue;
    s = _dropClauses(s);
    // «60 min lockeres Kurbeln» – die Minuten stehen oben, ein zweiter,
    // abweichender Wert verwirrt.
    s = s.replaceFirst(RegExp(r'^\d+\s*min(:\s*|\s+)(?!×)'), '');
    s = _cap(s.trim());
    if (s.length < 4) continue;
    if (!RegExp(r'[.!?]$').hasMatch(s)) s = '$s.';
    if (!out.contains(s)) out.add(s);
    if (out.length == 3) break;
  }
  // Ort und Gelände: draußen ein Satz, drinnen nichts. Was der Hauptteil
  // schon sagt (Verpflegung, Gelände), steht nicht noch einmal da.
  final place = d.place.split('. ');
  if (!indoor && !isTest && place.length > 1) {
    final said = out.join(' ');
    var p = place
        .skip(1)
        .join('. ')
        .split(RegExp(r';\s*'))
        .map((x) => x.trim())
        .where(
          (x) =>
              x.isNotEmpty &&
              !sheetTopics.any((t) => t.hasMatch(x) && t.hasMatch(said)),
        )
        .join('; ');
    if (!RegExp(r'[.!?]$').hasMatch(p)) p = '$p.';
    if (p.length > 4 && !out.contains(p)) out.add(_cap(p));
  }
  if (out.isEmpty) return null;
  var text = out.join(' ');
  if (indoor) {
    // Sicher ist sicher: Texte älterer Pläne.
    text = _sentencesOf(
      text,
    ).where((s) => !indoorWrongWords.hasMatch(s)).join(' ');
  }
  return text.isEmpty ? null : text;
}

String? _fits(UnitKind level, TargetBand? band, _Words w) {
  final hi = band?.hrHigh;
  final watt = band?.wattHigh;
  return switch (level) {
    UnitKind.racePace =>
      'Das Tempo fühlt sich an wie im Rennen: zügig, aber bis ins Ziel '
          'zu halten.',
    UnitKind.threshold =>
      'Kurze Sätze gehen noch, und die letzte Wiederholung gelingt so gut '
          'wie die erste.',
    UnitKind.vo2max =>
      'Nur noch einzelne Worte – und alle Intervalle gleich stark.',
    UnitKind.test || UnitKind.race || UnitKind.rest => null,
    _ when watt != null && hi != null =>
      'Du kannst ganze Sätze sprechen. Steigt der Puls bei $watt W über '
          '$hi bpm: ${w.slower}.',
    _ when hi != null =>
      'Du kannst ganze Sätze sprechen. Steigt der Puls über $hi bpm: '
          '${w.slower}.',
    _ => 'Du kannst ganze Sätze sprechen.',
  };
}

/// Coach-Sprache, die dem Athleten nichts sagt.
final _jargon = RegExp(
  r'^(Entspricht|Hohe skispezifische|Höchste Wettkampfspezifität|'
  r'Kardiovaskuläres|Dient dem Erhalt|Nutzt das Zeitfenster|Dauer an|'
  r'Angepasst|Wochenplanung|Lockerer Tag|Entwicklungsbedarf|Er ersetzt|'
  r'\d+ statt \d+ min|Belastbarkeit)',
);

String? _why(UnitKind level, String? reason, String? how) {
  final base = switch (level) {
    UnitKind.easy =>
      'Lockere Stunden bauen die Ausdauer für dein Rennen auf, ohne die '
          'harten Tage zu stören.',
    UnitKind.long =>
      'Die lange Einheit gewöhnt Körper und Kopf an die Dauer des Rennens.',
    UnitKind.technique =>
      'Saubere Technik spart im Rennen auf jedem Kilometer Kraft.',
    UnitKind.threshold =>
      'Schwellenarbeit hebt das Tempo, das du lange halten kannst – das '
          'trägt dich durch ein langes Rennen.',
    UnitKind.vo2max =>
      'Kurze harte Blöcke vergrößern den Motor: Davon profitiert jedes '
          'Tempo.',
    UnitKind.racePace =>
      'Renntempo schult Technik und Tempogefühl für den Wettkampf.',
    UnitKind.test =>
      'Die Messung zeigt, ob das Training wirkt, und hält deine Bereiche '
          'aktuell.',
    UnitKind.race || UnitKind.rest => null,
  };
  // Ein konkreter Grund aus dem Plan schlägt den allgemeinen Satz.
  final specific =
      _sentencesOf(_clean(reason ?? '').replaceAll(RegExp(r'\s*\([^)]*\)'), ''))
          .where(
            (s) =>
                s.length > 12 &&
                !_jargon.hasMatch(s) &&
                !(how ?? '').contains(s.replaceFirst(RegExp(r'\.$'), '')),
          )
          .firstOrNull;
  if (specific == null) return base;
  // «Kontrolltest: alle zwei Wochen …» – nur der erste Satz.
  var s = specific.trim();
  if (!RegExp(r'[.!?]$').hasMatch(s)) s = '$s.';
  return s;
}

String? _lactateLine(TrainingTargets? t, TargetBand? band) {
  if (t == null || band == null) return null;
  if (!lactateIsPersonal(t)) return null;
  if (band.lactateLow == null && band.lactateHigh == null) return null;
  if (t.lactate?.measure == 'nein') return null;
  final when = RegExp(
    r'(nach \d+ min im Hauptteil|1 min nach dem letzten Intervall)',
  ).firstMatch(t.lactate?.when ?? t.lactateCheck ?? '')?[1];
  return 'Laktat, falls du misst: ${bandLactate(band)}'
      '${when == null ? '' : ', Probe $when'}.';
}

/// Themen, die in einer Einheit nur einmal vorkommen sollen: «trinken und
/// essen wie im Rennen» und «Verpflegung alle 20–30 min» sagen dasselbe.
final sheetTopics = [
  RegExp(r'Verpflegung|\bessen\b|trinken|Riegel', caseSensitive: false),
  RegExp(r'Gelände|Terrain|kupiert|wellig|Anstieg', caseSensitive: false),
];

/// Woher die Bereiche kommen – nur wenn sie aus eigenen Messungen stammen.
/// Die Schätzung aus der HFmax steht unter «Studien · Werte», nicht in der
/// Einheit (Build 78: der Hinweis las sich wie «keine Diagnostik», obwohl
/// es Tests gibt).
String? _basis(TrainingTargets? t) {
  if (t == null) return null;
  final src = t.sources;
  if (src.any((s) => RegExp(r'HFmax (\d+) bpm').hasMatch(s))) return null;
  final moved = src
      .map(
        (s) => RegExp(
          r'^Puls übertragen aus deinem (\w+) vom (\d+\.\d+\.\d+).*?(\d+) % tiefer',
        ).firstMatch(s),
      )
      .nonNulls
      .firstOrNull;
  if (moved != null) {
    return 'Puls aus deinem ${moved[1]} vom ${moved[2]} übertragen, '
        '${moved[3]} % tiefer. Eine Laktatprobe mit Puls auf diesem Gerät '
        'macht ihn genau.';
  }
  if (src.any((s) => s.contains('Keine HFmax'))) {
    return 'Noch keine HFmax und keine Schwelle bekannt: nach Gefühl steuern.';
  }
  final test = src
      .map(
        (s) => RegExp(
          r'^(Radtest|Lauftest|Schwellentest ohne Laktat) (\d+\.\d+\.\d+)',
        ).firstMatch(s),
      )
      .nonNulls
      .firstOrNull;
  if (test != null) {
    final lowered = src.any((s) => s.startsWith('Laktatprobe'));
    // XC-RADWATT-1: Puls und Watt können aus verschiedenen Messungen kommen;
    // die Einheit nennt die Quelle der Watt mit den Schwellen.
    final watt = src.where((s) => s.startsWith('Watt aus ')).firstOrNull;
    final values = watt == null
        ? null
        : RegExp(
            r'Radtest (\d+\.\d+\.\d+): LTP1 (\d+) W.*LTP2 (\d+) W',
          ).firstMatch(watt);
    final wattText = watt == null
        ? ''
        : values != null
        ? ' Watt aus dem Rad-Stufentest vom ${values[1]}: erste Schwelle (LT1) ${values[2]} W, '
              'zweite Schwelle (LT2) ${values[3]} W.'
        : watt.contains('Laktatproben')
        ? ' Watt aus deinen Laktatproben im Training.'
        : ' Watt aus deinen gleichmäßigen Fahrten der letzten sechs '
              'Monate, weil kein Rad-Stufentest der letzten zwölf Wochen Watt '
              'liefert.';
    return '${watt == null ? 'Bereiche' : 'Puls'} aus deinem ${test[1]} vom ${test[2]}'
        '${lowered ? ', erste Schwelle nach deiner letzten Laktatprobe gesenkt' : ''}.'
        '$wattText';
  }
  final samples = src
      .map((s) => RegExp(r'aus (\d+) eigenen Laktatproben').firstMatch(s))
      .nonNulls
      .firstOrNull;
  if (samples != null) {
    return 'Bereiche aus ${samples[1]} eigenen Laktatproben im Training.';
  }
  return null;
}

/// Der Laktatbereich stammt aus eigenen Werten (Test oder Proben), nicht
/// aus einer allgemeinen Tabelle.
bool lactateIsPersonal(TrainingTargets t) =>
    !t.sources.any((s) => s.contains('Olympiatoppen-Intensitätsskala'));

/// Die Einheit: Ablauf, Wie, Passt es, Warum. Plan (aufgeklappt) und Heute
/// zeigen dieselbe Ansicht.
class SessionSheetView extends StatelessWidget {
  const SessionSheetView({
    super.key,
    required this.sheet,
    this.framed = false,
    this.footer,
  });
  final SessionSheet sheet;
  final bool framed;

  /// Klein darunter: Studien, Alternative, selbst planen.
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final s = sheet;
    Widget head(String text) => Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 4),
      child: Text(text.toUpperCase(), style: XcType.label(c)),
    );
    Widget body(String text) => Text(
      text,
      style: XcType.small(
        c,
      ).copyWith(color: c.ink, fontSize: 14.5, height: 1.4),
    );
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final step in s.steps)
          if (step.rest case final rest?)
            _RepeatBlock(work: step, rest: rest, c: c)
          else
            _StepRow(step: step, c: c),
        if (s.test case final t?) ...[head('So wird getestet'), body(t)],
        if (s.how case final h?) ...[head('So geht’s'), body(h)],
        if (s.fits case final f?) ...[head('Passt es?'), body(f)],
        if (s.why case final w?) ...[head('Warum heute'), body(w)],
        if (s.lactate != null || s.basis != null) const SizedBox(height: 14),
        if (s.lactate case final l?)
          _SmallLine(icon: Icons.water_drop_outlined, text: l, c: c),
        if (s.basis case final b?)
          _SmallLine(icon: Icons.info_outline, text: b, c: c),
        ?footer,
      ],
    );
    if (!framed) return content;
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      decoration: xcSurface(c, radius: 18),
      child: content,
    );
  }
}

class _StepRow extends StatelessWidget {
  const _StepRow({required this.step, required this.c});
  final SheetStep step;
  final XcColors c;

  @override
  Widget build(BuildContext context) {
    final strong = step.main;
    final tone = strong ? c.ink : c.muted;
    return Container(
      margin: const EdgeInsets.only(bottom: 4),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: strong ? c.accent.withValues(alpha: .10) : null,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Links was und wie lange, rechts der Bereich: passt auch auf
          // dem iPhone SE mit großer Schrift ohne getrennte Wörter.
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  step.label,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: strong ? FontWeight.w800 : FontWeight.w600,
                    color: tone,
                  ),
                ),
                Text(
                  step.duration,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: strong ? FontWeight.w700 : FontWeight.w500,
                    color: tone,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (step.target.isNotEmpty)
                Text(
                  step.target,
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: strong ? FontWeight.w800 : FontWeight.w500,
                    color: strong ? c.ok : tone,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              if (step.zone case final z?)
                Text(
                  z,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: c.muted,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// «4 × im Wechsel»: Intervall und Pause untereinander, mit einer Klammer
/// links – so liest man die Reihenfolge, in der man sie macht.
class _RepeatBlock extends StatelessWidget {
  const _RepeatBlock({required this.work, required this.rest, required this.c});
  final SheetStep work, rest;
  final XcColors c;

  @override
  Widget build(BuildContext context) => Semantics(
    label: work.line,
    excludeSemantics: true,
    child: Container(
      margin: const EdgeInsets.only(bottom: 4),
      padding: const EdgeInsets.fromLTRB(10, 8, 0, 4),
      decoration: BoxDecoration(
        color: work.main ? c.accent.withValues(alpha: .06) : null,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.repeat, size: 16, color: c.accent),
              const SizedBox(width: 6),
              Text(
                '${work.repeats} × im Wechsel',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w800,
                  color: c.ink,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  width: 3,
                  margin: const EdgeInsets.only(left: 6, bottom: 4),
                  decoration: BoxDecoration(
                    color: c.accent.withValues(alpha: .5),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Column(
                    children: [
                      _StepRow(
                        step: SheetStep(
                          label: work.label,
                          duration: work.each ?? work.duration,
                          target: work.target,
                          main: work.main,
                          zone: work.zone,
                        ),
                        c: c,
                      ),
                      _StepRow(step: rest, c: c),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

class _SmallLine extends StatelessWidget {
  const _SmallLine({required this.icon, required this.text, required this.c});
  final IconData icon;
  final String text;
  final XcColors c;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(icon, size: 14, color: c.muted),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            text,
            style: XcType.small(c).copyWith(fontSize: 12.5, height: 1.35),
          ),
        ),
      ],
    ),
  );
}
