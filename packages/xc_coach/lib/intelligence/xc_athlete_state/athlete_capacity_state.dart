/// Gemeinsamer Kapazitätszustand (AthleteCapacityState).
///
/// Verdichtet den [XCAthleteState] zu einzelnen, nachprüfbaren Zustandsgrößen.
/// Jede Größe kennt ihre Art (gemessen, geschätzt, abgeleitet oder unbekannt),
/// ihr Messdatum, ihre Aktualität und ihre Unsicherheit.
///
/// Leitplanken:
/// - Geräteschätzungen (z. B. Garmin-VO₂max) gelten NIE als Labormessung.
/// - Fehlende Werte bleiben [CapacityKind.unknown]; es gibt keine Füllwerte.
/// - Akute/chronische Belastung wird als Verhältnis bewertet, nicht als absoluter
///   Saldo, und nur bei ausreichender Datenabdeckung.
library;

import '../../domain/xc_modality.dart';
import '../load/ewma_load_tracker.dart';
import '../technique/technique_model.dart';
import 'double_poling_state.dart';
import 'evidence_model.dart';
import 'training_load_state.dart';
import 'xc_athlete_state.dart';

enum LimiterConfidence {
  low('niedrig'),
  moderate('mittel'),
  high('hoch');

  const LimiterConfidence(this.label);
  final String label;
}

class CapacityLimiter {
  const CapacityLimiter({
    required this.key,
    required this.label,
    required this.confidence,
    required this.reason,
  }) : isDataGap = false;

  const CapacityLimiter.dataGap({
    required this.key,
    required this.label,
    required this.reason,
  }) : confidence = LimiterConfidence.low,
       isDataGap = true;

  final String key;
  final String label;
  final LimiterConfidence confidence;
  final String reason;

  /// true = fehlende Datenbasis, kein nachgewiesener Limiter.
  final bool isDataGap;
}

enum CapacityKind {
  /// Direkt gemessen (z. B. Labordiagnostik mit Laktat-/Gasmessung).
  measured('gemessen'),

  /// Vom Gerät oder einem Modell geschätzt; keine Labormessung.
  estimated('geschätzt'),

  /// Aus protokollierten Trainingsdaten berechnet (z. B. EWMA-Verhältnis).
  derived('abgeleitet'),

  /// Nicht bestimmbar: keine ausreichende Datenbasis.
  unknown('unbekannt');

  const CapacityKind(this.label);
  final String label;
}

class CapacityComponent {
  const CapacityComponent({
    required this.key,
    required this.label,
    required this.kind,
    this.value,
    this.unit,
    this.measuredAt,
    this.freshness,
    this.source,
    this.reason,
  });

  /// Stabiler Schlüssel, z. B. `vo2max`, `lt2`, `acuteChronicRatio`.
  final String key;
  final String label;
  final CapacityKind kind;
  final double? value;
  final String? unit;
  final DateTime? measuredAt;
  final FreshnessLevel? freshness;
  final String? source;

  /// Begründung, warum die Größe so bewertet ist (bei unbekannt/abgeleitet).
  final String? reason;

  bool get isKnown => kind != CapacityKind.unknown && value != null;

  Map<String, dynamic> toJson() => {
    'key': key,
    'label': label,
    'kind': kind.name,
    if (value != null) 'value': value,
    if (unit != null) 'unit': unit,
    if (measuredAt != null) 'measuredAt': measuredAt!.toIso8601String(),
    if (freshness != null) 'freshness': freshness!.key,
    if (source != null) 'source': source,
    if (reason != null) 'reason': reason,
  };
}

/// Geräte-VO₂max-Beobachtung (Garmin). Wird als Schätzung behandelt.
class DeviceVo2Observation {
  const DeviceVo2Observation({
    required this.date,
    required this.value,
    required this.source,
  });

  final DateTime date;
  final double value;
  final String source;
}

class AthleteCapacityState {
  const AthleteCapacityState({
    required this.asOf,
    required this.components,
    required this.coverageRatio28d,
    this.technique = const TechniqueProfile(),
    this.goalDiscipline,
    this.goalDurationSeconds,
  });

