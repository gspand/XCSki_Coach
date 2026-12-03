import 'dart:math' as math;

import '../../domain/side_balance.dart';
import 'workout_prescription.dart';

/// XC-ERCOLINA-5: the easy Ercolina session rotates its content. Every easy
/// day used to be «Doppelstock locker» (Mac-Gate Build 70, 30.11.2026);
/// Jan: «Ercolina als eigene Einheit, z. B. Doppelstock, Intervalle oder
/// Diagonal». Duration, warm-up, cool-down and intensity stay those of the
/// dose step; only the main part changes its focus. All four stay in
/// Zone 1 (bis untere Zone 2 bei der Kraftausdauer): the day remains an
/// easy day. Trainingspraxis; Doppelstock-Ökonomie und Oberkörperkraft:
/// Holmberg et al. 2005, Østerås et al. 2016.
enum ErcolinaFocus { easy, technique, diagonal, strength }

extension ErcolinaFocusPrescription on WorkoutPrescription {
  /// Whether this is a free easy double-poling session (fam_ercolina_dp_easy).
  bool get isFreeErcolinaEasy => id.startsWith('fam_ercolina_dp_easy');

  WorkoutPrescription _asFreeEasy() {
    const cooldown = 5;
    final warmup = totalDurationMinutes < 30 ? 6 : 10;
    final work = totalDurationMinutes - warmup - cooldown;
    return WorkoutPrescription(
      id: 'fam_ercolina_dp_easy_free_dp_$totalDurationMinutes',
      title: 'Doppelstock locker $totalDurationMinutes min (freies Fahren)',
      modality: modality,
      family: family,
      totalDurationMinutes: totalDurationMinutes,
      warmupMinutes: warmup,
      workMinutes: work,
      cooldownMinutes: cooldown,
      structureDescription:
          'Ohne Geräteprogramm, im freien Fahren. Ziel: Ausdauer von Rumpf, '
          'Schultern und Armen im Doppelstock, ganz locker. $warmup min '
          'einrollen: lockere Züge, Tempo langsam steigern. $work min '
          'gleichmäßig Doppelstock, Puls in Zone 1, du kannst ganze Sätze '
          'sprechen. $cooldown min ausrollen mit sehr leichten Zügen. Wird '
          'die Technik unsauber oder brennen die Arme, langsamer werden, '
          'nicht pausieren.',
      workIntensity: workIntensity,
      recoveryIntensity: recoveryIntensity,
      intendedStimuli: intendedStimuli,
      primaryNeedAddressed: primaryNeedAddressed,
      secondaryStimuli: secondaryStimuli,
      recoveryCost: recoveryCost,
      recoveryDemand: recoveryDemand,
      terrainGuidance: terrainGuidance,
      progressionVariant: progressionVariant,
      regressionVariant: regressionVariant,
      isAssessmentWorkout: isAssessmentWorkout,
      testProtocol: testProtocol,
      notes: notes,
    );
  }

