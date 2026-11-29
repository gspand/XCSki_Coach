import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'xc_design.dart';
import 'package:xc_coach/app/canonical_today.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/training_sessions.dart';
import 'package:xc_coach/intelligence/load/ewma_load_tracker.dart';
import 'package:xc_coach/intelligence/workout_selection/objective_recovery.dart';

import 'coach_plan.dart';
import 'coach_store.dart';
import 'garmin_personal.dart';
import 'health_trend.dart';
import 'today_home.dart';
import 'session_analysis.dart';

Color get _ink => activePalette.ink;
Color get _muted => activePalette.muted;
Color get _border => activePalette.line;
Color get _green => activePalette.accent;
Color get _pale => activePalette.planned;
Color get _warn => activePalette.warn;
Color get _alert => activePalette.alert;
Color get _blue => activePalette.power;
Color get _sand => activePalette.sports[2];

/// Everything that matters at one glance: the week of the coach, load,
/// recovery, volume with its data gaps, and the latest sessions.
class DashboardCockpit extends StatelessWidget {
  const DashboardCockpit({
    super.key,
    required this.store,
    required this.athlete,
    required this.today,
    required this.week,
    required this.day,
    this.onPlan,
    this.onState,
    this.onAnalysis,
    this.onConnect,
    this.onRecovery,
    this.onLoad,
    this.lastNight,
  });

  final CoachStore store;
  final String athlete;
  final CanonicalToday today;

  /// Recovery of the last night, shown next to the 28-day trends.
  final Widget? lastNight;
  final List<PlanDay> week;
  final CalendarDay day;
  final VoidCallback? onPlan,
      onState,
      onAnalysis,
      onConnect,
      onRecovery,
      onLoad;

  @override
  Widget build(BuildContext context) {
    final from = day.weekStart.addDays(-77);
    final sessions = trainingSessions(
      store.storage.loadNormalizedSessions(
        athlete,
        fromUtcUs: DateTime(
          from.year,
          from.month,
          from.day,
        ).microsecondsSinceEpoch,
        toUtcUs: DateTime.now().microsecondsSinceEpoch,
        limit: null,
      ),
    );
    final archive = GarminArchive(store, athlete);
    final k = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 2.0);
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 1100;
        final medium = box.maxWidth >= 720;
        final timeline = _WeekTimeline(
          week: week,
          sessions: sessions,
          today: day,
          compact: box.maxWidth < 900,
          onPlan: onPlan,
        );
        final load = _LoadCard(today: today, onOpen: onLoad ?? onState);
        final volume = _VolumeCard(
          sessions: sessions,
          weekStart: day.weekStart,
          onOpen: onLoad ?? onAnalysis,
        );
        final recovery = _RecoveryTrends(
          archive: archive,
          day: day,
          onConnect: onConnect,
          onOpen: onRecovery,
        );
        final recent = _RecentCard(
          sessions: sessions,
          onOpen: onAnalysis,
          onSession: (session) => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => SessionAnalysisScreen(
                store: store,
                athlete: athlete,
                session: session,
              ),
            ),
          ),
        );
        final history = _HistoryCard(
          store: store,
          athlete: athlete,
          day: day,
          onOpen: onAnalysis,
        );
        Widget row(List<(Widget, int)> cells, double height) => SizedBox(
          height: height * k,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (i, (cell, flex)) in cells.indexed) ...[
                if (i > 0) const SizedBox(width: 14),
                Expanded(flex: flex, child: cell),
              ],
            ],
          ),
        );
        const gap = SizedBox(height: 14);
        final night = lastNight ?? const SizedBox.shrink();
        if (wide) {
          return Column(
            children: [
              row([(timeline, 3), (load, 1)], 262),
              gap,
              row([(night, 1), (recovery, 1), (volume, 1)], 300),
              gap,
              row([(recent, 1), (history, 2)], 300),
            ],
          );
        }
        if (medium) {
          return Column(
            children: [
              if (box.maxWidth < 900)
                timeline
              else
                SizedBox(height: 262 * k, child: timeline),
              gap,
              row([(night, 1), (recovery, 1)], 300),
              gap,
              row([(load, 1), (volume, 1)], 300),
              gap,
              SizedBox(height: 250 * k, child: history),
              gap,
              SizedBox(height: 300 * k, child: recent),
            ],
          );
        }
        return Column(
          children: [
            timeline,
            gap,
            for (final card in [
              if (lastNight != null) night,
              recovery,
              load,
              volume,
              history,
              recent,
            ]) ...[SizedBox(height: 300 * k, child: card), gap],
          ],
        );
      },
    );
  }
}

