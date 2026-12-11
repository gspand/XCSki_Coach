/// XC-HRV-1 · Bereitschaft für eine harte Einheit am Morgen.
///
/// Die harte Einheit folgt dem Körper, nicht einem festen Abstand: Sagt
/// der Morgen «bereit», genügt ein lockerer Tag seit der letzten harten
/// Einheit; sagt er «noch nicht», bleibt der Tag locker. Ohne jedes Signal
/// gilt der geplante Abstand.
///
/// Signale in dieser Reihenfolge, je nachdem, was der Athlet hat:
/// 1. HRV der Nacht und ihr 7-Tage-Schnitt (ln rMSSD) gegen den eigenen
///    Normalbereich, kleinste relevante Änderung 0,5 SD (Plews et al. 2013,
///    doi:10.1007/s40279-013-0071-8). HRV-gesteuertes Training legt harte
///    Einheiten auf Tage mit HRV im Normalbereich und trainiert sonst
///    locker (Kiviniemi et al. 2007, doi:10.1007/s00421-007-0552-2;
///    Vesterinen et al. 2016, doi:10.1249/MSS.0000000000000910; Javaloyes
///    et al. 2019, doi:10.1123/ijspp.2018-0122).
/// 2. Ohne HRV: der Ruhepuls am Morgen gegen den eigenen Median (5 bpm
///    darüber gilt als erhöht; Buchheit 2014, doi:10.3389/fphys.2014.00073:
///    weniger empfindlich als HRV, darum zusammen mit dem Schlaf und, wenn
///    erfasst, dem Check-in).
/// 3. Ohne Uhrwerte: der Check-in am Morgen (Erholung, Schlaf, Beine,
///    Krankheitszeichen). Subjektive Angaben bilden akute und chronische
///    Belastung mindestens so gut ab wie objektive Marker (Saw et al. 2016,
///    doi:10.1136/bjsports-2015-094758).
/// 4. Ohne Morgenwerte (XC-HRV-2): der Puls der lockeren Einheit von
///    gestern bei gleicher Leistung gegen die eigene Basis (Lamberts et al.
///    2011, doi:10.1136/bjsm.2009.061325; Buchheit 2014). Er kommt ohne
///    Zutun aus jeder lockeren Einheit mit Leistung oder flachem Lauf;
///    siehe [LoadHeartRateCheck].
/// 5. Nichts davon: der geplante Abstand.
///
/// Die Grenzen des Check-ins (Erholung ≥ 7 von 10, Beine ≤ 4 von 10 für
/// «bereit»; Erholung ≤ 4 oder Beine ≥ 7 für «noch nicht»; XC-ERHOLUNG-4:
/// auch Erholung ≤ 5 zusammen mit Schlaf ≤ 5, also «nicht fit nach
/// schlechter Nacht») sind Trainingspraxis.
library;

import '../xc_athlete_state/subjective_readiness_state.dart';
import 'load_heart_rate.dart';
import 'objective_recovery.dart';

enum ReadinessSource { hrv, restingPulse, checkIn, loadHeartRate, none }

class HardDayReadiness {
  const HardDayReadiness._({
    required this.source,
    required this.ready,
    required this.hold,
    required this.basis,
  });

  static const unknown = HardDayReadiness._(
    source: ReadinessSource.none,
    ready: false,
    hold: false,
    basis: '',
  );

  /// Welches Signal den Tag steuert.
  final ReadinessSource source;

  /// Der Morgen spricht für eine harte Einheit: ein lockerer Tag seit der
  /// letzten genügt.
  final bool ready;

  /// Der Morgen spricht gegen eine harte Einheit: heute locker.
  final bool hold;

  /// Die Werte des Morgens in Worten.
  final String basis;

  String get sourceLabel => switch (source) {
    ReadinessSource.hrv => 'HRV',
    ReadinessSource.restingPulse => 'Ruhepuls',
    ReadinessSource.checkIn => 'Check-in',
    ReadinessSource.loadHeartRate => 'Puls bei gleicher Leistung',
    ReadinessSource.none => 'kein Morgenwert',
  };

  /// Der Satz für einen freigegebenen Tag; endet mit den Quellen in
  /// Klammern.
  String get releaseSentence => switch (source) {
    ReadinessSource.hrv =>
      'HRV der Nacht und ihr 7-Tage-Schnitt, Ruhepuls und Schlaf liegen in '
          'deinem Normalbereich ($basis), darum kommt die harte Einheit '
          'schon heute (HRV-gesteuertes Training: Kiviniemi et al. 2007, '
          'Vesterinen et al. 2016, Javaloyes et al. 2019).',
    ReadinessSource.restingPulse =>
      'Ohne HRV steuert dein Ruhepuls: Er liegt mit dem Schlaf in deinem '
          'Normalbereich ($basis), darum kommt die harte Einheit schon heute '
          '(Ruhepuls als Ersatz für HRV: Buchheit 2014).',
    ReadinessSource.checkIn =>
      'Ohne Uhrwerte steuert dein Check-in: $basis, darum kommt die harte '
          'Einheit schon heute (subjektive Angaben: Saw et al. 2016).',
    ReadinessSource.loadHeartRate =>
      'Ohne Morgenwerte steuert dein Puls bei gleicher Leistung: $basis, '
          'also im Normalbereich, darum kommt die harte Einheit schon heute '
          '(Puls bei submaximaler Last: Lamberts et al. 2011, Buchheit '
          '2014).',
    ReadinessSource.none => '',
  };

