import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'xc_design.dart';
import 'package:xc_coach/app/canonical_today.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/intelligence/workout_selection/objective_recovery.dart';
import 'package:xc_coach/intelligence/load/ewma_load_tracker.dart';
import 'package:xc_coach/intelligence/xc_athlete_state/diagnostics_state.dart';
import 'package:xc_coach/intelligence/xc_athlete_state/evidence_model.dart';
import 'package:xc_coach/intelligence/xc_athlete_state/subjective_readiness_state.dart';
import 'package:xc_coach/intelligence/xc_athlete_state/xc_athlete_state.dart';

Color get _ink => activePalette.ink;
Color get _muted => activePalette.muted;
Color get _border => activePalette.line;
Color get _green => activePalette.accent;
Color get _pale => activePalette.planned;
Color get _warn => activePalette.warn;

/// Cards that put every stored data family of an athlete on the overview.
/// Each card shows measured values with units and date, or names exactly
/// which input is missing. Nothing is estimated for visual completeness.
class DashboardInsights {
  const DashboardInsights({
    required this.state,
    required this.today,
    required this.checkIn,
    required this.week,
    required this.testCount,
    this.lastGarminPush,
    this.garminBody = const [],
    this.estimated = const {},
    this.onState,
    this.onAnalysis,
    this.onDiagnostics,
    this.onPlan,
    this.onCheckIn,
    this.onConnect,
  });

  final XCAthleteState state;
  final CalendarDay today;
  final SubjectiveReadinessState? checkIn;

  /// Der vom Coach täglich neu gerechnete Plan der nächsten sieben Tage.
  final List<CoachDay> week;
  final int testCount;
  final DateTime? lastGarminPush;

  /// Latest Garmin body readings, e.g. ('Ruhepuls', (value: '41 bpm', day)).
  final List<(String, ({String value, DateTime day}))> garminBody;

  /// Profile values estimated from own recordings ('max', 'rest').
  final Set<String> estimated;
  final VoidCallback? onState,
      onAnalysis,
      onDiagnostics,
      onPlan,
      onCheckIn,
      onConnect;

  static const panels = {
    'load': 'Belastung und Form',
    'intensity': 'Intensität und Trainingsreize',
    'sports': 'Sportarten und Techniken',
    'ercolina': 'Ercolina und Doppelstock',
    'diagnostics': 'Leistungsdiagnostik und Körperwerte',
    'records': 'Bestleistungen',
    'months': 'Monatsverlauf',
    'outlook': 'Nächste Einheiten',
    'checkin': 'Befinden und Check-in',
    'coverage': 'Datenstand',
  };

  Widget build(String panel) => switch (panel) {
    'load' => _load(),
    'intensity' => _intensity(),
    'sports' => _sports(),
    'ercolina' => _ercolina(),
    'diagnostics' => _diagnostics(),
    'records' => _records(),
    'months' => _months(),
    'outlook' => _outlook(),
    'checkin' => _checkIn(),
    _ => _coverage(),
  };

  Widget _load() {
    final load = state.trainingLoad;
    final series = [
      ('Banister-TRIMP', load.banisterTrimpSeries),
      ('Session-RPE', load.srpeSeries),
      ('Mechanische Arbeit', load.workKjSeries),
    ].where((s) => s.$2?.states.isNotEmpty == true).toList();
    final change = state.eliteAnalysis.volumeChange28dPercent;
    return InsightCard(
      key: const ValueKey('insight-load'),
      kicker: 'BELASTUNG',
      title: 'Belastung und Form',
      icon: Icons.show_chart,
      onOpen: onState,
      children: [
        if (series.isEmpty)
          const _Note(
            'Noch keine Lastreihe. TRIMP braucht Herzfrequenz mit HFmax und Ruhepuls, Session-RPE eine RPE-Angabe nach dem Training.',
          ),
        for (final (label, s) in series) _LoadSeries(label: label, series: s!),
        if (load.banisterTrimpSeries == null)
          const _Note(
            'Banister-TRIMP fehlt: individuelle HFmax und Ruhepuls im Profil eintragen.',
          ),
        if (load.srpeSeries == null)
          const _Note('Session-RPE fehlt: nach Einheiten RPE erfassen.'),
        if (change != null)
          _Row(
            'Umfang 28 Tage zu Vorperiode',
            '${change >= 0 ? '+' : ''}${_n(change, 0)} %',
          ),
        const _Note(
          'Akute und chronische Last sind beschreibend. Ein Unterschied ist kein Urteil über Müdigkeit oder Form.',
        ),
      ],
    );
  }