  final TechniqueProfile technique;

  /// Disziplin des Hauptziels; ohne Ziel `null` (keine Zielbewertung).
  final TechniqueDiscipline? goalDiscipline;
  final int? goalDurationSeconds;

  final DateTime asOf;
  final Map<String, CapacityComponent> components;

  /// Anteil der Trainingstage mit Daten in den letzten 28 Tagen (0..1).
  final double coverageRatio28d;

  CapacityComponent? operator [](String key) => components[key];

  /// Mindestabdeckung, unter der keine Belastungsaussage gemacht wird.
  static const double minCoverageForLoad = 0.8;

  factory AthleteCapacityState.from(
    XCAthleteState state, {
    List<DeviceVo2Observation> deviceVo2 = const [],
  }) {
    final asOf = state.asOf;
    final components = <String, CapacityComponent>{};

    components['lt2'] = _fromEvidence(
      key: 'lt2',
      label: 'Schwelle (LT2)',
      evidence: state.threshold.diagnosticLt2Evidence,
      asOf: asOf,
      fallbackKind: CapacityKind.measured,
      unit: 'W',
    );
    if (!components['lt2']!.isKnown) {
      final refs =
          state.diagnostics.references.values
              .where((r) => r.lt2Ltp2Watt != null || r.lt2Ltp2Bpm != null)
              .toList()
            ..sort((a, b) => b.date.compareTo(a.date));
      if (refs.isNotEmpty) {
        final r = refs.first;
        components['lt2'] = CapacityComponent(
          key: 'lt2',
          label: 'Schwelle LT2 (${r.modality.label})',
          kind: CapacityKind.measured,
          value: r.lt2Ltp2Watt ?? r.lt2Ltp2Bpm,
          unit: r.lt2Ltp2Watt != null ? 'W' : 'bpm',
          measuredAt: r.date,
          freshness: evaluateFreshness(r.date, asOf: asOf),
          source: '${r.source} (${r.protocol})',
          reason:
              'Historische Kalibrierung in ${r.modality.label}; gilt nur dort '
              'und wird nicht auf Ski übertragen',
        );
      }
    }

    final labVo2 = state.highIntensity.diagnosticVo2maxEvidence;
    if (labVo2 != null) {
      components['vo2max'] = _fromEvidence(
        key: 'vo2max',
        label: 'VO₂max',
        evidence: labVo2,
        asOf: asOf,
        fallbackKind: CapacityKind.measured,
        unit: 'ml/kg/min',
      );
    } else if (deviceVo2.isNotEmpty) {
      final latest = ([
        ...deviceVo2,
      ]..sort((a, b) => b.date.compareTo(a.date))).first;
      components['vo2max'] = CapacityComponent(
        key: 'vo2max',
        label: 'VO₂max (Gerät)',
        kind: CapacityKind.estimated,
        value: latest.value,
        unit: 'ml/kg/min',
        measuredAt: latest.date,
        freshness: evaluateFreshness(latest.date, asOf: asOf),
        source: latest.source,
        reason: 'Geräteschätzung, kein Labortest',
      );
    } else {
      components['vo2max'] = const CapacityComponent(
        key: 'vo2max',
        label: 'VO₂max',
        kind: CapacityKind.unknown,
        reason: 'Weder Labortest noch Geräte-Schätzwert vorhanden',
      );
    }

    final coverage = state.trainingLoad.dataCoverageRatio28d;
    components['acuteChronicRatio'] = _acuteChronic(
      state.trainingLoad.latestBanisterState,
      coverage: coverage,
      asOf: asOf,
      load: state.trainingLoad,
    );

    final dp = state.doublePoling;
    components['ercolinaPower'] = _ercolinaPower(dp, asOf: asOf);
    components['ercolinaFatigue'] = _ercolinaFatigue(dp, asOf: asOf);

    final goal = state.goal;
    final discipline = goal == null ? null : disciplineOf(goal.modality);
    components['skiThreshold'] = _skiThreshold(state, discipline, asOf: asOf);
    components['longEndurance'] = _longEndurance(
      state,
      goal?.targetDurationSeconds,
    );
    components['durability'] = _durability(state);
    components['technique'] = _technique(state.technique, discipline);

    return AthleteCapacityState(
      asOf: asOf,
      components: components,
      coverageRatio28d: coverage,
      technique: state.technique,
      goalDiscipline: discipline,
      goalDurationSeconds: goal?.targetDurationSeconds,
    );
  }