/// Recovery of the last night as a compact tile next to the goal.
class RecoveryTile extends StatelessWidget {
  const RecoveryTile({
    super.key,
    required this.recovery,
    required this.archive,
    required this.day,
    this.onConnect,
    this.onOpen,
  });

  final ObjectiveRecoveryContext? recovery;
  final GarminArchive archive;
  final CalendarDay day;
  final VoidCallback? onConnect, onOpen;

  @override
  Widget build(BuildContext context) {
    final status = recovery?.status ?? ObjectiveRecoveryStatus.unknown;
    final (label, color) = switch (status) {
      ObjectiveRecoveryStatus.normal => ('Im Normalbereich', _green),
      ObjectiveRecoveryStatus.strained => ('Erhöht belastet', _warn),
      ObjectiveRecoveryStatus.severe => ('Deutlich belastet', _alert),
      ObjectiveRecoveryStatus.unknown => ('Keine Basis', _muted),
    };
    double? last(HealthMeasure m) => m.series(archive, day, days: 1).single;
    final values = [
      for (final m in [
        HealthMeasure.hrv,
        HealthMeasure.sleep,
        HealthMeasure.pulse,
        HealthMeasure.battery,
      ])
        (m, last(m)),
    ];
    final measured = values.where((v) => v.$2 != null).toList();
    return _Card(
      kicker: 'ERHOLUNG · LETZTE NACHT',
      info: status == ObjectiveRecoveryStatus.unknown
          ? 'Für HRV und Ruhepuls braucht der Coach mindestens 7 Nächte als persönliche Basis.'
          : 'Vergleich mit deiner Basis der letzten bis zu 28 Nächte.',
      icon: Icons.bedtime_outlined,
      onOpen: measured.isEmpty ? onConnect : (onOpen ?? onConnect),
      openLabel: measured.isEmpty ? 'Garmin-Daten laden' : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w700,
              color: color,
              letterSpacing: -.6,
            ),
          ),
          const SizedBox(height: 8),
          if (measured.isEmpty)
            Text(
              'Keine Garmin-Werte der letzten Nacht.',
              style: TextStyle(color: _muted),
            )
          else
            for (final (m, v) in measured) _Line(m.label, m.show(v), _flag(m)),
        ],
      ),
    );
  }

  Color? _flag(HealthMeasure m) {
    final signal = recovery?.signals.where(
      (s) =>
          (m == HealthMeasure.hrv && s.label == 'HRV nachts') ||
          (m == HealthMeasure.pulse && s.label == 'Ruhepuls') ||
          (m == HealthMeasure.sleep && s.label == 'Schlaf'),
    );
    final level = signal?.firstOrNull?.level;
    return switch (level) {
      RecoverySignalLevel.veryLow => _alert,
      RecoverySignalLevel.low => _warn,
      _ => null,
    };
  }
}

class _WeekTimeline extends StatelessWidget {
  const _WeekTimeline({
    required this.week,
    required this.sessions,
    required this.today,
    required this.compact,
    this.onPlan,
  });

  final List<PlanDay> week;
  final List<NormalizedSession> sessions;
  final CalendarDay today;
  final bool compact;
  final VoidCallback? onPlan;

  int _doneMinutes(CalendarDay d) =>
      sessions
          .where((s) => CalendarDay.ofUtcUs(s.startedAtUtcUs) == d)
          .fold(0, (a, s) => a + s.movingTimeSeconds) ~/
      60;

