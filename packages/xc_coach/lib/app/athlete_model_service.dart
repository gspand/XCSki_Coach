/// Ein Rechenweg pro Athlet: Daten → Zustand → Kapazitäten und Technik →
/// Limiter → Prognosestatus → Entscheidung → 14-Tage-Vorschlag.
///
/// Der Dienst baut keinen eigenen Zustand. Er liest die Entscheidung des
/// [CanonicalTodayService] (derselbe Weg wie HEUTE und PLAN), verdichtet sie
/// mit [AthleteCapacityState] und speichert das Ergebnis als unveränderlichen
/// Tagesstand in `athlete_model_snapshot`. Ein neuer Datenstand erzeugt eine
/// neue Zeile; ältere Stände bleiben erhalten.
///
/// Der Kern enthält keine athletenspezifischen Werte. Ziel, Profil, Technik,
/// Diagnostik und Daten kommen ausschließlich aus der Datenbank des Athleten.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../database/giulia_database.dart';
import '../domain/training_plan.dart';
import '../domain/xc_modality.dart';
import '../intelligence/athlete_profile/athlete_profile.dart';
import '../intelligence/race_forecast/race_forecast_model.dart';
import '../intelligence/race_forecast/race_forecast_repository.dart';
import '../intelligence/technique/technique_model.dart';
import '../intelligence/training_need/need_types.dart';
import '../intelligence/workout_selection/daily_coaching_decision.dart';
import '../intelligence/xc_athlete_state/athlete_capacity_state.dart';
import '../intelligence/xc_athlete_state/device_vo2_reader.dart';
import 'canonical_today.dart';

const athleteModelVersion = 'athlete-model-2';

/// Wie belastbar die numerische Rennprognose durch den Zustand gestützt ist.
enum ForecastEvidenceLevel {
  /// Keine rennähnliche Bezugsleistung: keine Zahl.
  notComputable('nicht berechenbar'),

  /// Zahl vorhanden, aber zentrale Leistungsgrößen sind unbekannt oder alt.
  limited('eingeschränkt'),

  /// Bezugsleistung aktuell und alle zentralen Größen bekannt.
  supported('gestützt');

  const ForecastEvidenceLevel(this.label);
  final String label;
}

class ForecastAssessment {
  const ForecastAssessment({
    required this.level,
    required this.reasons,
    this.snapshot,
    this.targetSeconds,
  });

  final ForecastEvidenceLevel level;
  final List<String> reasons;
  final RaceForecastSnapshot? snapshot;
  final int? targetSeconds;

  int? get gapSeconds => snapshot == null || targetSeconds == null
      ? null
      : snapshot!.centralSeconds - targetSeconds!;

  Map<String, dynamic> toJson() => {
    'level': level.name,
    'label': level.label,
    'reasons': reasons,
    if (snapshot != null) ...{
      'centralSeconds': snapshot!.centralSeconds,
      'lowSeconds': snapshot!.lowSeconds,
      'highSeconds': snapshot!.highSeconds,
      'status': snapshot!.status.name,
      'basisAgeDays': snapshot!.basisAgeDays,
      'formFactor': snapshot!.formFactor,
      'signature': snapshot!.signature,
      'method':
          'Riegel-Hochrechnung einer Bezugsleistung × Geräte-VO₂-Formfaktor',
    },
    if (targetSeconds != null) 'targetSeconds': targetSeconds,
    if (gapSeconds != null) 'gapSeconds': gapSeconds,
  };
}

/// Kurzfristige Bereitschaft, getrennt von langfristiger Fitness.
class ReadinessAssessment {
  const ReadinessAssessment({required this.signals, required this.label});
  final List<String> signals;
  final String label;

  Map<String, dynamic> toJson() => {'label': label, 'signals': signals};
}

class AthleteModelSnapshot {
  const AthleteModelSnapshot({
    required this.athleteId,
    required this.asOf,
    required this.document,
    required this.signature,
  });

  final String athleteId;
  final DateTime asOf;
  final Map<String, dynamic> document;
  final String signature;

