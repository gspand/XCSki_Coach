/// Der Ablauf einer Einheit, so dass man sie ohne Rückfrage durchführen kann.
///
/// Jede Einheit, die im Plan landet, braucht: Ziel, Einlaufen, Hauptteil mit
/// Dauer, Intensität (Zone, HF oder Gefühl), Pausen, Auslaufen, Material und
/// Ort. Ein Test sagt zusätzlich, wie getestet und was gemessen wird. Ein
/// Titel wie «Feldstufentest» allein reicht nicht: Wer ihn liest, weiss
/// nicht, was zu tun ist. [WorkoutDescription.missing] nennt, was fehlt; die
/// Tests in `workout_description_test.dart` lassen keine Einheit durch, bei
/// der etwas fehlt.
library;

import '../../domain/xc_modality.dart';
import '../../training/technique_focus.dart';
import '../../workout_engine/workout_engine.dart';
import '../../workout_engine/workout_library.dart';
import 'intensity_prescription.dart';
import 'workout_prescription.dart';

class WorkoutDescription {
  const WorkoutDescription({
    required this.goal,
    required this.warmup,
    required this.main,
    required this.intensity,
    required this.pauses,
    required this.cooldown,
    required this.place,
    this.test,
    this.isTest = false,
  });

  /// Wozu die Einheit dient.
  final String goal;
  final String warmup;

  /// Hauptteil mit Dauer und Aufbau.
  final String main;

  /// Zone, Herzfrequenz oder Gefühl.
  final String intensity;

  /// Pausen zwischen den Belastungen, oder dass es keine gibt.
  final String pauses;
  final String cooldown;

  /// Material und Ort.
  final String place;

  /// Bei Tests: wie getestet und was gemessen wird.
  final String? test;
  final bool isTest;

  /// Die Teile in Anzeigereihenfolge.
  List<({String label, String text})> get parts => [
    (label: 'Ziel', text: goal),
    (label: 'Einlaufen', text: warmup),
    (label: 'Hauptteil', text: main),
    (label: 'Intensität', text: intensity),
    (label: 'Pausen', text: pauses),
    (label: 'Auslaufen', text: cooldown),
    (label: 'Material und Ort', text: place),
    if (isTest) (label: 'So wird getestet', text: test ?? ''),
  ];

  /// Was fehlt; leer, wenn die Einheit vollständig beschrieben ist.
  List<String> get missing => [
    for (final p in parts)
      if (p.text.trim().length < 8) p.label,
    if (!RegExp(r'\d+\s*(min|s|h|Wdh|×)').hasMatch(main)) 'Dauer im Hauptteil',
  ];

  bool get isComplete => missing.isEmpty;

  Map<String, Object?> toJson() => {
    'goal': goal,
    'warmup': warmup,
    'main': main,
    'intensity': intensity,
    'pauses': pauses,
    'cooldown': cooldown,
    'place': place,
    'test': test,
    'isTest': isTest,
  };

  static WorkoutDescription? fromJson(Map<String, dynamic>? j) => j == null
      ? null
      : WorkoutDescription(
          goal: j['goal'] as String? ?? '',
          warmup: j['warmup'] as String? ?? '',
          main: j['main'] as String? ?? '',
          intensity: j['intensity'] as String? ?? '',
          pauses: j['pauses'] as String? ?? '',
          cooldown: j['cooldown'] as String? ?? '',
          place: j['place'] as String? ?? '',
          test: j['test'] as String?,
          isTest: j['isTest'] == true,
        );
}

