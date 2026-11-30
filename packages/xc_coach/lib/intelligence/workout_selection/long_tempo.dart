import '../load/stimulus_models.dart';
import 'specific_families.dart';
import 'workout_prescription.dart';

/// XC-TEMPO-1 · Lange Einheit mit Tempoteil: in Aufbauwochen trägt die
/// lange Ski-Einheit in ihrer zweiten Hälfte zwei Blöcke zwischen erster
/// und zweiter Schwelle (Zone 2 im Drei-Zonen-Modell).
///
/// Warum: Ein 50-km-Rennen läuft über zwei Stunden zwischen den Schwellen
/// (Sandbakk & Holmberg 2017); Tempo auf ermüdeten Beinen übt genau das
/// und die Haltbarkeit der Schwellen über lange Dauer (Maunder et al. 2021,
/// «durability»). Spitzen-Langläufer trainieren nach Einheitenzahl
/// pyramidal, mit einem festen Anteil mittlerer Intensität (Seiler &
/// Kjerland 2006; Tønnessen et al. 2014); polarisiert ist im Mittel nicht
/// besser als pyramidal (Rosenblat et al. 2019, Metaanalyse; Casado et al.
/// 2023). Die Blocklänge (2 × 15–25 min, höchstens ein Drittel der
/// Einheit, höchstens 50 min) ist Trainingspraxis.
///
/// Die Einheit bleibt der lange Platz der Woche, kein harter Reiz: der Tag
/// davor und der Tag danach sind nicht hart (der Planer legt sie nur so).
extension LongTempoPrescription on WorkoutPrescription {
  static const idSuffix = '_tempo';

  /// Ob diese Einheit eine lange Einheit mit Tempoteil ist.
  bool get hasLongTempo => id.contains(idSuffix);

  /// Minuten pro Tempoblock aus der ID; 0: kein Tempoteil.
  int get longTempoBlockMinutes {
    final i = id.indexOf(idSuffix);
    if (i < 0) return 0;
    return int.tryParse(id.substring(i + idSuffix.length)) ?? 0;
  }

  /// Blocklänge für eine lange Einheit von [minutes] Minuten; 0: zu kurz.
  static int blockFor(int minutes) {
    if (minutes < 105) return 0;
    final block = minutes >= 150
        ? 25
        : minutes >= 120
        ? 20
        : 15;
    // Höchstens ein Drittel der Einheit.
    return 2 * block * 3 <= minutes ? block : (minutes / 6).floor() ~/ 5 * 5;
  }

  /// Diese lange Einheit mit zwei Tempoblöcken; andere bleiben, wie sie sind.
  WorkoutPrescription withLongTempo() {
    if (hasLongTempo ||
        isAssessmentWorkout ||
        !modality.isSkiing ||
        modality.isErcolina) {
      return this;
    }
    if (family != WorkoutFamilyType.longEndurance &&
        family != WorkoutFamilyType.easyBase) {
      return this;
    }
    if (intendedStimuli.any(
      (s) =>
          s == StimulusType.threshold ||
          s == StimulusType.vo2max ||
          s == StimulusType.raceSpecific,
    )) {
      return this;
    }
    final total = totalDurationMinutes;
    final block = blockFor(total);
    if (block < 15) return this;
    const pause = 5;
    final tempo = 2 * block + pause;
    final first = ((total - tempo) * 0.55).round();
    final last = total - tempo - first;
    final base = title.replaceFirst(RegExp(r' \(.*\)$'), '');
    return WorkoutPrescription(
      id: '$id$idSuffix$block',
      title: '$base mit Tempo (2 × $block min)',
      modality: modality,
      family: WorkoutFamilyType.longEndurance,
      totalDurationMinutes: total,
      warmupMinutes: first,
      workMinutes: tempo,
      cooldownMinutes: last,
      structureDescription:
          '$first min ruhig in Zone 1, wie eine lange Einheit: gleichmäßig, '
          'trinken und essen wie im Rennen. Dann 2 × $block min zügig '
          'zwischen erster und zweiter Schwelle (Zone 2 im Drei-Zonen-'
          'Modell: «zügig, aber stundenlang haltbar», sprechen in kurzen '
          'Sätzen, kein Brennen in den Beinen; über der Herzfrequenz deiner '
          'ersten Schwelle, deutlich unter der zweiten), dazwischen $pause '
          'min locker. Im Gelände wie im Rennen: an Anstiegen das Tempo '
          'halten, nicht überziehen. $last min locker in Zone 1 ausfahren. '
          'Fühlen sich die Beine schon vor dem Tempoteil schwer an, die '
          'Blöcke weglassen und ruhig zu Ende fahren.'
          '${modality.isRollerSkiing ? ' $rollerSkiSafety' : ''}',
      workIntensity: workIntensity,
      recoveryIntensity: recoveryIntensity,
      intendedStimuli: intendedStimuli,
      primaryNeedAddressed: primaryNeedAddressed,
      secondaryStimuli: {
        ...secondaryStimuli,
        StimulusType.fatigueResistance,
      }.toList(),
      recoveryCost: RecoveryCost.moderate.index > recoveryCost.index
          ? RecoveryCost.moderate
          : recoveryCost,
      recoveryDemand: recoveryDemand,
      terrainGuidance: terrainGuidance,
      templateId: templateId,
      blueprintId: blueprintId,
      progressionVariant: progressionVariant,
      regressionVariant: regressionVariant,
      isAssessmentWorkout: isAssessmentWorkout,
      testProtocol: testProtocol,
      notes: [
        ...notes,
        'Tempoteil: Haltbarkeit des Renntempos über lange Dauer '
            '(Maunder et al. 2021; Blocklänge Trainingspraxis).',
      ],
    );
  }
}