  Widget _intensity() {
    final a = state.aerobic,
        t = state.threshold,
        h = state.highIntensity,
        d = state.durability;
    final stimuli =
        state.stimulusHistory.entries.values
            .where((e) => e.frequency28d > 0 || e.lastObservedAt != null)
            .toList()
          ..sort((x, y) => y.frequency28d.compareTo(x.frequency28d));
    final hr = state.dataCoverage.hrCoverage;
    return InsightCard(
      key: const ValueKey('insight-intensity'),
      kicker: 'INTENSITÄT · 28 TAGE',
      title: 'Intensität und Reize',
      icon: Icons.speed,
      onOpen: onState,
      children: [
        _Row(
          'Grundlage laut Puls 7 Tage',
          _dur(a.lowIntensityDurationSeconds7d),
        ),
        _Row(
          'Grundlage laut Puls 28 Tage',
          _dur(a.lowIntensityDurationSeconds28d),
        ),
        _Row(
          'Grundlage laut Puls 90 Tage',
          _dur(a.lowIntensityDurationSeconds90d),
        ),
        _Row('Grundlageneinheiten', '${a.aerobicSessionCount28d}'),
        _Row('Schwelleneinheiten', '${t.thresholdSessionCount28d}'),
        if (t.observedThresholdPowerWatt != null)
          _Row(
            'Beobachtete Schwellenleistung',
            '${_n(t.observedThresholdPowerWatt!, 0)} W',
          ),
        if (t.observedThresholdHrBpm != null)
          _Row(
            'Beobachtete Schwellen-HF',
            '${_n(t.observedThresholdHrBpm!, 0)} bpm',
          ),
        _Row('Hochintensive Einheiten', '${h.hitSessionCount28d}'),
        _Row('Zeit in Zone 5', _dur(h.accumulatedZ5DurationSeconds28d)),
        if (h.intervalStructure != null)
          _Row('Intervallstruktur', h.intervalStructure!),
        if (h.rpeMean != null) _Row('Mittlere RPE', _n(h.rpeMean!, 1)),
        _Row(
          'Lange Einheiten ≥ 90 min',
          '${d.longSessionCount28d} · ${_n(d.longSessionExposureHours28d, 1)} h',
        ),
        if (a.hrResponseTrend != null) _Row('HF-Reaktion', a.hrResponseTrend!),
        if (stimuli.isNotEmpty) ...[
          const _Sub('Erfasste Trainingsreize'),
          for (final s in stimuli) ...[
            _Row(
              s.type.label,
              '${s.frequency28d}× · ${_n(s.accumulatedExposureMinutes28d, 0)} min',
            ),
            if (s.lastObservedAt != null)
              _Note('zuletzt ${_day(s.lastObservedAt!)}'),
          ],
        ],
        if (hr < .5)
          _Note(
            'Nur ${_n(hr * 100, 0)} % der Einheiten haben Herzfrequenz. Intensitätszonen bleiben dadurch unvollständig.',
            warn: true,
          ),
      ],
    );
  }

  Widget _sports() {
    final rows =
        state.skiExposure.byModality.values
            .where((e) => e.sessionCount90d > 0)
            .toList()
          ..sort(
            (a, b) => b.durationSeconds28d.compareTo(a.durationSeconds28d),
          );
    final most = rows.fold(1, (m, e) => math.max(m, e.durationSeconds28d));
    return InsightCard(
      key: const ValueKey('insight-sports'),
      kicker: 'SPORTARTEN',
      title: 'Sportarten und Techniken',
      icon: Icons.downhill_skiing,
      onOpen: onAnalysis,
      children: [
        if (rows.isEmpty)
          const _Note('In den letzten 90 Tagen ist keine Einheit erfasst.'),
        for (final e in rows) ...[
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    e.modality.label,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                Text(
                  e.daysSinceLastSession == null
                      ? ''
                      : e.daysSinceLastSession == 0
                      ? 'heute'
                      : 'vor ${e.daysSinceLastSession} T',
                  style: TextStyle(color: _muted, fontSize: 12),
                ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: e.durationSeconds28d / most,
              minHeight: 6,
              color: e.modality.isSkiing ? _green : _pale,
              backgroundColor: activePalette.surfaceMuted,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            '7 T ${_dur(e.durationSeconds7d)} · 28 T ${_dur(e.durationSeconds28d)} (${e.sessionCount28d}×) · 90 T ${_dur(e.durationSeconds90d)} (${e.sessionCount90d}×)'
            '${e.distanceMetres28d == null ? '' : ' · ${_n(e.distanceMetres28d! / 1000, 1)} km'}',
            style: TextStyle(color: _muted, fontSize: 12),
          ),
        ],
        if (state.skiExposure.totalNonSkiDurationSeconds28d > 0)
          _Row(
            'Nicht-Ski-Training 28 Tage',
            _dur(state.skiExposure.totalNonSkiDurationSeconds28d),
          ),
      ],
    );
  }

