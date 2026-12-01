/// XC-SCHWELLE-1 · Schwellentest ohne Laktat.
///
/// Ohne Laktatmessgerät gibt es keinen Stufentest. Der Ersatz ist ein
/// 30-Minuten-Test im gleichmäßigen Renntempo: Der mittlere Puls der
/// letzten 20 Minuten liegt nahe an der zweiten Schwelle (Friel 2009,
/// The Triathlete's Training Bible; McGehee et al. 2005, J Strength Cond
/// Res 19:553: 30-min-Zeitfahren als Feldschätzung der Laktatschwelle).
/// Der Test misst LT2; LT1 folgt aus dem eigenen Verhältnis LT1/LT2 des
/// letzten Laktattests in einer anderen Sportart, sonst aus 90 % von LT2
/// (Trainingspraxis: VT1 liegt bei Trainierten bei rund 88–92 % der
/// Puls an VT2, Seiler 2010). Er ist genauer als die HFmax-Schätzung und
/// ungenauer als ein Stufentest; die App sagt das bei jedem Bereich.
///
/// Ausgewertet wird aus der Aufzeichnung: das 30-Minuten-Fenster mit dem
/// höchsten mittleren Puls, davon die letzten 20 Minuten. Der Athlet
/// übernimmt das Ergebnis in der Auswertung der Einheit (er entscheidet,
/// ob der Test gelungen war).
library;

import 'dart:convert';

import '../domain/training_plan.dart';
import '../domain/xc_modality.dart';
import '../intelligence/load/stimulus_models.dart';
import '../intelligence/training_need/need_types.dart';
import '../intelligence/workout_selection/intensity_prescription.dart';
import '../intelligence/workout_selection/modality_dose.dart';
import '../intelligence/workout_selection/workout_prescription.dart';

/// Ein übernommener Schwellentest.
class ThresholdFieldResult {
  const ThresholdFieldResult({
    required this.day,
    required this.sport,
    required this.lt2Hr,
    required this.lt1Hr,
    required this.lt1Basis,
    this.sessionId,
  });

  final CalendarDay day;

  /// 'ski', 'ercolina', 'running' oder 'cycling'.
  final String sport;
  final int lt2Hr, lt1Hr;

  /// Woher LT1 kommt, ein Satzteil.
  final String lt1Basis;
  final String? sessionId;

  Map<String, dynamic> toJson() => {
    'day': day.key,
    'sport': sport,
    'lt2': lt2Hr,
    'lt1': lt1Hr,
    'lt1Basis': lt1Basis,
    if (sessionId != null) 'session': sessionId,
  };

  static ThresholdFieldResult? fromJson(Map<String, dynamic> j) {
    try {
      return ThresholdFieldResult(
        day: CalendarDay.parse(j['day'] as String),
        sport: j['sport'] as String,
        lt2Hr: (j['lt2'] as num).toInt(),
        lt1Hr: (j['lt1'] as num).toInt(),
        lt1Basis: j['lt1Basis'] as String? ?? '',
        sessionId: j['session'] as String?,
      );
    } catch (_) {
      return null;
    }
  }

  static String encodeAll(List<ThresholdFieldResult> all) =>
      jsonEncode([for (final r in all) r.toJson()]);

  /// Ältester zuerst.
  static List<ThresholdFieldResult> decodeAll(String? value) {
    if (value == null || value.isEmpty) return const [];
    try {
      return [
        for (final j in jsonDecode(value) as List)
          ?ThresholdFieldResult.fromJson(j as Map<String, dynamic>),
      ]..sort((a, b) => a.day.compareTo(b.day));
    } catch (_) {
      return const [];
    }
  }
}

abstract final class ThresholdFieldTest {
  static const idPrefix = 'assessment-field-';
  static const effortMinutes = 30;
  static const measureMinutes = 20;

  /// So lange gilt ein Test: sechs bis zwölf Wochen Training verschieben
  /// die Schwellen messbar (Faude et al. 2009); wie beim Stufentest.
  static const validDays = 84;

  /// LT1 ohne eigenes Verhältnis (Trainingspraxis, siehe oben).
  static const lt1Share = .90;

  static bool isFieldTest(WorkoutPrescription? p) =>
      p?.id.startsWith(idPrefix) ?? false;

  /// LT1 aus LT2: mit dem eigenen Verhältnis [ownRatio] (LT1/LT2 im
  /// letzten Laktattest), sonst [lt1Share].
  static int lt1From(int lt2, {double? ownRatio}) {
    final r = ownRatio != null && ownRatio > .8 && ownRatio < .97
        ? ownRatio
        : lt1Share;
    return (lt2 * r).round();
  }

