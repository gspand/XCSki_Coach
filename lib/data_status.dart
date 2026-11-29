/// Data status: what exists, what was imported, what the app uses and shows.
///
/// For every source the chain «Quelle → gespeichert → für Analyse freigegeben
/// → im Trainingsbuch» is counted for a concrete period, and every health
/// measure reports on how many days a value exists. Missing values stay
/// missing; a provider that does not deliver a data type is named as such.
library;

import 'dart:convert';

import 'package:flutter/material.dart';

import 'xc_design.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/training_sessions.dart';

import 'coach_store.dart';
import 'garmin_personal.dart';
import 'health_trend.dart';

Color get _ink => activePalette.ink;
Color get _muted => activePalette.muted;
Color get _border => activePalette.line;
Color get _warn => activePalette.warn;
Color get _paper => activePalette.page;

typedef SourceCount = ({
  String source,
  int stored,
  int released,
  int shown,
  double hours,
  CalendarDay? first,
  CalendarDay? last,
});

typedef MeasureCoverage = ({
  HealthMeasure measure,
  int days,
  CalendarDay? last,
});

class DataStatus {
  DataStatus._({
    required this.from,
    required this.to,
    required this.sources,
    required this.health,
    required this.historyDenied,
    required this.lastGarmin,
    required this.lastTraining,
    required this.gaps,
  });

  final CalendarDay from, to;
  final List<SourceCount> sources;
  final List<MeasureCoverage> health;

  /// Garmin feeds the provider refuses for the past (e.g. HTTP 412).
  final List<String> historyDenied;
  final DateTime? lastGarmin;
  final CalendarDay? lastTraining;
  final List<String> gaps;

  int get periodDays => from.daysUntil(to) + 1;

  String get headline {
    final t = lastTraining;
    final nights = health
        .where((h) => h.measure == HealthMeasure.sleep)
        .firstOrNull
        ?.days;
    return [
      t == null ? 'Kein Training erfasst' : 'Training bis ${t.day}.${t.month}.',
      if (nights != null) 'Schlaf $nights/7 Nächte',
      if (gaps.isNotEmpty) '${gaps.length} Lücken',
    ].join(' · ');
  }

  static const sourceLabels = {
    'ercolina': 'Ercolina (GIULIA)',
    'garmin': 'Garmin',
    'strava': 'Strava-Archiv',
    'manual': 'Selbst eingetragen',
  };

  static DataStatus of(
    CoachStore store,
    String athlete,
    CalendarDay day, {
    int days = 7,
    CalendarDay? since,
  }) {
    final from = since ?? day.addDays(-(days - 1));
    int us(CalendarDay d) =>
        DateTime(d.year, d.month, d.day).microsecondsSinceEpoch;
    final lo = us(from), hi = us(day.addDays(1)) - 1;
    final raw = store.db.raw;
    final stored = {
      for (final r in raw.select(
        'SELECT source, COUNT(*) AS n FROM normalized_session_record WHERE athlete_id=? AND started_at_utc_us BETWEEN ? AND ? GROUP BY source',
        [athlete, lo, hi],
      ))
        r['source'] as String: r['n'] as int,
    };
    final released = {
      for (final r in raw.select(
        'SELECT source, COUNT(*) AS n FROM xc_normalized_session WHERE athlete_id=? AND started_at_utc_us BETWEEN ? AND ? GROUP BY source',
        [athlete, lo, hi],
      ))
        r['source'] as String: r['n'] as int,
    };
    final shown = trainingSessions(
      store.storage.loadNormalizedSessions(
        athlete,
        fromUtcUs: lo,
        toUtcUs: hi,
        limit: null,
      ),
    );
    final sources = <SourceCount>[
      for (final source in {...stored.keys, ...released.keys})
        () {
          final mine = shown.where((s) => s.source.key == source).toList();
          final starts = mine.map((s) => s.startedAtUtcUs).toList()..sort();
          return (
            source: source,
            stored: stored[source] ?? 0,
            released: released[source] ?? 0,
            shown: mine.length,
            hours: mine.fold(0.0, (a, s) => a + s.movingTimeSeconds / 3600),
            first: starts.isEmpty ? null : CalendarDay.ofUtcUs(starts.first),
            last: starts.isEmpty ? null : CalendarDay.ofUtcUs(starts.last),
          );
        }(),
    ]..sort((a, b) => b.stored.compareTo(a.stored));
    final lastRow = raw.select(
      'SELECT MAX(started_at_utc_us) AS at FROM xc_normalized_session WHERE athlete_id=?',
      [athlete],
    );
    final lastAt = lastRow.single['at'] as int?;
    final garmin = GarminArchive(store, athlete);
    final health = <MeasureCoverage>[
      for (final m in [
        HealthMeasure.sleep,
        HealthMeasure.hrv,
        HealthMeasure.pulse,
        HealthMeasure.battery,
        HealthMeasure.stress,
        HealthMeasure.steps,
        HealthMeasure.vo2,
        HealthMeasure.weight,
      ])
        () {
          final values = m.series(garmin, day, days: from.daysUntil(day) + 1);
          final i = values.lastIndexWhere((v) => v != null);
          return (
            measure: m,
            days: values.nonNulls.length,
            last: i < 0 ? null : day.addDays(i - values.length + 1),
          );
        }(),
    ];
    final denied = <String>[];
    final feeds = garmin.setting('historyFeeds');
    if (feeds != null && feeds.isNotEmpty) {
      for (final f in jsonDecode(feeds) as List) {
        if (f is Map && f['state'] == 'denied') {
          denied.add('${f['feed']} (HTTP ${f['code']})');
        }
      }
    }
    final pushed = garmin.setting('lastPushReceived');
    final periodDays = from.daysUntil(day) + 1;
    final gaps = <String>[
      for (final h in health.take(3))
        if (h.days < periodDays)
          '${h.measure.label}: ${periodDays - h.days} von $periodDays Tagen ohne Wert',
      if (denied.isNotEmpty && garmin.setting('historyComplete') != '1')
        'Daten vor der Garmin-Verbindung fehlen – unter Garmin „Mit Garmin anmelden“ laden',
    ];
    return DataStatus._(
      from: from,
      to: day,
      sources: sources,
      health: health,
      historyDenied: denied,
      lastGarmin: pushed == null ? null : DateTime.tryParse(pushed)?.toLocal(),
      lastTraining: lastAt == null ? null : CalendarDay.ofUtcUs(lastAt),
      gaps: gaps,
    );
  }
}