  @override
  Widget build(BuildContext context) {
    final planned = week.fold(0, (a, d) => a + (d.isRest ? 0 : d.minutes));
    final intense = week.where((d) => d.intense).length;
    final phase = week.firstOrNull?.phase ?? '';
    final days = [
      for (final d in week)
        _DayColumn(
          day: d,
          today: today,
          done: _doneMinutes(d.day),
          compact: compact,
        ),
    ];
    return _Card(
      kicker: 'COACH · WOCHENPLAN · $phase'.toUpperCase(),
      icon: Icons.view_week_outlined,
      onOpen: onPlan,
      openLabel: 'Zum Plan',
      expand: !compact,
      trailing: Text(
        '${_hm(planned)} geplant · $intense intensiv',
        style: TextStyle(color: _muted, fontSize: 12.5),
      ),
      child: compact
          ? Column(children: days)
          : Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, d) in days.indexed) ...[
                  if (i > 0) const SizedBox(width: 8),
                  Expanded(child: d),
                ],
              ],
            ),
    );
  }
}

class _DayColumn extends StatelessWidget {
  const _DayColumn({
    required this.day,
    required this.today,
    required this.done,
    this.compact = false,
  });
  final PlanDay day;
  final CalendarDay today;
  final int done;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final isToday = day.day == today;
    final color = planColor(day);
    final kind = day.kind == PlanDayKind.training
        ? (day.intensity ?? '').split(' · ').first
        : day.kind.label;
    final hasMinutes =
        day.kind == PlanDayKind.training || day.kind == PlanDayKind.race;
    const names = ['Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa', 'So'];
    final weekday =
        names[DateTime(day.day.year, day.day.month, day.day.day).weekday - 1];
    if (compact) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          children: [
            SizedBox(
              width: 58,
              child: Text(
                isToday ? 'Heute' : '$weekday ${day.day.day}.',
                style: TextStyle(
                  fontWeight: isToday ? FontWeight.w800 : FontWeight.w600,
                  color: _ink,
                ),
              ),
            ),
            Container(
              width: 4,
              height: 30,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                '${_short(day.title)}${done > 0 ? ' · ${_hm(done)} absolviert' : ''}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, color: _ink),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              hasMinutes ? _hm(day.minutes) : '—',
              style: TextStyle(fontWeight: FontWeight.w700, color: _ink),
            ),
          ],
        ),
      );
    }
    return Container(
      margin: const EdgeInsets.only(bottom: 4),
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
      decoration: BoxDecoration(
        color: isToday
            ? activePalette.accent.withValues(alpha: .1)
            : activePalette.surfaceMuted,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isToday ? activePalette.accent : _border,
          width: isToday ? 1.5 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  isToday ? 'Heute' : '$weekday ${day.day.day}.',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontWeight: FontWeight.w700, color: _ink),
                ),
              ),
              if (day.fixed)
                Icon(Icons.push_pin_outlined, size: 13, color: _muted),
            ],
          ),
          const SizedBox(height: 6),
          Container(
            height: 4,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            kind,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: color,
              letterSpacing: .4,
            ),
          ),
          const SizedBox(height: 2),
          Flexible(
            child: Text(
              _short(day.title),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12.5, height: 1.2, color: _ink),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            hasMinutes ? _hm(day.minutes) : '—',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: _ink,
            ),
          ),
          if (done > 0)
            Flexible(
              child: Text(
                '${_hm(done)} absolviert',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11.5, color: _green),
              ),
            ),
        ],
      ),
    );
  }
}