  Map<String, dynamic> get decision =>
      (document['decision'] as Map).cast<String, dynamic>();
  Map<String, dynamic> get forecast =>
      (document['forecast'] as Map).cast<String, dynamic>();
  List<Map<String, dynamic>> get limiters => [
    for (final l in document['limiters'] as List)
      (l as Map).cast<String, dynamic>(),
  ];
  Map<String, dynamic> get capacity =>
      (document['capacity'] as Map).cast<String, dynamic>();
  List<Map<String, dynamic>> get diagnostics => [
    for (final d in document['diagnostics'] as List)
      (d as Map).cast<String, dynamic>(),
  ];
  List<Map<String, dynamic>> get plan => [
    for (final d in (document['plan'] as List? ?? const []))
      (d as Map).cast<String, dynamic>(),
  ];
}

class AthleteModelService {
  AthleteModelService({required this.database, required this.today});

  /// Ab dieser Trainingszeit gilt der heutige Tag als absolviert.
  static const minTrainedMinutesForDone =
      CanonicalTodayService.trainedTodayMinutes;

  final GiuliaDatabase database;
  final CanonicalTodayService today;

  /// Rechnet den vollständigen Modellstand des Athleten und speichert ihn,
  /// wenn sich der Datenstand seit dem letzten Stand des Tages geändert hat.
  AthleteModelSnapshot evaluate(
    String athleteId, {
    DateTime? now,
    int planDays = 14,
    bool persist = true,
  }) {
    final moment = now ?? DateTime.now();
    final canonical = today.of(athleteId, now: moment);
    final state = canonical.state;
    final capacity = AthleteCapacityState.from(
      state,
      deviceVo2: readDeviceVo2Observations(
        database,
        athleteId: athleteId,
        asOf: moment.toUtc(),
      ),
    );
    final profile = AthleteProfileRepository(database).load(athleteId);
    final limiters = capacity.limiters();
    final forecast = _forecast(
      athleteId,
      moment,
      capacity,
      state.goal?.targetDurationSeconds,
    );
    final readiness = _readiness(canonical, capacity);
    // Ist heute schon trainiert, gilt die nächste Empfehlung für morgen –
    // aus derselben Wochenplanung, die das heutige Training einrechnet.
    final doneToday = today.doneMinutesToday(athleteId, now: moment);
    final needWeek = planDays > 0 || doneToday >= minTrainedMinutesForDone;
    final week = needWeek
        ? today.week(athleteId, now: moment, days: planDays > 1 ? planDays : 2)
        : const <CoachDay>[];
    final nextDay = doneToday >= minTrainedMinutesForDone && week.length > 1
        ? week[1]
        : null;
    final decision = <String, dynamic>{
      'forDay': (nextDay?.day ?? CalendarDay.ofLocal(moment.toLocal())).key,
      'doneTodayMinutes': doneToday,
      ...(nextDay == null
          ? _decision(canonical.decision, state.technique, capacity)
          : _decisionForDay(nextDay, state.technique, capacity)),
    };
    final plan = [for (final d in week.take(planDays)) _planDay(d)];
    final vol = today.volumeStatus(athleteId, now: moment);

    final cov = state.dataCoverage;
    final load = state.trainingLoad;
    final inputs = <String, dynamic>{
      'athleteId': athleteId,
      'day': CalendarDay.ofLocal(moment.toLocal()).key,
      'profile': {
        'weeklyHoursMax': profile.weeklyHoursMax,
        'sports': profile.sports,
        'devices': profile.devices,
        'trainingYears': profile.trainingYears,
        'missing': profile.missingFields,
      },
      'goal': state.goal?.toJson(),
      'coverage': {
        'trainingDays28d': cov.observedTrainingDays28d,
        'deviceRestDays28d': cov.deviceObservedRestDays28d,
        'confirmedRestDays28d': cov.confirmedRestDays28d,
        'unknownDays28d': cov.unknownDays28d,
        'imputedLoadDays28d': cov.imputedLoadDays28d,
        'unmeasuredTrainingDays28d': cov.unmeasuredTrainingDays28d,
        'measuredLoadDays28d': load.measuredLoadDays28d,
        'derivedRestDays28d': load.derivedRestDays28d,
        // Getrennt: nur Gemessenes vs. inklusive Schätzungen und Ableitungen.
        'loadCoverageMeasured28d': double.parse(
          load.measuredCoverageRatio28d.toStringAsFixed(3),
        ),
        'loadCoverageWithEstimates28d': double.parse(
          load.dataCoverageRatio28d.toStringAsFixed(3),
        ),
        'hrCoverage': double.parse(cov.hrCoverage.toStringAsFixed(3)),
      },
      'capacity': {
        for (final c in capacity.components.values) c.key: _component(c),
      },
      'technique': state.technique.toJson(),
      'limiters': [for (final l in limiters) _limiter(l)],
      'diagnostics': [
        for (final n in canonical.needs.informationNeeds)
          {
            'id': n.id,
            'type': n.type.key,
            'label': n.type.label,
            'priority': n.priority.label,
            'reasons': n.reasons,
          },
      ],
      'needs': [
        for (final n in canonical.needs.developmentNeeds)
          {
            'type': n.type.key,
            'label': n.type.label,
            'priority': n.priority.label,
            'confidence': n.confidence.name,
            'reasons': n.reasons,
          },
      ],
      'readiness': readiness.toJson(),
      'response': today.responseProfile(athleteId, now: moment).toJson(),
      'adaptation': today.adaptationProfile(athleteId, now: moment).toJson(),
      'volume': {
        'chronicWeeklyMinutes': vol.chronicWeeklyMinutes,
        if (vol.capMinutes != null) 'capMinutes': vol.capMinutes,
        'historyKnown': vol.historyKnown,
        if (vol.budgetMinutes != null) 'budgetMinutes': vol.budgetMinutes,
        'plannedNext7Minutes': [
          for (final d in week.take(7)) d.minutes,
        ].fold<int>(0, (a, b) => a + b),
        'rule':
            'Höchstens ${CanonicalTodayService.progressionFactor.toString().replaceAll('.', ',')} × Wochenschnitt der letzten 28 Tage, '
            'gedeckelt durch das Wochenbudget (Vorsichtsheuristik, M03)',
      },
      'forecast': forecast.toJson(),
      'decision': decision,
      'plan': plan,
    };
    final signature = sha256
        .convert(utf8.encode(jsonEncode(inputs)))
        .toString()
        .substring(0, 24);
    final document = {
      'modelVersion': athleteModelVersion,
      'asOf': moment.toUtc().toIso8601String(),
      ...inputs,
    };
    final snapshot = AthleteModelSnapshot(
      athleteId: athleteId,
      asOf: moment.toUtc(),
      document: document,
      signature: signature,
    );
    if (persist) _save(snapshot, inputs['day'] as String);
    return snapshot;
  }