  static TechniqueDiscipline? disciplineOf(XcModality modality) =>
      switch (modality) {
        XcModality.skiSkating ||
        XcModality.rollerSkiSkating => TechniqueDiscipline.skating,
        XcModality.skiClassic ||
        XcModality.rollerSkiClassic => TechniqueDiscipline.classic,
        _ => null,
      };

  /// Schwelle aus einer Diagnostik in der Zieldisziplin (Schnee oder Rollski).
  /// Tests anderer Sportarten werden nicht übertragen.
  static CapacityComponent _skiThreshold(
    XCAthleteState state,
    TechniqueDiscipline? discipline, {
    required DateTime asOf,
  }) {
    const label = 'Skispezifische Schwelle';
    final modalities = switch (discipline) {
      TechniqueDiscipline.skating => const [
        XcModality.skiSkating,
        XcModality.rollerSkiSkating,
      ],
      TechniqueDiscipline.classic => const [
        XcModality.skiClassic,
        XcModality.rollerSkiClassic,
      ],
      _ => const <XcModality>[],
    };
    if (modalities.isEmpty) {
      return const CapacityComponent(
        key: 'skiThreshold',
        label: label,
        kind: CapacityKind.unknown,
        reason: 'Kein Ski-Wettkampfziel hinterlegt',
      );
    }
    for (final m in modalities) {
      final ref = state.diagnostics.references[m];
      final watt = ref?.lt2Ltp2Watt;
      final bpm = ref?.lt2Ltp2Bpm;
      if (ref == null || (watt == null && bpm == null)) continue;
      return CapacityComponent(
        key: 'skiThreshold',
        label: label,
        kind: CapacityKind.measured,
        value: watt ?? bpm,
        unit: watt != null ? 'W' : 'bpm',
        measuredAt: ref.date,
        freshness: evaluateFreshness(ref.date, asOf: asOf),
        source: '${ref.source} (${ref.protocol})',
      );
    }
    final other = state.diagnostics.references.keys
        .where((m) => !modalities.contains(m))
        .map((m) => m.label)
        .toList();
    return CapacityComponent(
      key: 'skiThreshold',
      label: label,
      kind: CapacityKind.unknown,
      reason: other.isEmpty
          ? 'Keine Schwellenmessung in der Zieldisziplin'
          : 'Keine Schwellenmessung in der Zieldisziplin; '
                '${other.join(', ')}-Test wird nicht übertragen',
    );
  }

  /// Längste Ausdauereinheit der letzten 90 Tage im Verhältnis zur Zielzeit.
  /// Beschreibt die belegte Belastungsdauer, keine Leistungsfähigkeit.
  static CapacityComponent _longEndurance(
    XCAthleteState state,
    int? goalSeconds,
  ) {
    const label = 'Belegte Langzeitbelastung (90 Tage)';
    var longest = 0;
    XcModality? at;
    for (final e in state.skiExposure.byModality.entries) {
      if (e.key == XcModality.ercolinaDoublePoling) continue;
      if (e.value.longestMinutes90d > longest) {
        longest = e.value.longestMinutes90d;
        at = e.key;
      }
    }
    if (longest == 0) {
      return const CapacityComponent(
        key: 'longEndurance',
        label: label,
        kind: CapacityKind.unknown,
        reason: 'Keine Ausdauereinheit in den letzten 90 Tagen erfasst',
      );
    }
    final goalMin = goalSeconds == null ? null : goalSeconds / 60.0;
    return CapacityComponent(
      key: 'longEndurance',
      label: label,
      kind: CapacityKind.derived,
      value: longest.toDouble(),
      unit: 'min',
      source: 'Längste Einheit ${at?.label ?? ''}',
      reason: goalMin == null
          ? null
          : '${(longest / goalMin * 100).round()} % der Zielzeit',
    );
  }