class _LoadCard extends StatelessWidget {
  const _LoadCard({required this.today, this.onOpen});
  final CanonicalToday today;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final load = today.state.trainingLoad;
    final (name, series) =
        [
          ('Banister-TRIMP', load.banisterTrimpSeries),
          ('Session-RPE', load.srpeSeries),
          ('Mechanische Arbeit', load.workKjSeries),
        ].firstWhere(
          (e) => e.$2?.states.isNotEmpty == true,
          orElse: () => ('', null),
        );
    final states = series?.states ?? const <EwmaDailyState>[];
    final recent = states.length > 90
        ? states.sublist(states.length - 90)
        : states;
    final last = recent.lastOrNull;
    final weekAgo = recent.length > 7 ? recent[recent.length - 8] : null;
    final unit = switch (series?.unit) {
      'kj' => 'kJ',
      'trimp_points' => 'TRIMP',
      'srpe_points' => 'AU',
      final u => u ?? '',
    };
    final trend = last == null || weekAgo == null
        ? null
        : last.acuteLoad - weekAgo.acuteLoad;
    return _Card(
      kicker: 'BELASTUNG · 90 TAGE',
      icon: Icons.show_chart,
      onOpen: onOpen,
      child: last == null
          ? Text(
              'Noch keine Lastreihe. Herzfrequenz mit HFmax/Ruhepuls oder RPE nach den Einheiten erfassen.',
              style: TextStyle(color: _muted),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: _Figure(
                        'Akut',
                        '${last.acuteLoad.round()} $unit',
                        _green,
                      ),
                    ),
                    const SizedBox(width: 16),
                    Flexible(
                      child: _Figure(
                        'Chronisch',
                        '${last.chronicLoad.round()} $unit',
                        _blue,
                      ),
                    ),
                  ],
                ),
                if (trend != null)
                  Text(
                    '${trend >= 0 ? '+' : '−'}${trend.abs().round()} $unit akut zur Vorwoche',
                    style: TextStyle(fontSize: 12, color: _muted),
                  ),
                const SizedBox(height: 6),
                Expanded(
                  child: CustomPaint(
                    size: Size.infinite,
                    painter: _LinesPainter([
                      (recent.map((s) => s.chronicLoad).toList(), _blue),
                      (recent.map((s) => s.acuteLoad).toList(), _green),
                    ]),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '$name · Konfidenz ${(series!.confidence * 100).round()} %',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: series.confidence < .5 ? _warn : _muted,
                  ),
                ),
              ],
            ),
    );
  }
}

class _VolumeCard extends StatelessWidget {
  const _VolumeCard({
    required this.sessions,
    required this.weekStart,
    this.onOpen,
  });
  final List<NormalizedSession> sessions;
  final CalendarDay weekStart;
  final VoidCallback? onOpen;

  static List<(String, Color)> get groups => [
    ('Ski/Ercolina', _green),
    ('Rad', _blue),
    ('Laufen', _sand),
    ('Sonstiges', _pale),
  ];

  static int _group(NormalizedSession s) => switch (s.modality.sportGroup) {
    'skiing' => 0,
    'cycling' => 1,
    'running' => 2,
    _ => 3,
  };

  @override
  Widget build(BuildContext context) {
    final first = weekStart.addDays(-77);
    final weeks = List.generate(12, (_) => List.filled(4, 0.0));
    for (final s in sessions) {
      final i = first.daysUntil(CalendarDay.ofUtcUs(s.startedAtUtcUs)) ~/ 7;
      if (i < 0 || i >= 12) continue;
      weeks[i][_group(s)] += s.movingTimeSeconds / 3600;
    }
    final total = weeks.fold(0.0, (a, w) => a + w.reduce((x, y) => x + y));
    final empty = weeks.where((w) => w.every((v) => v == 0)).length;
    final sources = <String>{
      for (final s in sessions) s.source.label,
    }.join(', ');
    return _Card(
      kicker: 'UMFANG · 12 WOCHEN',
      icon: Icons.bar_chart,
      onOpen: onOpen,
      info: empty == 0
          ? 'Erfasst aus: $sources.'
          : '$empty von 12 Wochen ohne Aufzeichnung (schraffiert). Erfasst aus: ${sources.isEmpty ? 'keiner Quelle' : sources}. Training ohne Uhr oder Import fehlt hier.',
      trailing: Text(
        '${total.toStringAsFixed(1).replaceFirst('.', ',')} h',
        style: TextStyle(fontWeight: FontWeight.w700, color: _ink),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: CustomPaint(
              size: Size.infinite,
              painter: _StackPainter(weeks, [for (final g in groups) g.$2]),
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 10,
            runSpacing: 2,
            children: [for (final g in groups) _Legend(g.$2, g.$1)],
          ),
        ],
      ),
    );
  }
}

/// Every recorded month since the first session: volume by sport with gaps,
/// and the yearly totals, so the whole training history is visible at once.
class _HistoryCard extends StatefulWidget {
  const _HistoryCard({
    required this.store,
    required this.athlete,
    required this.day,
    this.onOpen,
  });
  final CoachStore store;
  final String athlete;
  final CalendarDay day;
  final VoidCallback? onOpen;

  @override
  State<_HistoryCard> createState() => _HistoryCardState();
}

class _HistoryCardState extends State<_HistoryCard> {
  late List<NormalizedSession> sessions = _read();

