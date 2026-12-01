/// XC-UMFANG-5 · Ermüdungszeichen, die die Entlastungswoche vorziehen.
///
/// Die Entlastung kommt sonst nach dem Kalender (drei Aufbauwochen,
/// XC-UMFANG-3). Zwei Messungen zeigen früher, dass sich Belastung über
/// Tage summiert:
///
/// 1. **HRV-Trend:** Das Sieben-Tage-Mittel von ln HRV liegt an mindestens
///    [lowMornings] der letzten [windowDays] Morgen unter der kleinsten
///    relevanten Änderung gegenüber den acht Wochen davor. Ein anhaltend
///    gesenktes Mittel geht funktionellem Overreaching voraus und zeigt sich
///    vor dem Leistungsabfall (Plews et al. 2012, Eur J Appl Physiol
///    112:3729; Plews et al. 2013, Sports Med 43:773); HRV-gesteuerte
///    Studien senken dann die Belastung (Vesterinen et al. 2016; Javaloyes
///    et al. 2019). Ein einzelner Morgen wirkt nur auf den Tag
///    (XC-ERHOLUNG-2). Die Zahl 5 von 7 ist Trainingspraxis.
/// 2. **Kontrolltest:** zweimal hintereinander höherer Puls bei gleicher
///    Leistung, an beiden Tagen mit normalen Erholungswerten
///    (XC-KONTROLLE-2; Lamberts et al. 2011; Buchheit 2014).
///
/// Der Athlet kann das unter Trainingswoche › Entlastungswochen abschalten.
library;

import '../workout_selection/objective_recovery.dart';

abstract final class EarlyDeloadSignal {
  static const windowDays = 7;
  static const lowMornings = 5;

  /// Der Grund in einem Satz, oder null. [hrvMs]: nächtliche HRV, ältester
  /// zuerst, der letzte Eintrag ist die jüngste gemessene Nacht.
  /// [controlTrend]: Titel des Kontrolltest-Hinweises, wenn er gilt.
  static String? of({required List<double?> hrvMs, String? controlTrend}) {
    var low = 0, known = 0;
    for (var i = 0; i < windowDays && hrvMs.length - i > 0; i++) {
      final level = ObjectiveRecoveryContext.trendLevel(
        hrvMs.sublist(0, hrvMs.length - i),
      );
      if (level == null) continue;
      known++;
      if (level != RecoverySignalLevel.normal) low++;
    }
    final hrv = known >= lowMornings && low >= lowMornings;
    if (hrv && controlTrend != null) {
      return 'Dein HRV-Sieben-Tage-Schnitt liegt an $low der letzten '
          '$windowDays Morgen unter deinem Normalbereich, und der '
          'Kontrolltest zeigt zweimal höheren Puls bei gleicher Leistung.';
    }
    if (hrv) {
      return 'Dein HRV-Sieben-Tage-Schnitt liegt an $low der letzten '
          '$windowDays Morgen unter deinem Normalbereich: Die Belastung '
          'summiert sich.';
    }
    if (controlTrend != null) {
      return '$controlTrend Bei normalen Erholungswerten heißt das: '
          'dieselbe Last ist schwerer geworden.';
    }
    return null;
  }
}