  static CapacityComponent _durability(XCAthleteState state) {
    const label = 'Ermüdungsresistenz (HF-Entkopplung)';
    final obs = state.durability.decouplingObservations
        .where((o) => o.value != null && o.durationSeconds >= 5400)
        .toList();
    if (obs.isEmpty) {
      return const CapacityComponent(
        key: 'durability',
        label: label,
        kind: CapacityKind.unknown,
        reason: 'Keine Entkopplungsmessung aus Einheiten ≥ 90 min',
      );
    }
    final values = obs.map((o) => o.value!).toList()..sort();
    final median = values[values.length ~/ 2];
    return CapacityComponent(
      key: 'durability',
      label: label,
      kind: CapacityKind.derived,
      value: median,
      unit: '% Drift',
      source: '${obs.length} Einheiten ≥ 90 min',
    );
  }

  static CapacityComponent _technique(
    TechniqueProfile profile,
    TechniqueDiscipline? discipline,
  ) {
    const label = 'Technik (Zieldisziplin)';
    if (discipline == null) {
      return const CapacityComponent(
        key: 'technique',
        label: label,
        kind: CapacityKind.unknown,
        reason: 'Kein Ski-Wettkampfziel hinterlegt',
      );
    }
    final relevant = profile.relevantStates(discipline);
    final known = relevant.where((s) => s.isKnown).toList();
    if (known.isEmpty) {
      return const CapacityComponent(
        key: 'technique',
        label: label,
        kind: CapacityKind.unknown,
        reason: 'Keine Technikbewertung vorhanden',
      );
    }
    final lowest = known.reduce((a, b) => a.rating! <= b.rating! ? a : b);
    final strongest = known
        .map((s) => s.source!.strength)
        .reduce((a, b) => a > b ? a : b);
    return CapacityComponent(
      key: 'technique',
      label: label,
      kind: strongest >= 3 ? CapacityKind.measured : CapacityKind.estimated,
      value: lowest.rating!.toDouble(),
      unit: '/5 (schwächste)',
      measuredAt: lowest.assessedAt,
      source: lowest.source!.label,
      reason:
          '${known.length} von ${relevant.length} relevanten Fertigkeiten '
          'bewertet; schwächste: ${lowest.skill.label}',
    );
  }

  static CapacityComponent _ercolinaPower(
    DoublePolingState dp, {
    required DateTime asOf,
  }) {
    const label = 'Ercolina-Arbeitsleistung (Oberkörper)';
    final v = dp.workPhaseAveragePowerWatt ?? dp.recentSessionAveragePowerWatt;
    if (v == null) {
      return const CapacityComponent(
        key: 'ercolinaPower',
        label: label,
        kind: CapacityKind.unknown,
        reason: 'Keine Ercolina-Doppelstock-Leistung erfasst',
      );
    }
    final calibrated = dp.hasValidCalibration;
    return CapacityComponent(
      key: 'ercolinaPower',
      label: label,
      kind: calibrated ? CapacityKind.derived : CapacityKind.estimated,
      value: v,
      unit: 'W',
      measuredAt: dp.lastSessionAt,
      freshness: dp.lastSessionAt == null
          ? null
          : evaluateFreshness(dp.lastSessionAt!, asOf: asOf),
      source: 'Ercolina-Doppelstock-Sessions',
      reason: calibrated
          ? null
          : 'Ercolina-Kalibrierung unter 0,85 (${dp.calibrationConfidence?.toStringAsFixed(2) ?? 'fehlt'})',
    );
  }

  static CapacityComponent _ercolinaFatigue(
    DoublePolingState dp, {
    required DateTime asOf,
  }) {
    const label = 'Leistungserhalt Ercolina (Ermüdungsresistenz)';
    final d = dp.powerDegradationPercent;
    if (d == null) {
      return const CapacityComponent(
        key: 'ercolinaFatigue',
        label: label,
        kind: CapacityKind.unknown,
        reason:
            'Kein Leistungsabfall innerhalb der Doppelstock-Serien gemessen',
      );
    }
    return CapacityComponent(
      key: 'ercolinaFatigue',
      label: label,
      kind: dp.hasValidCalibration
          ? CapacityKind.derived
          : CapacityKind.estimated,
      value: d,
      unit: '% Abfall',
      measuredAt: dp.lastSessionAt,
      freshness: dp.lastSessionAt == null
          ? null
          : evaluateFreshness(dp.lastSessionAt!, asOf: asOf),
      source: 'Ercolina-Doppelstock-Sessions',
    );
  }