  List<NormalizedSession> _read() => trainingSessions(
    widget.store.storage.loadNormalizedSessions(
      widget.athlete,
      toUtcUs: DateTime.now().microsecondsSinceEpoch,
      limit: null,
    ),
  );

  @override
  void didUpdateWidget(_HistoryCard old) {
    super.didUpdateWidget(old);
    if (old.athlete != widget.athlete ||
        old.day != widget.day ||
        old.store != widget.store) {
      sessions = _read();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (sessions.isEmpty) {
      return _Card(
        kicker: 'TRAININGSHISTORIE',
        icon: Icons.history,
        onOpen: widget.onOpen,
        child: Text(
          'Noch keine Einheiten im Trainingsbuch.',
          style: TextStyle(color: _muted),
        ),
      );
    }
    final first = CalendarDay.ofUtcUs(
      sessions.map((s) => s.startedAtUtcUs).reduce(math.min),
    );
    final end = widget.day;
    final count = (end.year - first.year) * 12 + end.month - first.month + 1;
    final months = List.generate(count, (_) => List.filled(4, 0.0));
    final years = <int, (double, int)>{};
    for (final s in sessions) {
      final d = CalendarDay.ofUtcUs(s.startedAtUtcUs);
      final i = (d.year - first.year) * 12 + d.month - first.month;
      if (i < 0 || i >= count) continue;
      final h = s.movingTimeSeconds / 3600;
      months[i][_VolumeCard._group(s)] += h;
      final (hours, n) = years[d.year] ?? (0.0, 0);
      years[d.year] = (hours + h, n + 1);
    }
    final total = years.values.fold(0.0, (a, y) => a + y.$1);
    final empty = months.where((m) => m.every((v) => v == 0)).length;
    String h(double v) => '${v.round()} h';
    final spans = [
      for (var y = first.year; y <= end.year; y++)
        (
          y,
          (y == end.year ? end.month : 12) -
              (y == first.year ? first.month : 1) +
              1,
        ),
    ];
    return _Card(
      kicker: 'TRAININGSHISTORIE · SEIT ${first.year}',
      icon: Icons.history,
      onOpen: widget.onOpen,
      trailing: Text(
        '${h(total)} · ${sessions.length} Einheiten',
        style: TextStyle(fontWeight: FontWeight.w700, color: _ink),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: CustomPaint(
              size: Size.infinite,
              painter: _StackPainter(months, [
                for (final g in _VolumeCard.groups) g.$2,
              ]),
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              for (final (year, n) in spans)
                Expanded(
                  flex: n,
                  child: Container(
                    padding: const EdgeInsets.only(left: 4, top: 4),
                    decoration: BoxDecoration(
                      border: Border(left: BorderSide(color: _border)),
                    ),
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: '$year\n',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              color: _ink,
                            ),
                          ),
                          TextSpan(
                            text: years[year] == null
                                ? '—'
                                : '${h(years[year]!.$1)} · ${years[year]!.$2}×',
                          ),
                        ],
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, color: _muted),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 10,
            runSpacing: 2,
            children: [
              for (final g in _VolumeCard.groups) _Legend(g.$2, g.$1),
              if (empty > 0)
                Text(
                  '$empty Monate ohne Aufzeichnung (schraffiert)',
                  style: TextStyle(fontSize: 11.5, color: _warn),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _RecoveryTrends extends StatelessWidget {
  const _RecoveryTrends({
    required this.archive,
    required this.day,
    this.onConnect,
    this.onOpen,
  });
  final GarminArchive archive;
  final CalendarDay day;
  final VoidCallback? onConnect, onOpen;

  @override
  Widget build(BuildContext context) {
    final rows = [
      for (final m in [
        HealthMeasure.hrv,
        HealthMeasure.sleep,
        HealthMeasure.pulse,
        HealthMeasure.battery,
        HealthMeasure.steps,
      ])
        (m, m.series(archive, day, days: 28)),
    ];
    final days = {
      for (final (_, values) in rows)
        for (final (i, v) in values.indexed)
          if (v != null) i,
    }.length;
    return _Card(
      kicker: 'ERHOLUNG · 28 TAGE',
      icon: Icons.monitor_heart_outlined,
      onOpen: days < 7 ? onConnect : (onOpen ?? onConnect),
      openLabel: days < 7 ? 'Garmin-Historie laden' : 'Gesamtauswertung',
      trailing: Text(
        '$days/28 Tage',
        style: TextStyle(color: days < 7 ? _warn : _muted, fontSize: 12.5),
      ),
      child: Column(
        children: [
          for (final (m, values) in rows)
            Expanded(
              child: Row(
                children: [
                  SizedBox(
                    width: 96,
                    child: Text(
                      m.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12.5, color: _muted),
                    ),
                  ),
                  Expanded(
                    child: CustomPaint(
                      size: Size.infinite,
                      painter: _LinesPainter([(values, m.color)], dots: true),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 86,
                    child: Text(
                      m.show(
                        values.lastWhere((v) => v != null, orElse: () => null),
                      ),
                      textAlign: TextAlign.right,
                      maxLines: 1,
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: _ink,
                        fontSize: 13,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (days < 7)
            Text(
              'Garmin liefert die Vergangenheit nicht über die laufende Verbindung. Historie über „Mit Garmin anmelden“ laden.',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11.5, color: _warn),
            ),
        ],
      ),
    );
  }
}

class _RecentCard extends StatelessWidget {
  const _RecentCard({required this.sessions, this.onOpen, this.onSession});
  final List<NormalizedSession> sessions;
  final VoidCallback? onOpen;
  final ValueChanged<NormalizedSession>? onSession;

  @override
  Widget build(BuildContext context) {
    final recent = sessions.where((s) => s.movingTimeSeconds >= 300).toList()
      ..sort((a, b) => b.startedAtUtcUs.compareTo(a.startedAtUtcUs));
    return _Card(
      kicker: 'LETZTE EINHEITEN',
      icon: Icons.history,
      onOpen: onOpen,
      openLabel: 'Trainingsbuch',
      child: recent.isEmpty
          ? Text(
              'Keine Einheit ab 5 Minuten in den letzten 12 Wochen.',
              style: TextStyle(color: _muted),
            )
          : Column(
              children: [
                for (final s in recent.take(6))
                  Expanded(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(6),
                      onTap: onSession == null ? null : () => onSession!(s),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 46,
                            child: Text(
                              '${s.startedAtLocal.day}.${s.startedAtLocal.month}.',
                              style: TextStyle(fontSize: 12, color: _muted),
                            ),
                          ),
                          Expanded(
                            child: Text(
                              s.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 13, color: _ink),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              [
                                _hm(s.movingTimeSeconds ~/ 60),
                                if (s.externalMetrics.averagePowerWatt
                                    case final w? when w >= 5)
                                  '${w.round()} W',
                                if (s.internalMetrics.averageHeartRateBpm
                                    case final hr?)
                                  '${hr.round()} bpm',
                              ].join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: _ink,
                              ),
                            ),
                          ),
                          if (onSession != null)
                            Icon(Icons.chevron_right, size: 16, color: _muted),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({
    required this.kicker,
    required this.icon,
    required this.child,
    this.onOpen,
    this.openLabel,
    this.trailing,
    this.expand = true,
    this.info,
  });

  /// Method and source, behind an ⓘ instead of a footnote.
  final String? info;
  final bool expand;
  final String kicker;
  final IconData icon;
  final Widget child;
  final VoidCallback? onOpen;
  final String? openLabel;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: xcSurface(activePalette),
    child: Material(
      type: MaterialType.transparency,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Radii.card),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(icon, size: 17, color: _green),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      kicker,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.1,
                        color: _muted,
                      ),
                    ),
                  ),
                  if (info case final i?) XcInfo(i, size: 15),
                  if (trailing case final t?) Flexible(child: t),
                  if (onOpen != null && openLabel != null) ...[
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        openLabel!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: activePalette.accent,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                  if (onOpen != null)
                    Icon(Icons.chevron_right, size: 18, color: _muted),
                ],
              ),
              const SizedBox(height: 10),
              if (expand) Expanded(child: child) else child,
            ],
          ),
        ),
      ),
    ),
  );
}

class _Figure extends StatelessWidget {
  const _Figure(this.label, this.value, this.color);
  final String label, value;
  final Color color;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: TextStyle(fontSize: 12, color: _muted)),
      Text(
        value,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 22,
          fontWeight: FontWeight.w700,
          color: color,
          letterSpacing: -.5,
        ),
      ),
    ],
  );
}

