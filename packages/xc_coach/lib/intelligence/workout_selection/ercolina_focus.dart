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

  /// This session with the focus [n] of the rotation (locker, Technik,
  /// Diagonal, Kraftausdauer, …); other sessions stay as they are.
  WorkoutPrescription withErcolinaFocus(int n) {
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
            '$main min im Wechsel: 5 min Diagonal-Armzug – die Arme ziehen '
            'abwechselnd wie beim Diagonalschritt, Schulter tief, Zug bis '
            'zur Hüfte, gleichmäßiger Rhythmus –, dann 2 min lockerer '
            'Doppelstock. Puls in Zone 1. $cooldownMinutes min ausrollen '
            'im Doppelstock mit sehr leichten Zügen. Zieht eine Seite '
            'deutlich schwächer, das Tempo nach der schwächeren richten.',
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