/// Material und Ort je Sportart, ergänzt um die Geländevorgabe der Einheit.
String placeOf(XcModality modality, String? terrain) {
  final material = switch (modality) {
    XcModality.skiSkating => 'Skatingski und Skatingstöcke, Loipe',
    XcModality.skiClassic =>
      'Klassikski mit passendem Steigwachs, gespurte Loipe',
    XcModality.doublePoling ||
    XcModality.skiNordicUnknown => 'Langlaufski, Loipe',
    XcModality.rollerSkiSkating || XcModality.rollerSkiUnknown =>
      'Skiroller Skating mit Helm, verkehrsarme Strecke',
    XcModality.rollerSkiClassic =>
      'Skiroller Klassisch mit Helm, verkehrsarme Strecke',
    XcModality.rollerSkiDoublePoling =>
      'Skiroller mit Helm, verkehrsarme Strecke',
    XcModality.ercolinaDoublePoling => 'Ercolina-Doppelstockgerät',
    XcModality.cycling => 'Rad oder Rolle',
    XcModality.running => 'Laufschuhe',
    XcModality.strength => 'Matte, Kraftraum oder Zuhause',
    XcModality.other || XcModality.unknown => 'Nach Wahl',
  };
  // Drinnen gibt es kein Gelände: «Steigungen drosseln» auf der Ercolina
  // oder der Matte verwirrt nur (Jan, Build 76).
  final indoor =
      modality == XcModality.ercolinaDoublePoling ||
      modality == XcModality.strength;
  final t = indoor ? '' : terrain?.trim() ?? '';
  return ['$material; Pulsgurt oder Uhr', if (t.isNotEmpty) t].join('. ');
}

String _intensityText(IntensityPrescription i) {
  final parts = <String>[
    i.displayInstruction,
    if (i.hrGuidance case final hr? when hr.trim().isNotEmpty) hr,
    if (i.talkTestBreathingCues.trim().isNotEmpty) i.talkTestBreathingCues,
  ];
  return parts.map(_trim).where((p) => p.isNotEmpty).toSet().join('. ');
}

/// Kurze Angabe für Einlaufen und Pausen.
String _easyText(WorkoutPrescription p) {
  if (p.isAssessmentWorkout) return 'Zone 1, sehr locker';
  final d = _trim(p.recoveryIntensity.displayInstruction);
  return d.isEmpty ? 'Zone 1, sehr locker' : d;
}

final _warmupRe = RegExp(
  r'(einlaufen|einfahren|einrollen|aufwärmen)',
  caseSensitive: false,
);

final _cooldownRe = RegExp(
  r'(auslaufen|ausfahren|ausgleiten|ausrollen|abwärmen|ausklingen)',
  caseSensitive: false,
);

/// So fühlt sich eine Stufe an; Grundlage für Pulsgurt oder Gefühl.
String _feel(Intensity i) => switch (i) {
  Intensity.recovery => 'Regeneration: sehr locker, RPE 1–2, Gespräch mühelos',
  Intensity.base => 'Grundlage: locker, RPE 3–4, ganze Sätze möglich',
  Intensity.tempo => 'Tempo: zügig, RPE 5–6, nur noch kurze Sätze',
  Intensity.threshold =>
    'Schwelle: kontrolliert hart, RPE 7, gleichmäßig haltbar',
  Intensity.vo2 => 'VO2max: sehr hart, RPE 8–9, nur einzelne Worte',
  Intensity.maximal => 'Maximal: Sprint mit voller Kraft, RPE 10',
  Intensity.technique =>
    'Technik: locker, RPE 2–3, volle Aufmerksamkeit auf die Ausführung',
};

String _familyGoal(WorkoutFamilyType f) => switch (f) {
  WorkoutFamilyType.easyBase =>
    'Aerobe Grundlage aufbauen, ruhig und ökonomisch, ohne Ermüdung für die nächsten Tage',
  WorkoutFamilyType.longEndurance =>
    'Ermüdungsresistenz und Fettstoffwechsel für lange Rennen',
  WorkoutFamilyType.thresholdIntervals =>
    'Die Schwelle anheben: länger zügig laufen, ohne zu übersäuern',
  WorkoutFamilyType.vo2maxIntervals =>
    'Maximale Sauerstoffaufnahme steigern: kurze, sehr harte Blöcke',
  WorkoutFamilyType.speedNeuromuscular =>
    'Schnelligkeit und Antritt: kurze Sprints mit voller Erholung, Technik sauber',
  WorkoutFamilyType.techniqueFocus =>
    'Technik verbessern: sauber und locker, Qualität vor Tempo',
  WorkoutFamilyType.doublePolingSpecific =>
    'Doppelstock-Kraft und -Ausdauer im Oberkörper',
  WorkoutFamilyType.activeRecovery =>
    'Entlastung und Durchblutung, damit die nächste harte Einheit wieder gut geht',
  WorkoutFamilyType.assessmentWorkout =>
    'Leistung messen, damit die Trainingsbereiche zu dir passen',
  WorkoutFamilyType.strengthCore =>
    'Kraft und Rumpfstabilität für einen stabilen Abstoss',
};

