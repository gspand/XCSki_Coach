/// XC-KONTROLLE-1 · Kontrolltest: alle zwei Wochen dieselbe submaximale
/// Messung, als eigene Reihe.
///
/// Drei feste Leistungsstufen auf demselben Gerät (Rolle oder Ercolina),
/// gemessen wird die Herzfrequenz am Ende jeder Stufe. Sinkt sie bei
/// gleicher Leistung, ist die Ausdauer bei dieser Last ökonomischer
/// geworden (Lamberts et al. 2011, Br J Sports Med: submaximaler Radtest;
/// Buchheit 2014, Front Physiol: Belastungs-HF bei fester Last, typischer
/// Fehler 1–2 %). Der Test ist locker (alle Stufen unter der ersten
/// Schwelle) und ersetzt eine lockere Einheit; er ist kein harter Reiz.
///
/// Die Reihe zeigt, was gemessen wurde, neben dem Training davor. Sie
/// rechnet kein Modell «was wirkt»: zu wenige Punkte, zu viele Einflüsse.
library;

import 'dart:convert';

import '../domain/training_plan.dart';
import '../domain/xc_modality.dart';
import '../intelligence/load/stimulus_models.dart';
import '../intelligence/training_need/need_types.dart';
import '../intelligence/workout_selection/intensity_prescription.dart';
import '../intelligence/workout_selection/objective_recovery.dart';
import '../intelligence/workout_selection/workout_prescription.dart';

/// Das Gerät des Kontrolltests: immer dasselbe, sonst ist die Reihe nicht
/// vergleichbar.
enum ControlTestDevice {
  rolle('Rolle', XcModality.cycling),
  ercolina('Ercolina', XcModality.ercolinaDoublePoling);

  const ControlTestDevice(this.label, this.modality);
  final String label;
  final XcModality modality;
}

/// Gerät und Stufen, einmal festgelegt.
class ControlTestSetup {
  const ControlTestSetup({
    this.enabled = true,
    this.device = ControlTestDevice.rolle,
    this.watts = defaultWatts,
  });

  /// Rolle: drei Stufen unter der ersten Schwelle der meisten trainierten
  /// Ausdauersportler (Trainingspraxis); der Athlet passt sie einmal an.
  static const defaultWatts = [120, 150, 180];

  final bool enabled;
  final ControlTestDevice device;
  final List<int> watts;

  ControlTestSetup copyWith({
    bool? enabled,
    ControlTestDevice? device,
    List<int>? watts,
  }) => ControlTestSetup(
    enabled: enabled ?? this.enabled,
    device: device ?? this.device,
    watts: watts ?? this.watts,
  );

  String encode() =>
      jsonEncode({'on': enabled, 'device': device.name, 'watts': watts});

  static ControlTestSetup decode(String? value) {
    if (value == null || value.isEmpty) return const ControlTestSetup();
    try {
      final j = jsonDecode(value) as Map<String, dynamic>;
      final watts = [for (final w in j['watts'] as List) (w as num).toInt()];
      return ControlTestSetup(
        enabled: j['on'] != false,
        device: ControlTestDevice.values.firstWhere(
          (d) => d.name == j['device'],
          orElse: () => ControlTestDevice.rolle,
        ),
        watts: watts.length == 3 && watts.every((w) => w > 0)
            ? watts
            : defaultWatts,
      );
    } catch (_) {
      return const ControlTestSetup();
    }
  }
}

/// Ein eingetragener Kontrolltest.
class ControlTestResult {
  const ControlTestResult({
    required this.day,
    required this.device,
    required this.watts,
    required this.heartRates,
    this.lactate,
    this.note = '',
  });

  final CalendarDay day;
  final ControlTestDevice device;

  /// Die drei Stufen in Watt, wie an diesem Tag gefahren.
  final List<int> watts;

  /// Mittlere Herzfrequenz der letzten zwei Minuten jeder Stufe.
  final List<int> heartRates;

  /// Laktat am Ende der dritten Stufe (mmol/L), wenn gemessen.
  final double? lactate;
  final String note;

  /// Vergleichbar mit [other]: gleiches Gerät, gleiche Stufen.
  bool comparableTo(ControlTestResult other) =>
      device == other.device &&
      watts.length == other.watts.length &&
      [
        for (var i = 0; i < watts.length; i++) watts[i] == other.watts[i],
      ].every((x) => x);