  /// Der Satz für einen zurückgehaltenen Tag.
  String get holdSentence => switch (source) {
    ReadinessSource.hrv =>
      'Heute locker: Deine HRV liegt unter deinem Normalbereich ($basis). '
          'HRV-gesteuertes Training legt die harte Einheit auf einen Tag, an '
          'dem sie wieder im Normalbereich ist (Vesterinen et al. 2016, '
          'Javaloyes et al. 2019).',
    ReadinessSource.restingPulse =>
      'Heute locker: Dein Ruhepuls liegt über deinem Normalbereich '
          '($basis). Die harte Einheit kommt, wenn er wieder normal ist '
          '(Buchheit 2014).',
    ReadinessSource.checkIn =>
      'Heute locker: Dein Check-in sagt $basis. Die harte Einheit kommt an '
          'einem Tag, an dem du dich erholt fühlst (Saw et al. 2016).',
    ReadinessSource.loadHeartRate =>
      'Heute locker: Dein Puls lag gestern bei gleicher Leistung über '
          'deinem Normalbereich ($basis). Die harte Einheit kommt, wenn er '
          'wieder normal ist (Lamberts et al. 2011, Buchheit 2014).',
    ReadinessSource.none => '',
  };

  /// Der Morgen aus Uhrwerten ([recovery]) und dem Check-in von heute
  /// ([checkIn], nur wenn heute erfasst); ohne beides der Puls bei
  /// gleicher Leistung von gestern ([load]).
  factory HardDayReadiness.of({
    ObjectiveRecoveryContext? recovery,
    SubjectiveReadinessState? checkIn,
    LoadHeartRateCheck? load,
  }) {
    final check = checkIn != null && checkIn.hasData ? checkIn : null;
    final checkBad = check != null && _bad(check);
    final checkGood = check == null || _good(check);
    final signals = recovery?.signals ?? const <ObjectiveRecoverySignal>[];
    final hrvNight = signals
        .where((s) => s.label == ObjectiveRecoveryContext.hrvLabel)
        .firstOrNull;
    if (hrvNight != null) {
      final hold = recovery!.holdsHard || checkBad;
      return HardDayReadiness._(
        source: ReadinessSource.hrv,
        ready: !hold && recovery.releasesHard && checkGood,
        hold: hold,
        basis: [
          recovery.hrvSummary,
          if (checkBad) _checkText(check),
        ].join('; '),
      );
    }
    final pulse = signals.where((s) => s.label == 'Ruhepuls').firstOrNull;
    if (pulse != null) {
      final sleepOk = signals
          .where((s) => s.label == 'Schlaf')
          .every((s) => s.level == RecoverySignalLevel.normal);
      final twice = recovery!.pulseHighTwice;
      final hold =
          pulse.level != RecoverySignalLevel.normal || twice || checkBad;
      return HardDayReadiness._(
        source: ReadinessSource.restingPulse,
        ready: !hold && sleepOk && checkGood,
        hold: hold,
        basis: [
          for (final s in signals)
            if (!s.isHrv) ...[
              s.summary,
              if (twice && s.label == 'Ruhepuls')
                ObjectiveRecoveryContext.pulseTwiceText,
            ],
          if (checkBad) _checkText(check),
        ].join(', '),
      );
    }
    if (check != null) {
      return HardDayReadiness._(
        source: ReadinessSource.checkIn,
        ready: _good(check),
        hold: checkBad,
        basis: _checkText(check),
      );
    }
    if (load != null) {
      return HardDayReadiness._(
        source: ReadinessSource.loadHeartRate,
        ready: load.normal,
        hold: load.elevated,
        basis: load.summary,
      );
    }
    return unknown;
  }

  static bool _bad(SubjectiveReadinessState c) =>
      c.hasIllnessSymptoms ||
      c.hasPainSymptoms ||
      (c.unusualFatigue ?? false) ||
      (c.perceivedRecovery != null && c.perceivedRecovery! <= 4) ||
      (c.legSoreness != null && c.legSoreness! >= 7) ||
      (c.upperBodySoreness != null && c.upperBodySoreness! >= 7) ||
      (c.sleepQuality != null && c.sleepQuality! <= 3) ||
      // XC-ERHOLUNG-4: not fit after a poor night.
      (c.perceivedRecovery != null &&
          c.perceivedRecovery! <= 5 &&
          c.sleepQuality != null &&
          c.sleepQuality! <= 5);

  static bool _good(SubjectiveReadinessState c) =>
      !_bad(c) &&
      c.perceivedRecovery != null &&
      c.perceivedRecovery! >= 7 &&
      (c.legSoreness == null || c.legSoreness! <= 4);

  static String _checkText(SubjectiveReadinessState c) {
    String n(double v) => v.round().toString();
    return [
      if (c.perceivedRecovery != null) 'Erholung ${n(c.perceivedRecovery!)}/10',
      if (c.sleepQuality != null) 'Schlaf ${n(c.sleepQuality!)}/10',
      if (c.legSoreness != null) 'Beine ${n(c.legSoreness!)}/10',
      if (c.upperBodySoreness != null)
        'Oberkörper ${n(c.upperBodySoreness!)}/10',
      if (c.hasIllnessSymptoms) 'Krankheitszeichen',
      if (c.hasPainSymptoms) 'Schmerzen',
      if (c.unusualFatigue ?? false) 'ungewöhnlich müde',
    ].join(', ');
  }
}