  /// Limiter-Kandidaten für das Ziel des Athleten.
  ///
  /// Nur Komponenten mit gemessener, abgeleiteter oder eingeschätzter Evidenz
  /// werden benannt; die Sicherheit folgt der Evidenzart. Fehlende Größen
  /// erscheinen als [CapacityLimiter.dataGap], nicht als Befund.
  List<CapacityLimiter> limiters() {
    final out = <CapacityLimiter>[];

    final skiThr = components['skiThreshold'];
    if (goalDiscipline != null && (skiThr == null || !skiThr.isKnown)) {
      out.add(
        CapacityLimiter.dataGap(
          key: 'skiThreshold',
          label: 'Skispezifische Schwelle',
          reason: skiThr?.reason ?? 'Nicht gemessen',
        ),
      );
    }

    final discipline = goalDiscipline;
    if (discipline != null) {
      final weak = technique.weaknessesFor(discipline);
      if (weak.isNotEmpty) {
        final first = weak.first.state;
        final evidence = first.evidence;
        out.add(
          CapacityLimiter(
            key: 'technique',
            label: 'Technik: ${first.skill.label}',
            confidence: switch (evidence) {
              TechniqueEvidence.strong => LimiterConfidence.high,
              TechniqueEvidence.moderate => LimiterConfidence.moderate,
              _ => LimiterConfidence.low,
            },
            reason:
                'Bewertung ${first.rating}/5 (${first.source!.label}); '
                '${weak.length} relevante Fertigkeit(en) ≤ '
                '${TechniqueProfile.weakRating}/5',
          ),
        );
      } else if (technique
          .relevantStates(discipline)
          .every((s) => !s.isKnown)) {
        out.add(
          const CapacityLimiter.dataGap(
            key: 'technique',
            label: 'Technik',
            reason: 'Keine Technikbewertung vorhanden',
          ),
        );
      }
    }

    final long = components['longEndurance'];
    final goalSec = goalDurationSeconds;
    if (goalSec != null && long != null && long.isKnown) {
      final share = long.value! / (goalSec / 60.0);
      if (share < 0.75) {
        out.add(
          CapacityLimiter(
            key: 'longEndurance',
            label: 'Langzeitausdauer (belegte Dauer)',
            confidence: LimiterConfidence.low,
            reason:
                'Längste Einheit in 90 Tagen ${long.value!.round()} min = '
                '${(share * 100).round()} % der Zielzeit '
                '(Heuristik: unter 75 % gilt als Lücke)',
          ),
        );
      }
    } else if (goalSec != null && (long == null || !long.isKnown)) {
      out.add(
        const CapacityLimiter.dataGap(
          key: 'longEndurance',
          label: 'Langzeitausdauer',
          reason: 'Keine Ausdauereinheiten in den letzten 90 Tagen',
        ),
      );
    }

    final dur = components['durability'];
    if (dur != null && dur.isKnown && dur.value! > 5) {
      out.add(
        CapacityLimiter(
          key: 'durability',
          label: 'Ermüdungsresistenz',
          confidence: LimiterConfidence.low,
          reason:
              'Median-HF-Entkopplung ${dur.value!.toStringAsFixed(1)} % in '
              'langen Einheiten (Heuristik: über 5 % auffällig)',
        ),
      );
    }

    final fatigue = components['ercolinaFatigue'];
    if (fatigue != null && fatigue.isKnown) {
      final d = fatigue.value!;
      if (d >= 10) {
        out.add(
          CapacityLimiter(
            key: 'upperBodyEndurance',
            label: 'Kraftausdauer Oberkörper',
            confidence: fatigue.kind == CapacityKind.derived
                ? LimiterConfidence.moderate
                : LimiterConfidence.low,
            reason:
                'Leistungsabfall ${d.toStringAsFixed(1)} % in Ercolina-Serien '
                '(Heuristik: ab 10 % als auffällig)',
          ),
        );
      }
    }

    final ratio = components['acuteChronicRatio'];
    if (ratio != null && ratio.isKnown && ratio.value! > 1.5) {
      out.add(
        CapacityLimiter(
          key: 'acuteFatigue',
          label: 'Akute Ermüdung',
          confidence: LimiterConfidence.low,
          reason:
              'Akut/chronisch ${ratio.value!.toStringAsFixed(2)} '
              '(Heuristik: über 1,5 als erhöht)',
        ),
      );
    }

    final vo2 = components['vo2max'];
    if (vo2 == null || !vo2.isKnown || vo2.kind != CapacityKind.measured) {
      out.add(
        const CapacityLimiter.dataGap(
          key: 'aerobicCapacity',
          label: 'Aerobe Kapazität (VO₂max)',
          reason:
              'Keine Labormessung; Geräteschätzung trägt keinen Limiter-Befund',
        ),
      );
    }

    return out;
  }