  Widget _ercolina() {
    final dp = state.doublePoling;
    final compare = state.performanceTrends.comparisons.reversed.take(3);
    final empty = dp.lastSessionAt == null;
    return InsightCard(
      key: const ValueKey('insight-ercolina'),
      kicker: 'ERCOLINA',
      title: 'Doppelstock-Ergometer',
      icon: Icons.fitness_center,
      onOpen: onAnalysis,
      children: [
        if (empty)
          const _Note('Noch keine Ercolina-Einheit aufgezeichnet.')
        else ...[
          _Row('Letzte Einheit', _day(dp.lastSessionAt!)),
          if (dp.recentSessionAveragePowerWatt != null)
            _Row('Ø Leistung', '${_n(dp.recentSessionAveragePowerWatt!, 0)} W'),
          if (dp.workPhaseAveragePowerWatt != null)
            _Row('Ø Arbeitsphase', '${_n(dp.workPhaseAveragePowerWatt!, 0)} W'),
          if (dp.peakPowerWatt != null)
            _Row('Spitze', '${_n(dp.peakPowerWatt!, 0)} W'),
          if (dp.recentStrokeRate != null)
            _Row('Zugfrequenz', '${_n(dp.recentStrokeRate!, 1)} /min'),
          if (dp.recentWorkPerStrokeJoule != null)
            _Row('Arbeit pro Zug', '${_n(dp.recentWorkPerStrokeJoule!, 0)} J'),
          if (dp.leftRightBalancePercent != null)
            _Row(
              'Links/Rechts-Symmetrie',
              '${_n(dp.leftRightBalancePercent!, 1)} %',
            ),
          if (dp.totalWorkKiloJoule28d != null)
            _Row('Arbeit 28 Tage', '${_n(dp.totalWorkKiloJoule28d!, 0)} kJ'),
          _Row('Einheiten 28 Tage', '${dp.recentSessionIds.length}'),
          if (!dp.hasValidCalibration)
            const _Note(
              'Kalibrierung nicht validiert. Wattwerte nur mit eigenen früheren Einheiten vergleichen.',
              warn: true,
            ),
          if (compare.isNotEmpty) ...[
            const _Sub('Vergleich gleicher Einheiten'),
            for (final c in compare) _Note(c.evidenceSummary),
          ],
        ],
      ],
    );
  }

  Widget _diagnostics() {
    final refs = state.diagnostics.references.values.toList()
      ..sort((a, b) => b.date.compareTo(a.date));
    final p = state.eliteAnalysis.physiology;
    return InsightCard(
      key: const ValueKey('insight-diagnostics'),
      kicker: 'DIAGNOSTIK',
      title: 'Leistungsdiagnostik',
      icon: Icons.water_drop_outlined,
      onOpen: onDiagnostics,
      openLabel: 'Diagnostik öffnen',
      children: [
        _Row('Gespeicherte Tests', '$testCount'),
        if (refs.isEmpty)
          const _Note('Kein ausgewerteter Stufentest vorhanden.'),
        for (final r in refs) ..._reference(r),
        const _Sub('Körperwerte'),
        _Row(
          'Körpergewicht',
          p.bodyMassKg == null ? 'fehlt' : '${_n(p.bodyMassKg!, 1)} kg',
        ),
        _Row(
          'Maximale Herzfrequenz',
          p.maxHeartRateBpm == null
              ? 'fehlt'
              : '${p.maxHeartRateBpm} bpm${estimated.contains('max') ? ' · geschätzt' : ''}',
        ),
        _Row(
          'Ruhepuls',
          p.restingHeartRateBpm == null
              ? 'fehlt'
              : '${p.restingHeartRateBpm} bpm${estimated.contains('rest') ? ' · geschätzt' : ''}',
        ),
        if (estimated.isNotEmpty)
          const _Note(
            'Geschätzt aus deinen eigenen Aufzeichnungen (HFmax: höchster Spitzenpuls, den mindestens drei Einheiten der letzten drei Jahre bestätigen; Ruhepuls: Median der Garmin-Nächte). Ein eingetragener Wert oder Labortest ersetzt die Schätzung.',
          ),
        for (final (label, reading) in garminBody)
          _Row('$label laut Garmin', '${reading.value} · ${_day(reading.day)}'),
        if (garminBody.isNotEmpty &&
            (p.restingHeartRateBpm == null || p.bodyMassKg == null))
          const _Note(
            'Garmin-Messwerte sind kein Profilwert. Erst im Profil eingetragene Werte nutzt der Coach für Herzfrequenz- und Lastmodelle.',
          ),
      ],
    );
  }