  /// Letzter gespeicherter Stand vor [before] (für den Vorher/Nachher-Vergleich).
  AthleteModelSnapshot? latestBefore(String athleteId, DateTime before) {
    final rows = database.raw.select(
      '''SELECT document, input_signature, created_at_utc_us
           FROM athlete_model_snapshot
          WHERE athlete_id = ? AND created_at_utc_us < ?
          ORDER BY created_at_utc_us DESC LIMIT 1''',
      [athleteId, before.toUtc().microsecondsSinceEpoch],
    );
    if (rows.isEmpty) return null;
    return _fromRow(athleteId, rows.first);
  }

  List<AthleteModelSnapshot> history(String athleteId) => [
    for (final r in database.raw.select(
      '''SELECT document, input_signature, created_at_utc_us
           FROM athlete_model_snapshot WHERE athlete_id = ?
          ORDER BY created_at_utc_us''',
      [athleteId],
    ))
      _fromRow(athleteId, r),
  ];

  AthleteModelSnapshot _fromRow(String athleteId, Map<String, Object?> r) =>
      AthleteModelSnapshot(
        athleteId: athleteId,
        asOf: DateTime.fromMicrosecondsSinceEpoch(
          r['created_at_utc_us'] as int,
          isUtc: true,
        ),
        document: (jsonDecode(r['document'] as String) as Map)
            .cast<String, dynamic>(),
        signature: r['input_signature'] as String,
      );