/// Englische Hinweise aus der Ercolina-Bibliothek, auf Deutsch.
const _hintDe = {
  'easy and smooth': 'locker und rund',
  'easy recovery': 'locker erholen',
  'double easy': 'Doppelstock locker',
  'diagonal easy': 'Diagonal locker',
  'technique focus': 'Technik im Fokus',
  'steady and controlled': 'gleichmäßig und kontrolliert',
  'brisk': 'zügig',
  'sprint - stay clean': 'Sprint, Technik sauber halten',
  'EB steady': 'EB gleichmäßig',
  'VO2 hard': 'VO2max hart',
};

String _hint(String note) => _hintDe[note] ?? note;

/// Beschreibt eine Einheit aus ihren ausführbaren Schritten.
WorkoutDescription describeSteps(
  List<BlueprintStep> steps, {
  required String goal,
  required String place,
  String? heartRate,
  String easy = 'Zone 1, sehr locker',
}) {
  final lead = steps.takeWhile((s) => s.kind == WorkoutStepKind.warmup);
  final tail = steps.reversed
      .takeWhile((s) => s.kind == WorkoutStepKind.cooldown)
      .toList()
      .reversed;
  final middle = steps
      .skip(lead.length)
      .take(steps.length - lead.length - tail.length)
      .toList();
  String span(Iterable<BlueprintStep> s, String what, String fallback) {
    final secs = s.fold(0, (a, b) => a + b.seconds);
    if (secs == 0) return fallback;
    final notes = s.map((x) => x.note).whereType<String>().map(_hint).toSet();
    return '${_clock(secs)} $what, ${_feel(s.first.intensity)}'
        '${notes.isEmpty ? '' : ' (${notes.join(', ')})'}';
  }

  final mainSecs = middle.fold(0, (a, b) => a + b.seconds);
  final rests = middle.where((s) => s.kind == WorkoutStepKind.recovery);
  // Die Schritte wissen genauer als der Resolver, wie hart es wird.
  final levels = {
    for (final s in middle)
      if (s.kind != WorkoutStepKind.recovery) s.intensity,
  };
  return WorkoutDescription(
    goal: goal,
    warmup: span(lead, 'einlaufen', 'Die ersten 10 min davon locker, $easy'),
    main: '${_clock(mainSecs)}: ${_summarize(middle)}',
    intensity: [
      for (final l in levels) _feel(l),
      if (heartRate case final hr? when hr.trim().isNotEmpty) _trim(hr),
    ].join('. '),
    pauses: rests.isEmpty
        ? 'Keine Pausen: durchgehend im angegebenen Bereich.'
        : 'Zwischen den Belastungen ${_summarize(rests.take(1).toList())}; '
              'locker weiterbewegen, nicht stehen bleiben.',
    cooldown: span(
      tail,
      'auslaufen',
      'Die letzten 5 min davon locker ausrollen',
    ),
    place: place,
  );
}