  List<Widget> _reference(DiagnosticReference r) {
    String threshold(double? bpm, double? watt, double? pace) => [
      if (watt != null) '${_n(watt, 0)} W',
      if (pace != null) _pace(pace),
      if (bpm != null) '${_n(bpm, 0)} bpm',
    ].join(' · ');
    final lt1 = threshold(r.lt1Ltp1Bpm, r.lt1Ltp1Watt, r.lt1Ltp1PaceSecPerKm);
    final lt2 = threshold(r.lt2Ltp2Bpm, r.lt2Ltp2Watt, r.lt2Ltp2PaceSecPerKm);
    return [
      Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Text(
          '${r.modality.label} · ${_day(r.date)}',
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      Text(
        [
          if (!const {'running', 'cycling'}.contains(r.protocol)) r.protocol,
          _freshness(r.freshness),
        ].join(' · '),
        style: TextStyle(
          color: r.freshness == FreshnessLevel.fresh ? _green : _warn,
          fontSize: 12,
        ),
      ),
      if (lt1.isNotEmpty) _Row('LT1 / LTP1', lt1),
      if (lt2.isNotEmpty) _Row('LT2 / LTP2', lt2),
      if (r.vo2maxMlPerKgMin != null)
        _Row('VO₂max', '${_n(r.vo2maxMlPerKgMin!, 1)} ml/kg/min'),
      if (r.maxHeartRateBpm != null)
        _Row('HFmax im Test', '${_n(r.maxHeartRateBpm!, 0)} bpm'),
    ];
  }

  Widget _records() {
    final bests = state.eliteAnalysis.personalBests;
    return InsightCard(
      key: const ValueKey('insight-records'),
      kicker: 'BESTLEISTUNGEN',
      title: 'Bestwerte im Archiv',
      icon: Icons.emoji_events_outlined,
      onOpen: onAnalysis,
      children: [
        if (bests.isEmpty)
          const _Note('Noch keine vergleichbaren Bestwerte vorhanden.'),
        for (final b in bests) ...[
          _Row(b.label, '${_n(b.value, b.value >= 100 ? 0 : 1)} ${b.unit}'),
          Text(
            '${b.modality.label} · ${_day(b.achievedAt)}',
            style: TextStyle(color: _muted, fontSize: 12),
          ),
          if (b.caveat != null) _Note(b.caveat!, warn: true),
        ],
      ],
    );
  }

  Widget _months() {
    final months = state.eliteAnalysis.months.reversed.take(12).toList()
      ..sort((a, b) => a.date.compareTo(b.date));
    final most = months.fold(0.01, (m, e) => math.max(m, e.durationHours));
    const names = [
      'Jän',
      'Feb',
      'Mär',
      'Apr',
      'Mai',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Okt',
      'Nov',
      'Dez',
    ];
    return InsightCard(
      key: const ValueKey('insight-months'),
      kicker: 'LANGZEIT',
      title: 'Monatsverlauf',
      icon: Icons.calendar_month_outlined,
      onOpen: onAnalysis,
      children: [
        if (months.isEmpty)
          const _Note('Noch keine Trainingsmonate im Archiv.')
        else ...[
          Wrap(
            spacing: 14,
            runSpacing: 4,
            children: [
              _legend(_green, 'Ski-spezifisch'),
              _legend(_pale, 'Gesamt'),
            ],
          ),
          const SizedBox(height: 8),
          for (final m in months)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                children: [
                  SizedBox(
                    width: 64,
                    child: Text(
                      '${names[m.month - 1]} ${m.year % 100}',
                      style: TextStyle(fontSize: 12, color: _muted),
                    ),
                  ),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (_, box) => Stack(
                        children: [
                          Container(
                            height: 12,
                            width: box.maxWidth * m.durationHours / most,
                            decoration: BoxDecoration(
                              color: _pale,
                              borderRadius: BorderRadius.circular(3),
                            ),
                          ),
                          Container(
                            height: 12,
                            width: box.maxWidth * m.skiSpecificHours / most,
                            decoration: BoxDecoration(
                              color: _green,
                              borderRadius: BorderRadius.circular(3),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 132,
                    child: Text(
                      '${_n(m.durationHours, 1)} h · ${m.sessionCount}×'
                      '${m.distanceMetres > 0 ? ' · ${_n(m.distanceMetres / 1000, 0)} km' : ''}',
                      textAlign: TextAlign.right,
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ],
    );
  }

  Widget _outlook() {
    final recovery = week.firstOrNull?.objectiveRecovery;
    final goal = state.goal;
    final raceDay = goal?.raceDate;
    return InsightCard(
      key: const ValueKey('insight-outlook'),
      kicker: 'COACH · NÄCHSTE 7 TAGE',
      title: 'Wochenplan',
      icon: Icons.event_note_outlined,
      onOpen: onPlan,
      openLabel: 'Zum Plan',
      children: [
        if (goal != null && raceDay != null)
          _Note(
            '${goal.name} in ${today.daysUntil(CalendarDay(raceDay.year, raceDay.month, raceDay.day))} Tagen'
            '${goal.targetDurationSeconds == null ? '' : ' · Zielzeit ${_dur(goal.targetDurationSeconds!)}'}'
            '${week.isEmpty ? '' : ' · ${week.first.phase.label}'}',
          )
        else
          const _Note(
            'Kein Wettkampfziel gesetzt. Mit Ziel und Datum plant der Coach Aufbau und Tapering.',
            warn: true,
          ),
        if (recovery != null)
          _Note(
            recovery.explanation,
            warn:
                recovery.status == ObjectiveRecoveryStatus.strained ||
                recovery.status == ObjectiveRecoveryStatus.severe,
          ),
        for (final d in week) ...[
          _Row(
            '${d.day == today ? 'Heute' : _weekday(d.day)} ${d.day.day}.${d.day.month}. · ${d.title}',
            [
              if (d.minutes > 0) _dur(d.minutes * 60),
              if (d.isIntense) 'intensiv',
              if (d.fixed != null) 'fix',
            ].join(' · '),
          ),
        ],
        const _Note(
          'Der Plan wird jeden Tag neu gerechnet: Training, Check-in, HRV, Schlaf und Ruhepuls verändern die ganze Woche. Selbst eingetragene Einheiten bleiben fix.',
        ),
      ],
    );
  }

  Widget _checkIn() {
    final c = checkIn;
    String scale(double? v) => v == null ? '—' : '${_n(v, 0)}/10';
    final age = c?.recordedAt == null
        ? null
        : today.daysUntil(
                CalendarDay.ofUtcUs(c!.recordedAt!.microsecondsSinceEpoch),
              ) *
              -1;
    return InsightCard(
      key: const ValueKey('insight-checkin'),
      kicker: 'BEFINDEN',
      title: 'Letzter Check-in',
      icon: Icons.self_improvement,
      onOpen: onCheckIn,
      openLabel: 'Check-in erfassen',
      children: [
        if (c == null || !c.hasData)
          const _Note(
            'Noch kein Check-in. Erholung, Schlaf und Beschwerden fließen erst danach in die Empfehlung ein.',
          )
        else ...[
          if (c.recordedAt != null)
            _Row(
              'Erfasst',
              '${_day(c.recordedAt!)}${age != null && age > 0 ? ' · vor $age Tagen' : ' · heute'}',
            ),
          if (age != null && age > 0)
            const _Note(
              'Nicht von heute. Für die heutige Empfehlung einen neuen Check-in erfassen.',
              warn: true,
            ),
          _Row('Erholung', scale(c.perceivedRecovery)),
          _Row('Schlafqualität', scale(c.sleepQuality)),
          if (c.motivation != null) _Row('Motivation', scale(c.motivation)),
          if (c.muscleSoreness != null)
            _Row('Muskelkater', scale(c.muscleSoreness)),
          _Row('Oberkörper', scale(c.upperBodySoreness)),
          _Row('Beine', scale(c.legSoreness)),
          if (c.unusualFatigue != null)
            _Row('Ungewöhnliche Müdigkeit', c.unusualFatigue! ? 'ja' : 'nein'),
          if (c.illnessSymptoms.isNotEmpty)
            _Row('Krankheitszeichen', c.illnessSymptoms.join(', ')),
          if (c.painSymptoms.isNotEmpty)
            _Row('Schmerzen', c.painSymptoms.join(', ')),
        ],
      ],
    );
  }

  Widget _coverage() {
    final d = state.dataCoverage;
    final e = state.eliteAnalysis;
    String pct(double v) => '${_n(v * 100, 0)} %';
    return InsightCard(
      key: const ValueKey('insight-coverage'),
      kicker: 'DATENSTAND',
      title: 'Daten und Lücken',
      icon: Icons.fact_check_outlined,
      onOpen: onConnect,
      openLabel: 'Verbindungen',
      children: [
        if (e.historyStart != null && e.historyEnd != null)
          _Row(
            'Trainingshistorie',
            '${_day(e.historyStart!)} – ${_day(e.historyEnd!)}',
          ),
        _Row(
          'Letzter Garmin-Eingang',
          lastGarminPush == null ? 'noch keiner' : _day(lastGarminPush!),
        ),
        _Row(
          'Letzte Ercolina-Einheit',
          d.lastErcolinaSession == null
              ? 'keine'
              : _day(d.lastErcolinaSession!),
        ),
        _Row('Einheiten mit Herzfrequenz', pct(d.hrCoverage)),
        _Row('Einheiten mit Leistung', pct(d.powerCoverage)),
        _Row('Subjektive Angaben', pct(d.subjectiveCoverage)),
        _Row('Tage ohne Daten (28 T)', '${d.unknownDays28d}'),
        if (e.missingEvidence.isNotEmpty) ...[
          const _Sub('Fehlt für eine vollständige Bewertung'),
          for (final m in e.missingEvidence) _Note('• $m'),
        ],
      ],
    );
  }
}

class InsightCard extends StatelessWidget {
  const InsightCard({
    super.key,
    required this.kicker,
    required this.title,
    required this.icon,
    required this.children,
    this.onOpen,
    this.openLabel = 'Details',
  });

  final String kicker, title, openLabel;
  final IconData icon;
  final List<Widget> children;
  final VoidCallback? onOpen;

  /// Rough height in logical pixels for balancing card columns.
  double get estimatedHeight =>
      110 +
      children.fold(
        0.0,
        (sum, child) =>
            sum +
            switch (child) {
              _LoadSeries() => 150,
              _Note(:final text) => 18.0 * (1 + text.length ~/ 55),
              _Sub() => 34,
              _Row(:final label) => label.length > 26 ? 44 : 26,
              _ => 30,
            },
      );

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: activePalette.surface,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: _border),
    ),
    padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 18, color: _green),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                kicker,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.2,
                  color: _muted,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          title,
          style: TextStyle(
            fontSize: 21,
            fontWeight: FontWeight.w700,
            letterSpacing: -.6,
            color: _ink,
          ),
        ),
        const SizedBox(height: 6),
        ...children,
        if (onOpen != null)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: onOpen,
              icon: const Icon(Icons.arrow_outward, size: 15),
              label: Text(openLabel),
            ),
          )
        else
          const SizedBox(height: 8),
      ],
    ),
  );
}

