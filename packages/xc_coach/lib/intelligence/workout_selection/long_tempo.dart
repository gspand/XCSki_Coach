import '../load/stimulus_models.dart';
import 'specific_families.dart';
import 'workout_prescription.dart';

/// XC-TEMPO-1/2 · Lange Einheit mit Tempoteil. In Aufbau- und
/// Wettkampfwochen trägt die lange Ski-Einheit Zeit zwischen erster und
/// zweiter Schwelle (Zone 2 im Drei-Zonen-Modell), je nach Abstand zum
/// Rennen in einer von drei Formen ([LongTempoStyle]):
/// - Aufbau: zwei Blöcke in der zweiten Hälfte (2 × 15–25 min).
/// - Ab sechs Wochen vor dem Rennen: progressiv, locker beginnen und mit
///   20–40 min am Stück zwischen den Schwellen schließen («Tempo-Schluss»).
/// - Ab drei Wochen vor dem Rennen: derselbe Schluss, die letzten 5 min
///   über der zweiten Schwelle («harter Schluss», wie das Ende eines
///   Rennens).
///
/// Warum: Ein 50-km-Rennen läuft über zwei Stunden zwischen den Schwellen
/// (Sandbakk & Holmberg 2017); Tempo auf ermüdeten Beinen übt genau das
/// und die Haltbarkeit der Schwellen über lange Dauer (Maunder et al. 2021,
/// «durability»). Weltklasse-Langstreckenläufer laufen lange Einheiten
/// progressiv: locker, dann mittlere Intensität, harter Schluss (Torvik,
/// Solli & Sandbakk 2021; Fragebogen, beschreibend). Spitzen-Langläufer
/// trainieren nach Einheitenzahl pyramidal (Seiler & Kjerland 2006;
/// Tønnessen et al. 2014). Blocklängen, Schlusslängen und die Wochen bis
/// zum Rennen sind Trainingspraxis.
///
/// Die Einheit bleibt der lange Platz der Woche, kein harter Reiz: der Tag
/// davor und der Tag danach sind nicht hart (der Planer legt sie nur so).
enum LongTempoStyle {
  blocks('_tempo'),
  finish('_tempofin'),
  hardFinish('_hardfin');

  const LongTempoStyle(this.suffix);
  final String suffix;

  /// Die Form für eine lange Einheit [daysToRace] Tage vor dem Rennen.
  static LongTempoStyle forDaysToRace(int? daysToRace) =>
      daysToRace == null || daysToRace > 42
      ? blocks
      : daysToRace > 21
      ? finish
      : hardFinish;
}

extension LongTempoPrescription on WorkoutPrescription {
  static const idSuffix = '_tempo';

  /// Minuten über der zweiten Schwelle am Ende eines harten Schlusses.
  static const hardFinishMinutes = 5;

  /// Ob diese Einheit eine lange Einheit mit Tempoteil ist (jede Form).
  bool get hasLongTempo => longTempoStyle != null;

  /// Die Form des Tempoteils; null: keiner.
  LongTempoStyle? get longTempoStyle {
    for (final s in [
      LongTempoStyle.finish,
      LongTempoStyle.hardFinish,
      LongTempoStyle.blocks,
    ]) {
      final i = id.indexOf(s.suffix);
      if (i >= 0 && int.tryParse(id.substring(i + s.suffix.length)) != null) {
        return s;
      }
    }
    return null;
  }

  int get _tempoNumber {
    final s = longTempoStyle;
    if (s == null) return 0;
    final i = id.indexOf(s.suffix);
    return int.tryParse(id.substring(i + s.suffix.length)) ?? 0;
  }

  /// Minuten pro Tempoblock (Form «Blöcke»); 0: keine Blöcke.
  int get longTempoBlockMinutes =>
      longTempoStyle == LongTempoStyle.blocks ? _tempoNumber : 0;

  /// Geplante Minuten zwischen den Schwellen und darüber im Tempoteil.
  ({int mid, int high}) get longTempoZoneMinutes => switch (longTempoStyle) {
    null => (mid: 0, high: 0),
    LongTempoStyle.blocks => (mid: 2 * _tempoNumber, high: 0),
    LongTempoStyle.finish => (mid: _tempoNumber, high: 0),
    LongTempoStyle.hardFinish => (
      mid: _tempoNumber - hardFinishMinutes,
      high: hardFinishMinutes,
    ),
  };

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

  /// Länge des Tempo-Schlusses: 20–40 min, höchstens ein Viertel der
  /// Einheit; 0: zu kurz.
  static int finishFor(int minutes) {
    final m = (minutes / 4 / 5).floor() * 5;
    return m < 20 ? 0 : (m > 40 ? 40 : m);
  }