  Map<String, dynamic> toJson() => {
    'day': day.key,
    'device': device.name,
    'watts': watts,
    'hr': heartRates,
    if (lactate != null) 'la': lactate,
    if (note.isNotEmpty) 'note': note,
  };

  static ControlTestResult? fromJson(Map<String, dynamic> j) {
    try {
      final hr = [for (final h in j['hr'] as List) (h as num).toInt()];
      final watts = [for (final w in j['watts'] as List) (w as num).toInt()];
      if (hr.length != 3 || watts.length != 3) return null;
      return ControlTestResult(
        day: CalendarDay.parse(j['day'] as String),
        device: ControlTestDevice.values.firstWhere(
          (d) => d.name == j['device'],
        ),
        watts: watts,
        heartRates: hr,
        lactate: (j['la'] as num?)?.toDouble(),
        note: j['note'] as String? ?? '',
      );
    } catch (_) {
      return null;
    }
  }

  static String encodeAll(List<ControlTestResult> all) =>
      jsonEncode([for (final r in all) r.toJson()]);

  /// Ältester zuerst.
  static List<ControlTestResult> decodeAll(String? value) {
    if (value == null || value.isEmpty) return const [];
    try {
      final out = [
        for (final j in jsonDecode(value) as List)
          ?ControlTestResult.fromJson(j as Map<String, dynamic>),
      ]..sort((a, b) => a.day.compareTo(b.day));
      return out;
    } catch (_) {
      return const [];
    }
  }
}

/// Was der Plan für den Kontrolltest braucht.
class ControlTestPlan {
  const ControlTestPlan({
    required this.setup,
    this.lastDone,
    this.results = const [],
  });
  final ControlTestSetup setup;

  /// Alle eingetragenen Tests, ältester zuerst (XC-UMFANG-5).
  final List<ControlTestResult> results;

  /// Tag des letzten eingetragenen Tests; null: noch keiner.
  final CalendarDay? lastDone;
}

abstract final class ControlTest {
  /// Alle zwei Wochen (Trainingspraxis: ein Mesozyklus-Abschnitt; öfter
  /// misst vor allem Tagesschwankung).
  static const intervalDays = 14;
  static const warmupMinutes = 10;
  static const stepMinutes = 6;
  static const steps = 3;

  /// Einfahren und drei Stufen, dazu mindestens 5 min ausfahren.
  static const minMinutes = warmupMinutes + steps * stepMinutes + 5;

  /// Ein Messtag, kein Umfangstag: höchstens eine Stunde.
  static const maxMinutes = 60;

  /// Unterschiede darunter liegen im Messrauschen (typischer Fehler der
  /// Belastungs-HF 1–2 %, Buchheit 2014).
  static const noiseBpm = 3;

  static const idPrefix = 'control-test-';

  static bool isControlTest(WorkoutPrescription? p) =>
      p?.id.startsWith(idPrefix) ?? false;