  static CapacityComponent _fromEvidence<T>({
    required String key,
    required String label,
    required Evidence<T>? evidence,
    required DateTime asOf,
    required CapacityKind fallbackKind,
    required String unit,
  }) {
    if (evidence == null) {
      return CapacityComponent(
        key: key,
        label: label,
        kind: CapacityKind.unknown,
        reason: 'Keine Diagnostik vorhanden',
      );
    }
    final v = evidence.value;
    return CapacityComponent(
      key: key,
      label: label,
      kind: fallbackKind,
      value: v is num ? v.toDouble() : null,
      unit: unit,
      measuredAt: evidence.measuredAt,
      freshness: evaluateFreshness(evidence.measuredAt, asOf: asOf),
      source: evidence.source,
    );
  }

  static CapacityComponent _acuteChronic(
    EwmaDailyState? b, {
    required double coverage,
    required DateTime asOf,
    TrainingLoadState? load,
  }) {
    const label = 'Akute/chronische Belastung (Verhältnis)';
    if (b == null) {
      return const CapacityComponent(
        key: 'acuteChronicRatio',
        label: label,
        kind: CapacityKind.unknown,
        reason: 'Keine Belastungszeitreihe',
      );
    }
    if (coverage < minCoverageForLoad) {
      return CapacityComponent(
        key: 'acuteChronicRatio',
        label: label,
        kind: CapacityKind.unknown,
        measuredAt: b.date,
        reason:
            'Datenabdeckung ${(coverage * 100).round()} % unter '
            '${(minCoverageForLoad * 100).round()} %',
      );
    }
    if (b.chronicLoad <= 0) {
      return CapacityComponent(
        key: 'acuteChronicRatio',
        label: label,
        kind: CapacityKind.unknown,
        measuredAt: b.date,
        reason: 'Chronische Last ist null',
      );
    }
    final estimated = load?.imputedTrimpDays28d ?? 0;
    final derivedRest = load?.derivedRestDays28d ?? 0;
    return CapacityComponent(
      key: 'acuteChronicRatio',
      label: label,
      // Enthält die Basis Schätzungen, ist auch das Verhältnis geschätzt.
      kind: estimated > 0 ? CapacityKind.estimated : CapacityKind.derived,
      reason: load == null
          ? null
          : 'Basis 28 Tage: ${load.measuredLoadDays28d} Trainingstage gemessen, '
                '$estimated geschätzt (persönliches TRIMP/min), '
                '$derivedRest trainingsfrei laut Uhr; gemessene Abdeckung '
                '${(load.measuredCoverageRatio28d * 100).round()} %, '
                'mit Schätzungen ${(coverage * 100).round()} %',
      value: b.acuteLoad / b.chronicLoad,
      unit: 'Verhältnis',
      measuredAt: b.date,
      freshness: evaluateFreshness(b.date, asOf: asOf),
      source: 'Banister-TRIMP EWMA aus Trainingsprotokoll',
    );
  }
}
