/// XC-RUHE-2 · Zusätzlicher Ruhetag nach Bedarf.
///
/// Die Ruhetage in der Trainingswoche sind das Pflichtminimum (Jan,
/// 7.12.2026: «das ist ja nur der Pflicht-Pausentag, aber wenn ich mehr
/// brauche, musst du mehr einplanen»). Darüber hinaus wird ein Tag Ruhetag,
/// wenn der Morgen es verlangt – nicht nur locker, wie bei einem einzelnen
/// zurückhaltenden Signal (XC-HRV-1).
///
/// Ein zusätzlicher Ruhetag, wenn heute eines davon gilt:
/// 1. Mehrere Erholungswerte der Nacht liegen deutlich unter der eigenen
///    Basis (Status «severe» von [ObjectiveRecoveryContext]: zwei Signale
///    sehr tief, oder eines sehr tief und eines tief). HRV-gesteuertes
///    Training legt bei gesunkener HRV lockeres Training oder Ruhe fest
///    (Kiviniemi et al. 2007, doi:10.1007/s00421-007-0552-2; Vesterinen et
///    al. 2016, doi:10.1249/MSS.0000000000000910); bei mehreren deutlich
///    abweichenden Markern zugleich ist Ruhe die vorsichtige Wahl
///    (Trainingspraxis).
/// 2. Der Morgen hält heute zurück, und die Nachtwerte hielten schon an
///    den zwei Morgen davor zurück: der dritte Morgen in Folge. Eine über
///    Tage gesunkene HRV bzw. ein über Tage erhöhter Ruhepuls zeigt eine
///    aufsummierte Ermüdung (Plews et al. 2012,
///    doi:10.1007/s00421-012-2354-4); früh entlasten ist die beste
///    Vorbeugung gegen Übertraining (Meeusen et al. 2013, ECSS/ACSM-
///    Konsens, doi:10.1249/MSS.0b013e318279a10a). Drei Morgen als Grenze
///    sind Trainingspraxis. War einer der zwei Tage davor schon
///    trainingsfrei, bleibt es bei lockerem Training: Ein 7-Tage-Schnitt
///    erholt sich langsamer als der Körper, sonst folgte Ruhetag auf
///    Ruhetag (Trainingspraxis).
/// 3. Der Check-in von heute sagt «erschöpft» (Erholung ≤ 2 von 10, oder
///    ≤ 3 mit ungewöhnlicher Müdigkeit) oder meldet Krankheitszeichen.
///    Subjektive Angaben bilden die Belastung mindestens so gut ab wie
///    objektive Marker (Saw et al. 2016, doi:10.1136/bjsports-2015-094758).
///    Die Grenzen sind Trainingspraxis.
///
/// Ohne HRV gelten Ruhepuls und Schlaf (1, 2), ohne Uhrwerte der Check-in
/// (3). Ohne jedes Morgensignal plant der Coach keinen zusätzlichen Ruhetag
/// aus der Last allein: Last-Kennzahlen wie Akut-zu-chronisch sagen eine
/// Überlastung nicht verlässlich voraus (Impellizzeri et al. 2020,
/// doi:10.1123/ijspp.2019-0864); dann gelten der Pflicht-Ruhetag, höchstens
/// sechs Trainingstage am Stück und der Abstand der harten Tage.
///
/// Der Coach empfiehlt, der Athlet entscheidet: Wer trotzdem trainieren
/// will, wählt für den Tag eine Sportart; dann gilt die Wahl.
library;

import '../xc_athlete_state/subjective_readiness_state.dart';
import 'hard_day_readiness.dart';
import 'objective_recovery.dart';

enum RestNeedCause { severeNight, persistentHold, checkIn }

class RestNeed {
  const RestNeed._(this.cause, this.reason);

  final RestNeedCause cause;

  /// Der Satz, den der Tag zeigt; beginnt mit [prefix].
  final String reason;

  static const prefix = 'Zusätzlicher Ruhetag:';