  /// Der Kontrolltest als Einheit von [minutes] Minuten; was nach den Stufen
  /// bleibt, ist lockeres Ausfahren.
  static WorkoutPrescription prescription(
    ControlTestSetup setup, {
    required int minutes,
  }) {
    final total = minutes < minMinutes ? minMinutes : minutes;
    final work = steps * stepMinutes;
    final cool = total - warmupMinutes - work;
    final w = setup.watts;
    final device = setup.device;
    final modality = device.modality;
    final rolle = device == ControlTestDevice.rolle;
    final where = rolle
        ? 'Auf der Rolle im Ergomodus (feste Watt)'
        : 'Auf der Ercolina nach ihrer Wattanzeige; zeigt sie keine Watt, '
              'jedes Mal dieselbe Widerstandsstufe und Zugfrequenz';
    final steps3 = '${w[0]}, ${w[1]} und ${w[2]} W';
    final protocol =
        'Wie: $where. Gleiche Bedingungen wie beim letzten Mal: ähnliche '
        'Tageszeit, ausgeruht (am Vortag nichts Hartes und nichts sehr '
        'Langes), drei Stunden vorher kein Koffein, normal gegessen und '
        'getrunken, gleicher Raum und Ventilator. $warmupMinutes min '
        'einfahren unter der ersten Stufe. Dann ohne Pause drei Stufen zu '
        'je $stepMinutes min: $steps3. Gemessen: die mittlere Herzfrequenz '
        'der letzten zwei Minuten jeder Stufe (Brustgurt, Uhr zeigt den '
        'Rundenschnitt: Runde nach 4 min drücken). Wenn du willst, am Ende '
        'der dritten Stufe eine Laktatprobe. Die drei Werte trägst du unter '
        'Einstellungen › Kontrolltest ein. Danach $cool min locker '
        'ausfahren.';
    return WorkoutPrescription(
      id: '$idPrefix${device.name}',
      title: '${device.label} Kontrolltest (3 × $stepMinutes min)',
      modality: modality,
      family: WorkoutFamilyType.assessmentWorkout,
      totalDurationMinutes: total,
      warmupMinutes: warmupMinutes,
      workMinutes: work,
      cooldownMinutes: cool,
      structureDescription:
          '$warmupMinutes min locker einfahren. Dann ohne Pause '
          '3 × $stepMinutes min mit festen Watt: $steps3. In jeder Stufe '
          'die Leistung halten, die Herzfrequenz nicht steuern, nur '
          'ablesen: Mittel der letzten zwei Minuten notieren. Alle Stufen '
          'bleiben locker (du kannst ganze Sätze sprechen). $cool min locker '
          'ausfahren in Zone 1.',
      workIntensity: IntensityPrescription(
        modality: modality,
        targetType: IntensityTargetType.powerWatt,
        zoneLabel: 'Feste Watt: $steps3',
        rationale:
            'Feste Last, gemessen wird die Herzfrequenz: sinkt sie bei '
            'gleicher Leistung, ist die Last leichter geworden (Lamberts et '
            'al. 2011; Buchheit 2014).',
        minPowerWatt: w[0].toDouble(),
        maxPowerWatt: w[2].toDouble(),
        rpeTarget:
            'Stufe 1 sehr locker, Stufe 3 locker bis mittel (RPE 3–4). Wird '
            'Stufe 3 deutlich anstrengender, die Watt beim nächsten Mal '
            'nicht ändern, sondern es notieren.',
      ),
      recoveryIntensity: IntensityPrescription(
        modality: modality,
        targetType: IntensityTargetType.rpe,
        zoneLabel: 'Zone 1',
        rationale: 'Einfahren und Ausfahren locker.',
        rpeTarget: 'RPE 1–2',
      ),
      intendedStimuli: const [StimulusType.aerobicBase],
      primaryNeedAddressed: TrainingNeedType.aerobicBase,
      recoveryCost: RecoveryCost.low,
      isAssessmentWorkout: true,
      testProtocol: protocol,
      notes: const [
        'Kontrolltest: dieselbe Messung alle zwei Wochen; die Reihe steht '
            'unter Einstellungen › Kontrolltest.',
      ],
    );
  }
}

/// XC-KONTROLLE-2 · Kurzfristige Steuerung: Zweimal hintereinander liegt
/// der Puls der letzten Stufe um mindestens [ControlTest.noiseBpm] über dem
/// Test davor, an beiden Tagen bei normalen Erholungswerten. Dann zeigt
/// der Coach einen Hinweis mit einem Vorschlag; der Athlet entscheidet.
///
/// Warum zwei: Ein Wert allein liegt oft im Tagesrauschen (Buchheit 2014).
/// Warum nur bei normaler Erholung: Bei belasteten Werten erklärt die
/// Ermüdung den Puls, dafür gibt es die Tagesreaktion (XC-REAKTION-1).
class ControlTestTrend {
  const ControlTestTrend({
    required this.reference,
    required this.latest,
    required this.riseBpm,
    required this.title,
    required this.proposal,
    this.lactateRise,
  });

  /// Der letzte Test vor dem Anstieg und der jüngste Test.
  final ControlTestResult reference, latest;

  /// Anstieg der letzten Stufe gegenüber [reference] im jüngsten Test.
  final int riseBpm;

  /// Laktat nach Stufe 3 gegenüber [reference], wenn an beiden Tagen
  /// gemessen.
  final double? lactateRise;
  final String title, proposal;

