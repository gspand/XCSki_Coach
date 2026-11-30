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
  const ControlTestPlan({required this.setup, this.lastDone});
  final ControlTestSetup setup;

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