  /// Wie viele Morgen in Folge zurückhalten müssen (heute mitgezählt).
  static const persistentMornings = 3;

  /// Der Bedarf heute aus den Nachtwerten von heute ([recovery]), den
  /// Nachtwerten der Morgen davor ([before], jüngster zuerst), dem Check-in
  /// von heute ([checkIn], nur wenn heute erfasst) und der Bereitschaft von
  /// heute ([readiness]); null: kein zusätzlicher Ruhetag.
  /// [restedRecently]: einer der zwei Tage vor heute war trainingsfrei.
  static RestNeed? of({
    ObjectiveRecoveryContext? recovery,
    List<ObjectiveRecoveryContext?> before = const [],
    bool restedRecently = false,
    SubjectiveReadinessState? checkIn,
    HardDayReadiness readiness = HardDayReadiness.unknown,
  }) {
    final check = checkIn != null && checkIn.hasData ? checkIn : null;
    if (check != null && _exhausted(check)) {
      return RestNeed._(
        RestNeedCause.checkIn,
        '$prefix Dein Check-in sagt ${_checkText(check)}. Heute erholt sich '
        'der Körper am besten ohne Training; wenn es dir morgen besser geht, '
        'geht der Plan weiter (subjektive Angaben: Saw et al. 2016).',
      );
    }
    if (recovery != null && recovery.status == ObjectiveRecoveryStatus.severe) {
      return RestNeed._(
        RestNeedCause.severeNight,
        '$prefix Mehrere Erholungswerte der Nacht liegen deutlich unter '
        'deiner Basis (${_flagged(recovery)}). Bei so deutlichen '
        'Abweichungen ist Ruhe die vorsichtige Wahl (HRV-gesteuertes '
        'Training: Kiviniemi et al. 2007, Vesterinen et al. 2016).',
      );
    }
    if (readiness.hold &&
        !restedRecently &&
        (readiness.source == ReadinessSource.hrv ||
            readiness.source == ReadinessSource.restingPulse) &&
        before.length >= persistentMornings - 1 &&
        before
            .take(persistentMornings - 1)
            .every((r) => r != null && _holds(r))) {
      final signal = readiness.source == ReadinessSource.hrv
          ? 'Deine HRV'
          : 'Dein Ruhepuls';
      return RestNeed._(
        RestNeedCause.persistentHold,
        '$prefix $signal hält heute den dritten Morgen in Folge zurück '
        '(${readiness.basis}). Die Ermüdung summiert sich; ein Tag ganz '
        'ohne Training entlastet früh, bevor sie sich festsetzt (Plews et '
        'al. 2012, Meeusen et al. 2013).',
      );
    }
    return null;
  }

  /// Ein Morgen, dessen Nachtwerte zurückhalten (wie [HardDayReadiness]
  /// aus HRV oder Ruhepuls).
  static bool _holds(ObjectiveRecoveryContext r) {
    final readiness = HardDayReadiness.of(recovery: r);
    return readiness.hold &&
        (readiness.source == ReadinessSource.hrv ||
            readiness.source == ReadinessSource.restingPulse);
  }

  static bool _exhausted(SubjectiveReadinessState c) {
    final recovery = c.perceivedRecovery;
    return c.hasIllnessSymptoms ||
        (recovery != null &&
            (recovery <= 2 || (recovery <= 3 && (c.unusualFatigue ?? false))));
  }

  static String _flagged(ObjectiveRecoveryContext r) => [
    for (final s in r.signals)
      if (s.level != RecoverySignalLevel.normal) s.summary,
  ].join(', ');

  static String _checkText(SubjectiveReadinessState c) => [
    if (c.perceivedRecovery != null)
      'Erholung ${c.perceivedRecovery!.round()}/10',
    if (c.unusualFatigue ?? false) 'ungewöhnlich müde',
    if (c.hasIllnessSymptoms) 'Krankheitszeichen',
  ].join(', ');
}