  void _save(AthleteModelSnapshot s, String day) {
    database.raw.execute(
      '''INSERT OR IGNORE INTO athlete_model_snapshot(
           id, athlete_id, day, model_version, input_signature, document,
           created_at_utc_us)
         VALUES (?, ?, ?, ?, ?, ?, ?)''',
      [
        '${s.athleteId}:$day:${s.signature}',
        s.athleteId,
        day,
        athleteModelVersion,
        s.signature,
        jsonEncode(s.document),
        s.asOf.microsecondsSinceEpoch,
      ],
    );
  }

  ForecastAssessment _forecast(
    String athleteId,
    DateTime moment,
    AthleteCapacityState capacity,
    int? targetSeconds,
  ) {
    if (capacity.goalDiscipline == null) {
      return const ForecastAssessment(
        level: ForecastEvidenceLevel.notComputable,
        reasons: ['Kein Ski-Wettkampfziel hinterlegt'],
      );
    }
    final local = moment.toLocal();
    final snapshot = RaceForecastRepository(database).latestBefore(
      athleteId,
      CalendarDay(local.year, local.month, local.day).addDays(1),
    );
    if (snapshot == null) {
      return ForecastAssessment(
        level: ForecastEvidenceLevel.notComputable,
        reasons: const [
          'Keine rennähnliche Bezugsleistung (lange Ski-Einheit mit Zeit und Distanz) vorhanden',
        ],
        targetSeconds: targetSeconds,
      );
    }
    final reasons = <String>[];
    if (snapshot.status == ForecastStatus.stale) {
      reasons.add('Bezugsleistung ${snapshot.basisAgeDays} Tage alt');
    }
    for (final key in const [
      'skiThreshold',
      'durability',
      'technique',
      'longEndurance',
    ]) {
      final c = capacity[key];
      if (c == null || !c.isKnown) {
        reasons.add(
          '${c?.label ?? key} unbekannt – nicht in der Zahl enthalten',
        );
      }
    }
    final vo2 = capacity['vo2max'];
    if (vo2 != null && vo2.kind == CapacityKind.estimated) {
      reasons.add(
        'Formfaktor beruht auf Geräte-VO₂max (Schätzung, keine Messung)',
      );
    }
    return ForecastAssessment(
      level: reasons.isEmpty
          ? ForecastEvidenceLevel.supported
          : ForecastEvidenceLevel.limited,
      reasons: reasons,
      snapshot: snapshot,
      targetSeconds: targetSeconds,
    );
  }

  ReadinessAssessment _readiness(
    CanonicalToday canonical,
    AthleteCapacityState capacity,
  ) {
    final signals = <String>[];
    var concerns = 0;
    final ratio = capacity['acuteChronicRatio'];
    if (ratio != null && ratio.isKnown) {
      signals.add('Akut/chronisch ${ratio.value!.toStringAsFixed(2)}');
      if (ratio.value! > 1.5) concerns++;
    } else {
      signals.add(
        'Akut/chronisch unbekannt (${ratio?.reason ?? 'keine Daten'})',
      );
    }
    final subj = canonical.state.subjectiveReadiness;
    if (subj.hasData) {
      if (subj.perceivedRecovery != null) {
        signals.add(
          'Erholung ${subj.perceivedRecovery!.toStringAsFixed(0)}/10',
        );
        if (subj.perceivedRecovery! <= 4) concerns++;
      }
      if (subj.muscleSoreness != null && subj.muscleSoreness! >= 7) {
        signals.add(
          'Muskelkater ${subj.muscleSoreness!.toStringAsFixed(0)}/10',
        );
        concerns++;
      }
    } else {
      signals.add('Kein Check-in heute');
    }
    final objective = canonical.objectiveRecovery;
    if (objective != null) {
      for (final s in objective.signals) {
        signals.add('${s.summary} [${s.level.name}]');
      }
    }
    final label = concerns >= 2
        ? 'eingeschränkt'
        : (concerns == 1 ? 'beobachten' : 'keine Warnsignale');
    return ReadinessAssessment(signals: signals, label: label);
  }