class _LoadSeries extends StatelessWidget {
  const _LoadSeries({required this.label, required this.series});
  final String label;
  final EwmaSeries series;

  @override
  Widget build(BuildContext context) {
    final last = series.states.last;
    final acuteDays = (series.parameters['timeConstantAcuteDays'] as num?)
        ?.round();
    final chronicDays = (series.parameters['timeConstantChronicDays'] as num?)
        ?.round();
    final unit = switch (series.unit) {
      'kj' => 'kJ',
      'trimp_points' => 'TRIMP',
      'srpe_points' => 'AU',
      final u => u,
    };
    final recent = series.states.length > 56
        ? series.states.sublist(series.states.length - 56)
        : series.states;
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$label · Stand ${_day(last.date)}',
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 18,
            runSpacing: 6,
            children: [
              _Figure(
                'Akut${acuteDays == null ? '' : ' (τ $acuteDays T)'}',
                '${_n(last.acuteLoad, 0)} $unit',
              ),
              _Figure(
                'Chronisch${chronicDays == null ? '' : ' (τ $chronicDays T)'}',
                '${_n(last.chronicLoad, 0)} $unit',
              ),
              _Figure(
                'Chronisch − akut',
                '${last.loadBalance >= 0 ? '+' : ''}${_n(last.loadBalance, 0)}',
              ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 54,
            width: double.infinity,
            child: CustomPaint(painter: _LoadPainter(recent)),
          ),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            children: [
              _legend(_green, 'Akut'),
              _legend(_pale, 'Chronisch'),
              Text(
                'Konfidenz ${_n(series.confidence * 100, 0)} %',
                style: TextStyle(
                  fontSize: 12,
                  color: series.confidence < .5 ? _warn : _muted,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _LoadPainter extends CustomPainter {
  const _LoadPainter(this.states);
  final List<EwmaDailyState> states;

  @override
  void paint(Canvas canvas, Size size) {
    if (states.length < 2) return;
    final top = states.fold(
      1e-6,
      (m, s) => math.max(m, math.max(s.acuteLoad, s.chronicLoad)),
    );
    Path line(double Function(EwmaDailyState) value) {
      final path = Path();
      for (final (i, s) in states.indexed) {
        final x = size.width * i / (states.length - 1);
        final y = size.height - size.height * value(s) / top;
        i == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
      }
      return path;
    }

    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeJoin = StrokeJoin.round;
    canvas
      ..drawLine(
        Offset(0, size.height),
        Offset(size.width, size.height),
        Paint()..color = _border,
      )
      ..drawPath(line((s) => s.chronicLoad), stroke..color = _pale)
      ..drawPath(line((s) => s.acuteLoad), stroke..color = _green);
  }

  @override
  bool shouldRepaint(_LoadPainter old) => old.states != states;
}

class _Figure extends StatelessWidget {
  const _Figure(this.label, this.value);
  final String label, value;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: TextStyle(fontSize: 12, color: _muted)),
      Text(
        value,
        style: TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.w700,
          color: _ink,
        ),
      ),
    ],
  );
}

class _Row extends StatelessWidget {
  const _Row(this.label, this.value);
  final String label, value;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: LayoutBuilder(
      builder: (context, box) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Text(label, style: TextStyle(color: _muted)),
          ),
          const SizedBox(width: 12),
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: box.maxWidth * .55),
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: TextStyle(fontWeight: FontWeight.w600, color: _ink),
            ),
          ),
        ],
      ),
    ),
  );
}