  /// Der Trend der neuesten vergleichbaren Reihe in [all] (ältester
  /// zuerst); null: kein Hinweis.
  ///
  /// [recoveryOn]: Erholungsstatus an einem Tag. [trainingBefore]: Minuten
  /// Training in den 14 Tagen vor einem Tag.
  static ControlTestTrend? of(
    List<ControlTestResult> all, {
    required ObjectiveRecoveryStatus? Function(CalendarDay day) recoveryOn,
    required int Function(CalendarDay day) trainingBefore,
  }) {
    if (all.length < 3) return null;
    final c = all.last;
    final series = [
      for (final r in all)
        if (r.comparableTo(c)) r,
    ];
    if (series.length < 3) return null;
    final a = series[series.length - 3], b = series[series.length - 2];
    final riseB = b.heartRates[2] - a.heartRates[2];
    final riseC = c.heartRates[2] - a.heartRates[2];
    if (riseB < ControlTest.noiseBpm || riseC < ControlTest.noiseBpm) {
      return null;
    }
    bool strained(CalendarDay d) => switch (recoveryOn(d)) {
      ObjectiveRecoveryStatus.strained ||
      ObjectiveRecoveryStatus.severe => true,
      _ => false,
    };
    if (strained(b.day) || strained(c.day)) return null;
    final la = a.lactate != null && c.lactate != null
        ? c.lactate! - a.lactate!
        : null;
    final before = trainingBefore(a.day), now = trainingBefore(c.day);
    final drop = before <= 0 ? 0 : ((1 - now / before) * 100).round();
    String h(int m) => (m / 60).toStringAsFixed(1).replaceAll('.', ',');
    final laText = la == null
        ? ''
        : la >= .3
        ? ' Das Laktat nach Stufe 3 liegt ebenfalls höher '
              '(+${la.toStringAsFixed(1).replaceAll('.', ',')} mmol/L): '
              'dieselbe Last ist wirklich schwerer geworden.'
        : ' Das Laktat nach Stufe 3 ist nicht gestiegen: vielleicht nur der '
              'Puls (Hitze, Koffein, Flüssigkeit), die Leistung trägt noch.';
    final proposal = drop >= 15
        ? 'In den 14 Tagen vor dem letzten Test hast du ${h(now)} h '
              'trainiert, $drop % weniger als vor dem Test am '
              '${a.day.day}.${a.day.month}. (${h(before)} h). Der '
              'wahrscheinlichste Grund ist der fehlende Umfang. Vorschlag: '
              'die nächsten zwei Wochen so fahren, wie der Plan sie zeigt, '
              'Ausfälle nicht nachholen.$laText'
        : 'Der Umfang ist gehalten (${h(now)} h gegenüber ${h(before)} h) '
              'und die Erholungswerte sind normal. Mögliche Gründe: ein '
              'beginnender Infekt, Hitze, wenig Schlaf, andere '
              'Testbedingungen, oder die Belastung summiert sich, ohne dass '
              'HRV und Ruhepuls es schon zeigen. Vorschlag: die nächste '
              'Woche locker fahren (harte Einheiten durch lockere ersetzen) '
              'und den Test danach unter gleichen Bedingungen wiederholen. '
              'Fühlst du dich krank oder steigt er weiter, ärztlich '
              'abklären.$laText';
    return ControlTestTrend(
      reference: a,
      latest: c,
      riseBpm: riseC,
      lactateRise: la,
      title:
          'Kontrolltest zweimal höher: +$riseB und +$riseC bpm in Stufe 3 '
          'gegenüber dem ${a.day.day}.${a.day.month}.',
      proposal: proposal,
    );
  }
}

/// XC-KONTROLLE-3 · Der Kontrolltest als Formmarker.
///
/// Gemessen wird der Puls bei festen Watt. Umgerechnet heißt das: Leistung
/// bei gleichem Puls. Steigt sie, ist die aerobe Fitness besser geworden
/// (Lamberts et al. 2011, Br J Sports Med 45:797; Buchheit 2014, Front
/// Physiol 5:73: submaximale Belastungs-HF als Fitnessmarker, typischer
/// Fehler 1–2 %). Die Steigung Puls je Watt stammt aus den eigenen Stufen
/// der Reihe (Mittel der Tests), nicht aus einer Tabelle.
///
/// Die Schwellen im Puls bleiben dabei, wo sie sind: Der Puls an LT1 und
/// LT2 ändert sich mit dem Training wenig, die Leistung dort deutlich
/// (Faude et al. 2009, Sports Med 39:469). Deshalb verschiebt der Test
/// keine Pulszonen, sondern die Form: die Rennprognose und über sie das
/// Soll. Dass die Rennzeit im Verhältnis 1 / Leistung bei gleichem Puls
/// folgt, ist eine Näherung wie beim VO₂max der Uhr (Trainingspraxis).
///
/// Tests an Tagen mit belasteten Erholungswerten zählen nicht: dann misst
/// der Puls die Nacht, nicht die Form.
class ControlTestForm {
  const ControlTestForm({
    required this.first,
    required this.latest,
    required this.wattsChange,
    required this.factor,
    required this.note,
    required this.tests,
  });