class _Line extends StatelessWidget {
  const _Line(this.label, this.value, this.flag);
  final String label, value;
  final Color? flag;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      children: [
        Expanded(
          child: Text(label, style: TextStyle(color: _muted)),
        ),
        Text(
          value,
          style: TextStyle(fontWeight: FontWeight.w700, color: flag ?? _ink),
        ),
      ],
    ),
  );
}

class _Legend extends StatelessWidget {
  const _Legend(this.color, this.text);
  final Color color;
  final String text;
  @override
  Widget build(BuildContext context) => Row(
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
      const SizedBox(width: 4),
      Text(text, style: TextStyle(fontSize: 11.5, color: _muted)),
    ],
  );
}

/// Line chart with gaps where a day has no value.
class _LinesPainter extends CustomPainter {
  const _LinesPainter(this.lines, {this.dots = false});
  final List<(List<double?>, Color)> lines;
  final bool dots;

  @override
  void paint(Canvas canvas, Size size) {
    final values = [for (final (l, _) in lines) ...l.whereType<double>()];
    canvas.drawLine(
      Offset(0, size.height - 1),
      Offset(size.width, size.height - 1),
      Paint()..color = _border,
    );
    if (values.isEmpty) return;
    var lo = values.reduce(math.min), hi = values.reduce(math.max);
    if (hi - lo < 1e-9) {
      lo -= 1;
      hi += 1;
    }
    for (final (line, color) in lines) {
      final paint = Paint()
        ..color = color
        ..strokeWidth = 1.8
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round;
      final n = math.max(1, line.length - 1);
      Offset? prev;
      for (final (i, v) in line.indexed) {
        if (v == null) {
          prev = null;
          continue;
        }
        final p = Offset(
          size.width * i / n,
          size.height - 3 - (size.height - 6) * (v - lo) / (hi - lo),
        );
        if (prev != null) canvas.drawLine(prev, p, paint);
        if (dots) canvas.drawCircle(p, 2, paint..style = PaintingStyle.fill);
        paint.style = PaintingStyle.stroke;
        prev = p;
      }
    }
  }