class _Sub extends StatelessWidget {
  const _Sub(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 12, bottom: 2),
    child: Text(
      text,
      style: TextStyle(
        fontWeight: FontWeight.w700,
        color: XcColors.of(context).ink,
      ),
    ),
  );
}

class _Note extends StatelessWidget {
  const _Note(this.text, {this.warn = false});
  final String text;
  final bool warn;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Text(
      text,
      style: TextStyle(fontSize: 12.5, color: warn ? _warn : _muted),
    ),
  );
}

Widget _legend(Color color, String text) => Row(
  mainAxisSize: MainAxisSize.min,
  children: [
    Container(
      width: 9,
      height: 9,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(2),
      ),
    ),
    const SizedBox(width: 5),
    Text(text, style: TextStyle(fontSize: 12, color: _muted)),
  ],
);

String _n(double value, int digits) =>
    value.toStringAsFixed(digits).replaceFirst('.', ',');

String _dur(int seconds) {
  final m = (seconds / 60).round();
  if (m < 60) return '$m min';
  return m % 60 == 0 ? '${m ~/ 60} h' : '${m ~/ 60} h ${m % 60} min';
}

String _day(DateTime d) {
  final l = d.toLocal();
  return '${l.day}.${l.month}.${l.year}';
}

String _weekday(CalendarDay d) => const [
  'Mo',
  'Di',
  'Mi',
  'Do',
  'Fr',
  'Sa',
  'So',
][DateTime(d.year, d.month, d.day).weekday - 1];

String _pace(double secPerKm) {
  final s = secPerKm.round();
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')} min/km';
}

String _freshness(FreshnessLevel f) => switch (f) {
  FreshnessLevel.fresh => 'aktuell',
  FreshnessLevel.maturing => 'noch gültig',
  FreshnessLevel.stale => 'veraltet, neuer Test empfohlen',
  FreshnessLevel.historical => 'historisch, nur Referenz',
};