  /// Der erste und der jüngste gültige Test der Reihe.
  final ControlTestResult first, latest;

  /// Leistung beim Puls des ersten Tests: jetzt minus damals (W).
  final double wattsChange;

  /// Formmarker damals ÷ jetzt (< 1: schneller); 1 im Messrauschen.
  final double factor;

  /// «Kontrolltest Rolle 120/150/180 W: Puls −4 bpm, +9 W bei gleichem
  /// Puls (12.11. → 10.12.)».
  final String note;

  /// So viele gültige Tests trägt die Aussage.
  final int tests;

  /// Kleinste plausible Steigung Puls je Watt; darunter ist die Reihe
  /// nicht auswertbar (eine Stufe falsch eingetragen).
  static const minSlope = .1;

  /// Mehr als ±10 % Leistung bei gleichem Puls in einer Reihe ist bei
  /// Trainierten nicht plausibel; darüber liegt eher ein Messfehler vor.
  /// Dieselbe Grenze wie für Stufentest und VO₂max der Prognose
  /// (Trainingspraxis).
  static const maxChange = .10;

  /// Die Form aus der neuesten vergleichbaren Reihe in [all] (ältester
  /// zuerst) bis [until]; null ohne zwei gültige Tests.
  static ControlTestForm? of(
    List<ControlTestResult> all, {
    CalendarDay? until,
    ObjectiveRecoveryStatus? Function(CalendarDay day)? recoveryOn,
  }) {
    bool valid(ControlTestResult r) =>
        (until == null || !until.isBefore(r.day)) &&
        switch (recoveryOn?.call(r.day)) {
          ObjectiveRecoveryStatus.strained ||
          ObjectiveRecoveryStatus.severe => false,
          _ => true,
        };
    final usable = [
      for (final r in all)
        if (valid(r)) r,
    ];
    if (usable.length < 2) return null;
    final last = usable.last;
    final series = [
      for (final r in usable)
        if (r.comparableTo(last)) r,
    ];
    if (series.length < 2) return null;
    double mean(List<num> v) => v.fold(0.0, (a, b) => a + b) / v.length;
    double slope(ControlTestResult r) {
      final w = mean(r.watts), h = mean(r.heartRates);
      var num = 0.0, den = 0.0;
      for (var i = 0; i < r.watts.length; i++) {
        num += (r.watts[i] - w) * (r.heartRates[i] - h);
        den += (r.watts[i] - w) * (r.watts[i] - w);
      }
      return den == 0 ? 0 : num / den;
    }

    final b = mean([for (final r in series) slope(r)]);
    if (b < minSlope) return null;
    final first = series.first;
    // The latest value: the mean of the last two tests when the series has
    // three or more – one test alone carries the day's noise (Buchheit 2014).
    final recent = series.length >= 3
        ? series.sublist(series.length - 2)
        : [series.last];
    final hrThen = mean(first.heartRates);
    final hrNow = mean([for (final r in recent) mean(r.heartRates)]);
    final deltaHr = hrNow - hrThen;
    final base = mean(first.watts);
    final watts = -deltaHr / b;
    final change = (watts / base).clamp(-maxChange, maxChange);
    final inNoise = deltaHr.abs() < ControlTest.noiseBpm;
    final factor = inNoise ? 1.0 : 1 / (1 + change);
    String n(double v) => '${v >= 0 ? '+' : '−'}${v.abs().round()}';
    String d(CalendarDay x) => '${x.day}.${x.month}.';
    return ControlTestForm(
      first: first,
      latest: series.last,
      wattsChange: inNoise ? 0 : base * change,
      factor: factor,
      tests: series.length,
      note:
          'Kontrolltest ${first.device.label} ${first.watts.join('/')} W: '
          'Puls ${n(deltaHr)} bpm'
          '${inNoise ? ' (im Messrauschen)' : ', ${n(base * change)} W bei gleichem Puls'} '
          '(${d(first.day)} → ${d(series.last.day)})',
    );
  }
}