  @override
  bool shouldRepaint(_LinesPainter old) => true;
}

/// Stacked weekly bars; weeks without any recording are hatched.
class _StackPainter extends CustomPainter {
  const _StackPainter(this.weeks, this.colors);
  final List<List<double>> weeks;
  final List<Color> colors;

  @override
  void paint(Canvas canvas, Size size) {
    final totals = [for (final w in weeks) w.reduce((a, b) => a + b)];
    final top = math.max(1.0, totals.reduce(math.max));
    final slot = size.width / weeks.length;
    final bar = slot * .62;
    for (final (i, w) in weeks.indexed) {
      final x = i * slot + (slot - bar) / 2;
      if (totals[i] == 0) {
        final rect = Rect.fromLTWH(
          x,
          size.height * .35,
          bar,
          size.height * .65,
        );
        final hatch = Paint()
          ..color = _warn.withValues(alpha: .35)
          ..strokeWidth = 1;
        canvas.save();
        canvas.clipRect(rect);
        for (var d = -rect.height; d < rect.width; d += 6) {
          canvas.drawLine(
            Offset(rect.left + d, rect.bottom),
            Offset(rect.left + d + rect.height, rect.top),
            hatch,
          );
        }
        canvas.restore();
        continue;
      }
      var y = size.height;
      for (final (g, hours) in w.indexed) {
        if (hours <= 0) continue;
        final h = size.height * hours / top;
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x, y - h, bar, h),
            const Radius.circular(2),
          ),
          Paint()..color = colors[g],
        );
        y -= h;
      }
    }
  }

  @override
  bool shouldRepaint(_StackPainter old) => true;
}

String _hm(int minutes) => formatMinutes(minutes);

String _short(String title) => title
    .replaceAll('Grundlagenausdauer', 'Grundlage')
    .replaceAll('Langzeitausdauer', 'lang')
    .replaceAll('Schwellenintervalle', 'Schwelle');