  /// LT2 aus dem Pulsverlauf ([seconds], bpm), ältester zuerst: das
  /// 30-Minuten-Fenster mit dem höchsten Mittel, davon die letzten 20
  /// Minuten. Null ohne durchgehende 30 Minuten (Lücken über 30 s) oder
  /// unter 80 % der [maxHr].
  static int? lt2From(List<(double, double)> hr, {int? maxHr}) {
    if (hr.length < 2) return null;
    const window = effortMinutes * 60.0, tail = measureMinutes * 60.0;
    double? best;
    double? bestTail;
    var j = 0;
    for (var i = 0; i < hr.length; i++) {
      final start = hr[i].$1;
      while (j < hr.length && hr[j].$1 < start + window) {
        j++;
      }
      if (j >= hr.length && hr.last.$1 - start < window - 5) break;
      final part = hr.sublist(i, j);
      var gap = false;
      for (var k = 1; k < part.length; k++) {
        if (part[k].$1 - part[k - 1].$1 > 30) gap = true;
      }
      if (gap || part.length < 30) continue;
      double mean(Iterable<(double, double)> v) {
        final l = v.toList();
        return l.fold(0.0, (a, b) => a + b.$2) / l.length;
      }

      final m = mean(part);
      if (best == null || m > best) {
        best = m;
        bestTail = mean(part.where((p) => p.$1 >= start + window - tail));
      }
    }
    if (bestTail == null) return null;
    if (maxHr != null && bestTail < .8 * maxHr) return null;
    return bestTail.round();
  }

  static WorkoutPrescription prescription(XcModality modality) {
    final snow = ModalityDoseModel.isSnow(modality);
    final total = snow ? 90 : 70;
    const warm = 20;
    final cool = total - warm - effortMinutes;
    final where = snow
        ? 'auf einer Runde mit gleichmäßigem Profil (flach bis wellig), die '
              'du in deiner Renntechnik läufst'
        : modality == XcModality.cycling
        ? 'auf der Rolle oder einer flachen Strecke ohne Stopps'
        : modality.isErcolina
        ? 'auf der Ercolina mit gleichmäßiger Zugfrequenz'
        : 'auf einer flachen Strecke ohne Stopps';
    return WorkoutPrescription(
      id: '$idPrefix${modality.key}',
      title: '${modality.label} Schwellentest ohne Laktat (30 min)',
      modality: modality,
      family: WorkoutFamilyType.assessmentWorkout,
      totalDurationMinutes: total,
      warmupMinutes: warm,
      workMinutes: effortMinutes,
      cooldownMinutes: cool,
      structureDescription:
          '$warm min einlaufen, darin 3 × 1 min zügig. Dann 30 min so '
          'schnell, wie du es gleichmäßig über die ganze Zeit halten kannst – '
          'wie ein 30-Minuten-Rennen, nicht schneller anfangen als aufhören. '
          'Danach $cool min locker in Zone 1.',
      testProtocol:
          'Wie: $where. Ausgeruht (zwei lockere Tage davor), mit Brustgurt. '
          'Die 30 min ohne Pause, gleichmäßig, am Ende sollst du nicht mehr '
          'zulegen können. Gemessen wird automatisch: der mittlere Puls der '
          'letzten 20 min ist deine zweite Schwelle (LT2). In der Auswertung '
          'der Einheit übernimmst du ihn mit «Als Schwellentest übernehmen». '
          'Ohne Laktat ist das eine Schätzung (Friel 2009; McGehee et al. '
          '2005); ein Stufentest mit Laktat ist genauer, sobald du ein '
          'Messgerät hast.',
      workIntensity: IntensityPrescription(
        modality: modality,
        targetType: IntensityTargetType.rpe,
        zoneLabel: '30 min gleichmäßig maximal',
        rationale:
            'Der mittlere Puls der letzten 20 min eines 30-min-Tests liegt '
            'nahe an der zweiten Schwelle (Friel 2009; McGehee et al. 2005).',
        rpeTarget: 'RPE 8–9, gleichmäßig über 30 min',
      ),
      recoveryIntensity: IntensityPrescription(
        modality: modality,
        targetType: IntensityTargetType.rpe,
        zoneLabel: 'Zone 1',
        rationale: 'Ein- und Auslaufen locker.',
        rpeTarget: 'RPE 1–2',
      ),
      intendedStimuli: const [StimulusType.threshold],
      primaryNeedAddressed: TrainingNeedType.threshold,
      recoveryCost: RecoveryCost.high,
      isAssessmentWorkout: true,
      notes: const [
        'Diagnostik ohne Laktat: schätzt deine zweite Schwelle aus dem Puls.',
      ],
    );
  }

  /// Ob ein Test dieser Sportart bis [day] noch gilt.
  static bool current(
    List<ThresholdFieldResult> all,
    String sport,
    CalendarDay day,
  ) => all.any(
    (r) =>
        r.sport == sport &&
        !day.isBefore(r.day) &&
        r.day.daysUntil(day) <= validDays,
  );
}