/// Beschreibt eine verschriebene Einheit. [blueprint] ist die ausführbare
/// Einheit, falls es eine gibt (Ercolina, Technik): ihre Schritte sind
/// genauer als der Text.
WorkoutDescription describePrescription(
  WorkoutPrescription p, {
  WorkoutBlueprint? blueprint,
}) {
  final easy = _easyText(p);
  var work = _intensityText(p.workIntensity);
  // Technikeinheiten beschreiben ihr Ziel selbst; die Ercolina-Bibliothek
  // nur technisch und englisch, dort gilt der Text der Familie.
  final purpose = techniqueSessionById(blueprint?.id ?? '') != null
      ? blueprint!.purpose.trim()
      : '';
  final intent = p.workIntensity.workoutIntent.trim();
  final goal = [
    p.primaryNeedAddressed.label,
    if (purpose.isNotEmpty)
      _trim(purpose)
    else if (blueprint != null ||
        intent.isEmpty ||
        p.family == WorkoutFamilyType.activeRecovery ||
        p.family == WorkoutFamilyType.techniqueFocus)
      _familyGoal(p.family)
    else
      intent,
  ].join(': ');
  if (p.family == WorkoutFamilyType.activeRecovery) {
    work = _intensityText(p.recoveryIntensity);
  }

  final steps = blueprint?.steps ?? const <BlueprintStep>[];
  if (steps.isNotEmpty && steps.any((s) => s.kind != WorkoutStepKind.warmup)) {
    final d = describeSteps(
      steps,
      goal: goal,
      place: placeOf(
        p.modality,
        p.terrainGuidance ?? p.workIntensity.terrainGuidance,
      ),
      heartRate: p.workIntensity.hrGuidance,
      easy: easy,
    );
    return WorkoutDescription(
      goal: d.goal,
      warmup: d.warmup,
      main: d.main,
      intensity: p.family == WorkoutFamilyType.activeRecovery
          ? work
          : d.intensity,
      pauses: d.pauses,
      cooldown: d.cooldown,
      place: d.place,
      test: p.testProtocol,
      isTest: p.isAssessmentWorkout,
    );
  }
  String warmup, main, cooldown, pauses;
  {
    // Sätze bleiben Sätze: was mit «. » getrennt war, wird wieder mit
    // «. » verbunden, nicht mit Komma (sonst liest sich der Hauptteil als
    // eine einzige Aufzählung).
    final pieces = <({String text, bool sentence})>[];
    {
      var from = 0;
      final s = p.structureDescription;
      for (final m in RegExp(r',\s+(?=\d)|\.\s+').allMatches(s)) {
        pieces.add((
          text: s.substring(from, m.start),
          sentence: m[0]!.startsWith('.'),
        ));
        from = m.end;
      }
      pieces.add((text: s.substring(from), sentence: true));
    }
    final ends = <String, bool>{};
    final parts = <String>[];
    for (final x in pieces) {
      final t = _trim(x.text);
      if (t.isEmpty) continue;
      parts.add(t);
      ends[t] = x.sentence;
    }
    String? warm, cool, pauseSentence;
    final core = <String>[];
    for (var i = 0; i < parts.length; i++) {
      final part = parts[i];
      if (i == 0 && parts.length >= 2 && _warmupRe.hasMatch(part)) {
        warm = part;
      } else if (i > 0 && _cooldownRe.hasMatch(part)) {
        cool = part;
      } else if (RegExp(
        r'(lala|eintragen)',
        caseSensitive: false,
      ).hasMatch(part)) {
        // Gehört zum Testablauf, steht dort ausführlich.
      } else if (part.startsWith('Nach jeder') || part.contains('Pause:')) {
        pauseSentence = part;
      } else {
        core.add(part);
      }
    }
    warmup = warm != null
        ? '$warm, $easy'
        : p.warmupMinutes > 0
        ? 'Die ersten ${p.warmupMinutes} min davon ruhig beginnen, $easy'
        : 'Die ersten 5–10 min davon ruhig beginnen, $easy';
    cooldown =
        cool ??
        (p.cooldownMinutes > 0
            ? 'Die letzten ${p.cooldownMinutes} min davon locker ausklingen lassen'
            : 'Die letzten 5 min davon locker ausklingen lassen');
    final body = core.isEmpty
        ? _trim(p.structureDescription)
        : [
            for (var i = 0; i < core.length; i++)
              i == core.length - 1
                  ? core[i]
                  : '${core[i]}${ends[core[i]] == true ? '.' : ','}',
          ].join(' ');
    main = RegExp(r'\d+\s*(min|s|h)').hasMatch(body)
        ? body
        : '${p.workMinutes} min: $body';
    final pause = pauseSentence ?? _pauseText(p.structureDescription);
    pauses = pause == null
        ? 'Keine Pausen: durchgehend im angegebenen Bereich.'
        : pauseSentence != null
        ? pause
        : '$pause, locker weiterbewegen ($easy)';
  }

  return WorkoutDescription(
    goal: goal,
    warmup: warmup,
    main: main,
    intensity: work.isEmpty
        ? 'Nach Gefühl, wie im Hauptteil beschrieben'
        : work,
    pauses: pauses,
    cooldown: cooldown,
    place: placeOf(
      p.modality,
      p.terrainGuidance ?? p.workIntensity.terrainGuidance,
    ),
    test: p.testProtocol,
    isTest: p.isAssessmentWorkout,
  );
}