  /// This session with the focus [n] of the rotation (locker, Technik,
  /// Diagonal, Kraftausdauer, …); other sessions stay as they are.
  /// The diagonal pull follows [diagonal]: first longer blocks, then
  /// resistance (XC-SEITE-1).
  WorkoutPrescription withErcolinaFocus(
    int n, {
    DiagonalProgression? diagonal,
  }) {
    // XC-SEITE-1: the diagonal slot of the week is ridden freely whatever
    // calm programme it holds. E4 has 10-min diagonal blocks of its own and is
    // ridden freely too while the step is shorter.
    if (diagonal?.weekly ?? false) {
      final calm =
          id.startsWith('fam_ercolina_dp_endurance') ||
          id.startsWith('fam_ercolina_tech');
      final slot =
          ErcolinaFocus.values[n % ErcolinaFocus.values.length] ==
          ErcolinaFocus.diagonal;
      final tooLong =
          id.contains('E4_LONG_EASY') && diagonal!.blockMinutes < 10;
      if (calm && (slot || tooLong)) {
        return _asFreeEasy().withErcolinaFocus(n, diagonal: diagonal);
      }
    }
    if (!isFreeErcolinaEasy) return this;
    final focus = ErcolinaFocus.values[n % ErcolinaFocus.values.length];
    if (focus == ErcolinaFocus.easy) return this;
    final main = workMinutes;
    final (title, text) = switch (focus) {
      ErcolinaFocus.easy => (this.title, structureDescription),
      ErcolinaFocus.technique => (
        'Doppelstock Technik $totalDurationMinutes min (freies Fahren)',
        'Ohne Geräteprogramm, im freien Fahren. Ziel: ein ökonomischer, '
            'kraftsparender Doppelstock, der im Rennen im Flachen trägt. '
            '$warmupMinutes min einrollen: lockere Züge, Tempo langsam '
            'steigern. $main min Technik im Wechsel: 3 min Übung, 2 min '
            'ruhig Doppelstock. Die Übungen der Reihe nach: (1) Rumpfzug – '
            'Arme fast gestreckt, der Zug kommt aus dem Abkippen des '
            'Oberkörpers; (2) langer Zug – Hände bis hinter die Hüfte, '
            'langsame Frequenz; (3) Rhythmus – kurzer, schneller Zug mit '
            'lockerem Zurückschwingen; dann wieder von vorn. Puls die ganze '
            'Zeit in Zone 1, du kannst ganze Sätze sprechen. '
            '$cooldownMinutes min ausrollen mit sehr leichten Zügen. Wird '
            'eine Übung unsauber, ruhig weiterfahren statt pausieren.',
      ),
      ErcolinaFocus.diagonal => (
        'Diagonal-Armzug $totalDurationMinutes min (freies Fahren)',
        'Ohne Geräteprogramm, im freien Fahren. Ziel: Armarbeit des '
            'klassischen Diagonalschritts und Ausdauer jeder Seite für '
            'sich. $warmupMinutes min einrollen im lockeren Doppelstock. '
            '${_diagonalMain(main, diagonal ?? DiagonalProgression.start)} '
            'Puls in Zone 1, du kannst ganze Sätze sprechen. '
            '$cooldownMinutes min ausrollen im Doppelstock mit sehr leichten '
            'Zügen. Zieht eine Seite deutlich schwächer, richte das Tempo '
            'nach der schwächeren. Bei Schmerz in Schulter oder Ellbogen '
            'auf lockeren Doppelstock wechseln oder aufhören. '
            '${(diagonal ?? DiagonalProgression.start).reason} '
            'Erst Dauer, dann Widerstand: Trainingspraxis.',
      ),
      ErcolinaFocus.strength => (
        'Doppelstock Kraftausdauer locker $totalDurationMinutes min '
            '(freies Fahren)',
        'Ohne Geräteprogramm, im freien Fahren. Ziel: Kraftausdauer im '
            'Doppelstock ohne Intensität – viel Kraft pro Zug, wenig Züge. '
            '$warmupMinutes min einrollen: lockere Züge, Tempo langsam '
            'steigern. $main min im Wechsel: 4 min kraftvoll-langsam – '
            'Widerstand ein bis zwei Stufen höher, wenn dein Gerät das '
            'erlaubt, etwa 30 bis 35 Züge pro Minute, jeder Zug lang und '
            'aus dem Rumpf –, dann 2 min locker. Puls bleibt in Zone 1, '
            'höchstens untere Zone 2, keine Atemnot. $cooldownMinutes min '
            'ausrollen mit sehr leichten Zügen. Bei Schulter- oder '
            'Ellbogenschmerz den Widerstand zurücknehmen.',
      ),
    };
    return WorkoutPrescription(
      id: '${id}_${focus.name}',
      title: title,
      modality: modality,
      family: family,
      totalDurationMinutes: totalDurationMinutes,
      warmupMinutes: warmupMinutes,
      workMinutes: workMinutes,
      cooldownMinutes: cooldownMinutes,
      structureDescription: text,
      workIntensity: workIntensity,
      recoveryIntensity: recoveryIntensity,
      intendedStimuli: intendedStimuli,
      primaryNeedAddressed: primaryNeedAddressed,
      secondaryStimuli: secondaryStimuli,
      recoveryCost: recoveryCost,
      recoveryDemand: recoveryDemand,
      terrainGuidance: terrainGuidance,
      templateId: templateId,
      blueprintId: blueprintId,
      progressionVariant: progressionVariant,
      regressionVariant: regressionVariant,
      isAssessmentWorkout: isAssessmentWorkout,
      testProtocol: testProtocol,
      notes: notes,
    );
  }
}

/// The main part of the diagonal session: at most four blocks with two
/// minutes of easy double poling between them; the rest is double poling.
String _diagonalMain(int main, DiagonalProgression step) {
  const rest = 2;
  final length = math.min(step.blockMinutes, main);
  final blocks = ((main + rest) ~/ (length + rest)).clamp(1, 4);
  final left = main - blocks * length - (blocks - 1) * rest;
  return '$main min Hauptteil: $blocks × $length min Diagonal-Armzug – die '
      'Arme ziehen abwechselnd wie beim Diagonalschritt, Schulter tief, Zug '
      'bis zur Hüfte, gleichmäßiger Rhythmus'
      '${step.moreResistance ? ', Widerstand eine Stufe höher als sonst, wenn dein Gerät das erlaubt' : ', leichter Widerstand'}'
      '${blocks > 1 ? ' –, dazwischen je $rest min lockerer Doppelstock' : ' –'}'
      '${left > 0 ? ', danach $left min lockerer Doppelstock' : ''}.';
}