/// Detail view of the data status with a selectable period.
class DataStatusScreen extends StatefulWidget {
  const DataStatusScreen({
    super.key,
    required this.store,
    required this.athlete,
    required this.name,
    required this.day,
    this.onConnect,
  });
  final CoachStore store;
  final String athlete, name;
  final CalendarDay day;
  final VoidCallback? onConnect;

  @override
  State<DataStatusScreen> createState() => _DataStatusScreenState();
}

class _DataStatusScreenState extends State<DataStatusScreen> {
  int days = 30;

  @override
  Widget build(BuildContext context) {
    final status = DataStatus.of(
      widget.store,
      widget.athlete,
      widget.day,
      days: days,
    );
    String d(CalendarDay? x) =>
        x == null ? '—' : '${x.day}.${x.month}.${x.year}';
    final last = status.lastGarmin;
    return Scaffold(
      backgroundColor: _paper,
      appBar: AppBar(title: Text('Datenstand · ${widget.name}')),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 980),
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              SegmentedButton<int>(
                segments: [
                  for (final (v, label) in const [
                    (7, '7 Tage'),
                    (30, '30 Tage'),
                    (365, '1 Jahr'),
                    (3000, 'Seit 2019'),
                  ])
                    ButtonSegment(
                      value: v,
                      // One line per segment; shrinks on a narrow phone.
                      label: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(label, maxLines: 1, softWrap: false),
                      ),
                    ),
                ],
                selected: {days},
                // The check mark costs a phone the room of a whole word.
                showSelectedIcon: false,
                onSelectionChanged: (v) => setState(() => days = v.single),
              ),
              const SizedBox(height: 8),
              Text(
                'Zeitraum ${d(status.from)} bis ${d(status.to)} · ${status.periodDays} Tage',
                style: TextStyle(color: _muted),
              ),
              const SizedBox(height: 16),
              _Section(
                title: 'Trainingseinheiten',
                note:
                    'Gespeichert: alle Datensätze dieser Quelle in der Datenbank. '
                    'Freigegeben: für Coach und Analyse zugelassen. '
                    'Im Trainingsbuch: nach Zusammenführen doppelter Aufzeichnungen derselben Einheit.',
                // Six columns do not fit a phone: one block per source there.
                child: MediaQuery.sizeOf(context).width < 600
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final s in status.sources)
                            _block(
                              DataStatus.sourceLabels[s.source] ?? s.source,
                              [
                                ('Gespeichert', '${s.stored}'),
                                ('Freigegeben', '${s.released}'),
                                ('Im Trainingsbuch', '${s.shown}'),
                                (
                                  'Stunden',
                                  s.hours
                                      .toStringAsFixed(1)
                                      .replaceFirst('.', ','),
                                ),
                                ('Letzte', d(s.last)),
                              ],
                              warn: s.released < s.stored,
                            ),
                          if (status.sources.isEmpty)
                            _block('Keine Einheit im Zeitraum', const [
                              ('Gespeichert', '0'),
                            ], warn: true),
                        ],
                      )
                    : Table(
                        columnWidths: const {0: FlexColumnWidth(2.2)},
                        defaultVerticalAlignment:
                            TableCellVerticalAlignment.middle,
                        children: [
                          _row([
                            'Quelle',
                            'Gespeichert',
                            'Freigegeben',
                            'Im Trainingsbuch',
                            'Stunden',
                            'Letzte',
                          ], header: true),
                          for (final s in status.sources)
                            _row([
                              DataStatus.sourceLabels[s.source] ?? s.source,
                              '${s.stored}',
                              '${s.released}',
                              '${s.shown}',
                              s.hours.toStringAsFixed(1).replaceFirst('.', ','),
                              d(s.last),
                            ], warn: s.released < s.stored),
                          if (status.sources.isEmpty)
                            _row([
                              'Keine Einheit im Zeitraum',
                              '0',
                              '0',
                              '0',
                              '0',
                              '—',
                            ], warn: true),
                        ],
                      ),
              ),
              _Section(
                title: 'Gesundheit und Erholung (Garmin)',
                note:
                    'Tage mit einem tatsächlich gelieferten Wert. Fehlende Tage werden nirgends als 0 gezeigt. '
                    'Letzte Lieferung von Garmin: ${last == null ? 'noch keine' : '${last.day}.${last.month}. ${last.hour}:${last.minute.toString().padLeft(2, '0')}'}.',
                child: Table(
                  columnWidths: const {0: FlexColumnWidth(2.2)},
                  children: [
                    _row([
                      'Messgröße',
                      'Tage mit Wert',
                      'Letzter Wert',
                    ], header: true),
                    for (final h in status.health)
                      _row([
                        h.measure.label,
                        '${h.days} / ${status.periodDays}',
                        d(h.last),
                      ], warn: h.days < status.periodDays),
                  ],
                ),
              ),
              _Section(
                title: 'Was der Anbieter nicht liefert',
                note: status.historyDenied.isEmpty
                    ? 'Keine Ablehnung gemeldet.'
                    : 'Daten vor der Verbindung gibt Garmin nur an Apps mit dem '
                          'kostenpflichtigen Enterprise-Zugang heraus (Antwort HTTP 412 '
                          '„required HISTORICAL_DATA_EXPORT“ für die App, nicht für dein Konto). '
                          'Die XC-Verbindung läuft als Starter; neue Daten kommen normal. '
                          'Betroffen: ${status.historyDenied.map((f) => f.split(' ').first).join(', ')}. '
                          'Ältere Daten kommen über „Mit Garmin anmelden“ (Anmeldung wie in der '
                          'Garmin-Connect-App) oder den Garmin-Datenexport (ZIP) in die App.',
                child: widget.onConnect == null
                    ? const SizedBox.shrink()
                    : Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          onPressed: widget.onConnect,
                          icon: const Icon(Icons.folder_zip_outlined, size: 17),
                          label: const Text('Garmin-Historie importieren'),
                        ),
                      ),
              ),
              if (status.gaps.isNotEmpty)
                _Section(
                  title: 'Lücken im Zeitraum',
                  note: status.gaps.join('\n'),
                  child: const SizedBox.shrink(),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// A source as label–value pairs, for screens too narrow for the table.
  static Widget _block(
    String title,
    List<(String, String)> values, {
    bool warn = false,
  }) => Container(
    padding: const EdgeInsets.symmetric(vertical: 10),
    decoration: BoxDecoration(
      border: Border(bottom: BorderSide(color: _border.withValues(alpha: .7))),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(fontWeight: FontWeight.w700, color: _ink),
        ),
        const SizedBox(height: 4),
        Wrap(
          spacing: 14,
          runSpacing: 2,
          children: [
            for (final (label, value) in values)
              Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: '$label ',
                      style: TextStyle(color: _muted),
                    ),
                    TextSpan(
                      text: value,
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: warn ? _warn : _ink,
                      ),
                    ),
                  ],
                ),
                style: const TextStyle(fontSize: 13.5),
              ),
          ],
        ),
      ],
    ),
  );

  static TableRow _row(
    List<String> cells, {
    bool header = false,
    bool warn = false,
  }) => TableRow(
    decoration: BoxDecoration(
      border: Border(bottom: BorderSide(color: _border.withValues(alpha: .7))),
    ),
    children: [
      for (final (i, c) in cells.indexed)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
          child: Text(
            c,
            textAlign: i == 0 ? TextAlign.left : TextAlign.right,
            style: TextStyle(
              fontSize: header ? 12 : 13.5,
              fontWeight: header || i == 0 ? FontWeight.w700 : FontWeight.w500,
              color: header ? _muted : (warn && i > 0 ? _warn : _ink),
            ),
          ),
        ),
    ],
  );
}

class _Section extends StatelessWidget {
  const _Section({
    required this.title,
    required this.note,
    required this.child,
  });
  final String title, note;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 14),
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      color: activePalette.surface,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: _border),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: _ink,
          ),
        ),
        const SizedBox(height: 4),
        Text(note, style: TextStyle(color: _muted, height: 1.35)),
        const SizedBox(height: 8),
        child,
      ],
    ),
  );
}