String _trim(String s) {
  final t = s.trim();
  return t.endsWith('.') ? t.substring(0, t.length - 1).trim() : t;
}

/// Nur die Pause aus «4 × 6 min … mit je 2 min Trabpause»: «Je 2 min
/// Trabpause zwischen den Belastungen».
String? _pauseText(String structure) {
  final pause = RegExp(
    r'(pause|trab|locker|kurbeln|erholung|zurück)',
    caseSensitive: false,
  );
  for (final m in RegExp(
    r'je\s+(\d+(?:[–-]\d+)?\s*(?:min|s))\s+([^,.;]+)',
    caseSensitive: false,
  ).allMatches(structure)) {
    if (pause.hasMatch(m[2]!)) {
      return 'Je ${m[1]} ${m[2]!.trim()} zwischen den Belastungen';
    }
  }
  return null;
}

String _clock(int seconds) {
  if (seconds % 60 == 0) return '${seconds ~/ 60} min';
  if (seconds < 60) return '$seconds s';
  return '${seconds ~/ 60} min ${seconds % 60} s';
}

String _step(BlueprintStep s) {
  final what = switch (s.kind) {
    WorkoutStepKind.recovery => 'locker',
    WorkoutStepKind.technique when s.note != null => s.note!,
    _ => s.intensity.label,
  };
  return '${_clock(s.seconds)} $what';
}

/// Fasst wiederkehrende Schrittfolgen zusammen: «5 × (3 min VO2max /
/// 2 min locker)». Technikübungen stehen je auf einer Zeile mit Name und
/// Hinweis.
String _summarize(List<BlueprintStep> steps) {
  if (steps.any((s) => s.kind == WorkoutStepKind.technique)) {
    return [
      for (final s in steps)
        s.kind == WorkoutStepKind.technique
            ? _step(s)
            : '${_clock(s.seconds)} ${s.intensity.label}'
                  '${s.note == null ? '' : ': ${s.note}'}',
    ].join('; ');
  }
  final tokens = [for (final s in steps) _step(s)];
  final out = <String>[];
  var i = 0;
  while (i < tokens.length) {
    var best = (period: 1, count: 1);
    for (var p = 1; p <= 6 && i + p <= tokens.length; p++) {
      var c = 1;
      while (i + (c + 1) * p <= tokens.length &&
          _same(tokens, i, i + c * p, p)) {
        c++;
      }
      if (c > 1 && c * p > best.period * best.count) {
        best = (period: p, count: c);
      }
    }
    final unit = tokens.sublist(i, i + best.period).join(' / ');
    out.add(
      best.count > 1
          ? '${best.count} × ${best.period > 1 ? '($unit)' : unit}'
          : unit,
    );
    i += best.period * best.count;
  }
  return out.join(', ');
}

bool _same(List<String> t, int a, int b, int n) {
  for (var k = 0; k < n; k++) {
    if (t[a + k] != t[b + k]) return false;
  }
  return true;
}