  /// Diese lange Einheit mit Tempoteil in der Form [style]; andere bleiben,
  /// wie sie sind.
  ///
  /// [midMinutes]: wie viel Zeit zwischen den Schwellen die Woche hier
  /// braucht (XC-MODELL-2); null: so viel, wie die Einheit trägt.
  WorkoutPrescription withLongTempo({
    LongTempoStyle style = LongTempoStyle.blocks,
    int? midMinutes,
  }) {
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
    final base = title.replaceFirst(RegExp(r' \(.*\)$'), '');
    final safety = modality.isRollerSkiing ? ' $rollerSkiSafety' : '';
    const zone2 =
        'zwischen erster und zweiter Schwelle (Zone 2 im Drei-Zonen-Modell: '
        '«zügig, aber stundenlang haltbar», sprechen in kurzen Sätzen, kein '
        'Brennen in den Beinen; über der Herzfrequenz deiner ersten '
        'Schwelle, deutlich unter der zweiten)';
    const heavy =
        'Fühlen sich die Beine schon vor dem Tempoteil schwer an, ihn '
        'weglassen und ruhig zu Ende fahren.';
    final int number, first, work, last;
    final String newTitle, structure, note;
    // Too short for two blocks (under 105 min): one tempo finish instead.
    if (style == LongTempoStyle.blocks && blockFor(total) < 15) {
      style = LongTempoStyle.finish;
    }
    switch (style) {
      case LongTempoStyle.blocks:
        final most = blockFor(total);
        if (most < 15) return this;
        final block = midMinutes == null
            ? most
            : (((midMinutes / 2) / 5).round() * 5).clamp(10, most);
        const pause = 5;
        work = 2 * block + pause;
        first = ((total - work) * 0.55).round();
        last = total - work - first;
        number = block;
        newTitle = '$base mit Tempo (2 × $block min)';
        structure =
            '$first min ruhig in Zone 1, wie eine lange Einheit: gleichmäßig, '
            'trinken und essen wie im Rennen. Dann 2 × $block min zügig '
            '$zone2, dazwischen $pause min locker. Im Gelände wie im Rennen: '
            'an Anstiegen das Tempo halten, nicht überziehen. $last min '
            'locker in Zone 1 ausfahren. $heavy$safety';
        note =
            'Tempoteil: Haltbarkeit des Renntempos über lange Dauer '
            '(Maunder et al. 2021; Blocklänge Trainingspraxis).';
      case LongTempoStyle.finish:
      case LongTempoStyle.hardFinish:
        final most = finishFor(total);
        if (most < 20) return this;
        // The hard finish's last minutes lie above LT2, not between.
        final want = midMinutes == null
            ? most
            : midMinutes +
                  (style == LongTempoStyle.hardFinish ? hardFinishMinutes : 0);
        final fin = ((want / 5).round() * 5).clamp(20, most);
        const cool = 10;
        work = fin;
        last = cool;
        first = total - fin - cool;
        number = fin;
        final hard = style == LongTempoStyle.hardFinish;
        newTitle = hard
            ? '$base mit hartem Schluss ($fin min)'
            : '$base mit Tempo-Schluss ($fin min)';
        final end = hard
            ? ', die letzten $hardFinishMinutes min davon über der zweiten '
                  'Schwelle: Endspurt wie auf den letzten Kilometern des '
                  'Rennens, kräftig, aber sauber in der Technik'
            : '';
        structure =
            '$first min ruhig in Zone 1, gleichmäßig, trinken und essen wie '
            'im Rennen; in der letzten halben Stunde davon allmählich '
            'zügiger werden. Dann $fin min am Stück $zone2$end. Im Gelände '
            'wie im Rennen: an Anstiegen das Tempo halten, nicht überziehen. '
            '$cool min locker in Zone 1 ausfahren. $heavy$safety';
        note =
            'Progressive lange Einheit: locker, dann Tempo'
            '${hard ? ', harter Schluss' : ''} (Torvik, Solli & Sandbakk '
            '2021; Maunder et al. 2021; Längen Trainingspraxis).';
    }
    return WorkoutPrescription(
      id: '$id${style.suffix}$number',
      title: newTitle,
      modality: modality,
      family: WorkoutFamilyType.longEndurance,
      totalDurationMinutes: total,
      warmupMinutes: first,
      workMinutes: work,
      cooldownMinutes: last,
      structureDescription: structure,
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
      notes: [...notes, note],
    );
  }
}
