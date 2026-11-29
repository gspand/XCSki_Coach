/// Der Ablauf eines Plantags: verschriebene Einheit, selbst eingetragene
/// Einheit, Wettkampf oder Aktivierung. Jeder Trainingstag im Plan bekommt
/// eine vollständige [WorkoutDescription].
library;

import '../domain/training_plan.dart';
import '../domain/xc_modality.dart';
import '../intelligence/workout_selection/workout_description.dart';
import '../workout_engine/workout_engine.dart';
import '../workout_engine/workout_library.dart';
import 'canonical_today.dart';
import 'coach_plan_service.dart';

/// Null für Ruhetage, offene Tage und bereits absolviertes Training.
WorkoutDescription? describeCoachDay(CoachDay d) {
  if (d.doneMinutes != null) return null;
  final special = d.special;
  if (special == 'Ruhetag') return null;
  if (special != null && special.startsWith('Wettkampf')) {
    return _race(d);
  }
  if (special != null) return _activation(d);
  if (d.fixed case final w?) return _fixed(w);
  final p = d.prescription;
  if (p == null) return null;
  return describePrescription(p, blueprint: blueprintById(p.blueprintId));
}

WorkoutDescription _race(CoachDay d) => WorkoutDescription(
  goal: 'Wettkampf: das Training in ein gutes Rennen umsetzen',
  warmup:
      '20 min vor dem Start: 15 min locker einlaufen, dann 3 × 20 s '
      'Steigerung bis Renntempo, 2–3 min vor dem Start fertig',
  main:
      '${d.specialMinutes == null ? 'Renndistanz' : '${d.specialMinutes} min'}: '
      '${d.note ?? 'Gleichmäßig anlaufen, die ersten 20 min bewusst kontrolliert'}',
  intensity:
      'Erste 20 min knapp unter der Schwelle (RPE 7), danach Renntempo '
      '(RPE 8), am Ende alles geben',
  pauses: 'Keine Pausen. An den Verpflegungsstellen trinken',
  cooldown: '10–15 min ganz locker auslaufen, dann trocken anziehen',
  place:
      'Wettkampfski mit Rennwachs, Startnummer, warme Kleidung für '
      'danach; Pulsgurt oder Uhr',
);

WorkoutDescription _activation(CoachDay d) => WorkoutDescription(
  goal: 'Aktivierung: frisch und spritzig in den Wettkampf, ohne zu ermüden',
  warmup: '10 min sehr locker einlaufen, Zone 1',
  main:
      '${d.specialMinutes ?? 25} min: '
      '${d.note ?? '3 × 1 min im Wettkampftempo, dazwischen 2 min locker'}',
  intensity:
      'Locker in Zone 1–2; nur die drei Minuten im Wettkampftempo (RPE 8)',
  pauses: 'Je 2 min locker zwischen den Wettkampftempo-Abschnitten',
  cooldown: '5 min locker auslaufen',
  place: 'Wettkampfski oder Trainingsski, Loipe; Pulsgurt oder Uhr',
);

WorkoutDescription _fixed(PlannedWorkout w) {
  final modality = _modalityOf(w.sport);
  final place = placeOf(modality, null);
  final goal = w.goal.trim().isEmpty ? 'Selbst eingetragene Einheit' : w.goal;
  final steps =
      blueprintById(w.blueprintId)?.steps ??
      [
        for (final s in w.structure)
          if (s.seconds > 0)
            BlueprintStep(
              kind:
                  WorkoutStepKind.values
                      .where((k) => k.name == s.kind)
                      .firstOrNull ??
                  WorkoutStepKind.work,
              intensity: _intensityOf(s.intensity),
              seconds: s.seconds,
            ),
      ];
  if (steps.any((s) => s.kind != WorkoutStepKind.warmup)) {
    return describeSteps(steps, goal: goal, place: place);
  }
  final minutes = (w.durationSeconds / 60).round();
  final level = _intensityOf(w.intensity);
  return WorkoutDescription(
    goal: goal,
    warmup: 'Die ersten 10 min davon ruhig beginnen, Zone 1',
    main: '$minutes min ${level.label} am Stück',
    intensity: describeSteps(
      [
        BlueprintStep(
          kind: WorkoutStepKind.work,
          intensity: level,
          seconds: 60,
        ),
      ],
      goal: goal,
      place: place,
    ).intensity,
    pauses: 'Keine Pausen: durchgehend im angegebenen Bereich.',
    cooldown: 'Die letzten 5 min davon locker ausklingen lassen',
    place: place,
  );
}

Intensity _intensityOf(String? name) =>
    Intensity.values.where((i) => i.name == name).firstOrNull ?? Intensity.base;

XcModality _modalityOf(String sport) {
  if (sport.contains('ercolina')) return XcModality.ercolinaDoublePoling;
  return XcModality.values.where((m) => m.key == sport).firstOrNull ??
      switch (sport) {
        'run' || 'running' => XcModality.running,
        'bike' || 'cycling' => XcModality.cycling,
        'ski' || 'langlauf' || 'skating' => XcModality.skiNordicUnknown,
        'classic' => XcModality.skiClassic,
        'rollerski' => XcModality.rollerSkiSkating,
        'strength' => XcModality.strength,
        _ => XcModality.other,
      };
}