  Map<String, dynamic> _decision(
    DailyCoachingDecision d,
    TechniqueProfile technique,
    AthleteCapacityState capacity,
  ) {
    final p = d.prescribedWorkout;
    final discipline = capacity.goalDiscipline;
    final weak = discipline == null
        ? const <TechniqueWeakness>[]
        : technique.weaknessesFor(discipline);
    final trainable = p == null
        ? const <TechniqueWeakness>[]
        : weak.where((w) => _trainableOn(w.state.skill, p.modality)).toList();
    final cues = [
      for (final w in trainable.take(2))
        if (techniqueCues[w.state.skill] case final c?)
          {
            'skill': w.state.skill.label,
            'focus': c.focus,
            'drill': c.drill,
            'basis': '${w.state.rating}/5 (${w.state.source!.label})',
          },
    ];
    final deferred = [
      if (p != null && d.primaryNeed?.type == TrainingNeedType.technique)
        for (final w in weak)
          if (!_trainableOn(w.state.skill, p.modality))
            '${w.state.skill.label} ist mit ${p.modality.label} nicht '
                'trainierbar; Übung bei der nächsten Einheit auf Schnee oder Rollski',
    ];
    return {
      'action': d.actionType.name,
      if (p != null) ...{
        'title': p.title,
        'modality': p.modality.label,
        'minutes': p.totalDurationMinutes,
        'structure': p.structureDescription,
        'intensity': p.workIntensity.displayInstruction,
        if (p.workIntensity.minHrBpm != null)
          'hrBpm': [p.workIntensity.minHrBpm, p.workIntensity.maxHrBpm],
        if (p.workIntensity.minPowerWatt != null)
          'powerWatt': [
            p.workIntensity.minPowerWatt!.round(),
            p.workIntensity.maxPowerWatt?.round(),
          ],
        'intensitySource':
            p.workIntensity.evidenceSource ??
            (p.workIntensity.isDiagnosticGrounded
                ? 'Diagnostik'
                : 'RPE/Sprechtest (keine persönliche Diagnostik in dieser Sportart)'),
      },
      if (d.primaryNeed != null) 'need': d.primaryNeed!.type.label,
      'reason': d.coachingReason,
      'trace': d.backwardTrace,
      'dataLimitations': d.dataLimitations,
      'techniqueCues': cues,
      if (deferred.isNotEmpty) 'techniqueDeferred': deferred,
    };
  }

  /// Welche Technik sich in welcher Modalität üben lässt.
  static bool _trainableOn(TechniqueSkill skill, XcModality modality) {
    if (modality == XcModality.ercolinaDoublePoling) {
      return skill == TechniqueSkill.polePlant ||
          skill == TechniqueSkill.classicDoublePoling;
    }
    final skating =
        modality == XcModality.skiSkating ||
        modality == XcModality.rollerSkiSkating;
    final classic =
        modality == XcModality.skiClassic ||
        modality == XcModality.rollerSkiClassic;
    return switch (skill.discipline) {
      TechniqueDiscipline.skating => skating,
      TechniqueDiscipline.classic => classic,
      TechniqueDiscipline.general => skating || classic,
    };
  }

  Map<String, dynamic> _decisionForDay(
    CoachDay day,
    TechniqueProfile technique,
    AthleteCapacityState capacity,
  ) {
    final d = day.decision;
    if (d != null) return _decision(d, technique, capacity);
    return {
      'action': 'planned',
      'title': day.title,
      'minutes': day.minutes,
      'reason': day.note ?? day.title,
      'techniqueCues': const <Map<String, dynamic>>[],
    };
  }

  Map<String, dynamic> _planDay(CoachDay d) {
    final p = d.prescription;
    return {
      'day': d.day.key,
      'title': d.title,
      'minutes': d.minutes,
      if (p != null) 'modality': p.modality.label,
      if (p != null) 'intensity': p.workIntensity.displayInstruction,
      if (d.decision?.primaryNeed != null)
        'need': d.decision!.primaryNeed!.type.label,
      if (d.note != null) 'note': d.note,
    };
  }

  static Map<String, dynamic> _component(CapacityComponent c) => {
    'label': c.label,
    'kind': c.kind.name,
    if (c.value != null) 'value': double.parse(c.value!.toStringAsFixed(3)),
    if (c.unit != null) 'unit': c.unit,
    if (c.measuredAt != null) 'measuredAt': c.measuredAt!.toIso8601String(),
    if (c.source != null) 'source': c.source,
    if (c.reason != null) 'reason': c.reason,
  };

  static Map<String, dynamic> _limiter(CapacityLimiter l) => {
    'key': l.key,
    'label': l.label,
    'confidence': l.confidence.label,
    'dataGap': l.isDataGap,
    'reason': l.reason,
  };
}

/// Was sich zwischen zwei Modellständen verändert hat und warum.
List<String> describeModelChanges(
  AthleteModelSnapshot? before,
  AthleteModelSnapshot after,
) {
  if (before == null) return const ['Erster gespeicherter Modellstand'];
  final out = <String>[];
  final a = before.document;
  final b = after.document;

  final covA = (a['coverage'] as Map).cast<String, dynamic>();
  final covB = (b['coverage'] as Map).cast<String, dynamic>();
  for (final key in covB.keys) {
    if (covA[key] != covB[key]) {
      out.add('Datenabdeckung $key: ${covA[key]} → ${covB[key]}');
    }
  }

  final capA = before.capacity;
  final capB = after.capacity;
  for (final key in capB.keys) {
    final x = (capA[key] as Map?)?.cast<String, dynamic>();
    final y = (capB[key] as Map).cast<String, dynamic>();
    if (x == null) {
      out.add('${y['label']}: neu (${y['kind']})');
      continue;
    }
    if (x['kind'] != y['kind'] || x['value'] != y['value']) {
      out.add('${y['label']}: ${_fmt(x)} → ${_fmt(y)}');
    }
  }

  final limA = {for (final l in before.limiters) l['key']: l};
  final limB = {for (final l in after.limiters) l['key']: l};
  for (final k in limB.keys) {
    final y = limB[k]!;
    final x = limA[k];
    if (x == null) {
      out.add(
        'Limiter neu: ${y['label']} (${y['confidence']}) – ${y['reason']}',
      );
    } else if (x['confidence'] != y['confidence'] ||
        x['dataGap'] != y['dataGap']) {
      String level(Map<String, dynamic> l) =>
          l['dataGap'] == true ? 'Datenlücke' : '${l['confidence']}';
      out.add(
        'Limiter ${y['label']}: ${level(x)} → ${level(y)} – ${y['reason']}',
      );
    }
  }
  for (final k in limA.keys) {
    if (!limB.containsKey(k)) out.add('Limiter entfällt: ${limA[k]!['label']}');
  }

  final fA = before.forecast;
  final fB = after.forecast;
  if (fA['centralSeconds'] != fB['centralSeconds'] ||
      fA['level'] != fB['level']) {
    out.add(
      'Prognose: ${fA['centralSeconds'] ?? '–'} s (${fA['label']}) → '
      '${fB['centralSeconds'] ?? '–'} s (${fB['label']})',
    );
  } else {
    out.add(
      'Prognose unverändert (${fB['label']}): keine neue Bezugsleistung '
      'und unveränderter Formfaktor',
    );
  }

  final dA = before.decision;
  final dB = after.decision;
  String label(Map<String, dynamic> d) =>
      '${d['title'] ?? d['action']} (für ${d['forDay']})';
  if (dA['title'] != dB['title'] ||
      dA['action'] != dB['action'] ||
      dA['forDay'] != dB['forDay']) {
    out.add('Empfehlung: ${label(dA)} → ${label(dB)}');
  } else {
    out.add('Empfehlung unverändert: ${label(dB)}');
  }
  if ((dB['doneTodayMinutes'] as int? ?? 0) >
      (dA['doneTodayMinutes'] as int? ?? 0)) {
    out.add('Heute erledigt: ${dB['doneTodayMinutes']} min Training');
  }
  return out;
}

String _fmt(Map<String, dynamic> c) {
  final v = c['value'];
  if (v == null) return c['kind'] as String;
  final n = v is num ? v.toStringAsFixed(2) : '$v';
  return '$n ${c['unit'] ?? ''} (${c['kind']})'.trim();
}
