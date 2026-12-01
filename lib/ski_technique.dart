/// Which technique a ski session really was (XC-UHR-1).
///
/// Many watches (e.g. Forerunner 265) only offer «Klassischer Langlauf».
/// Skating sessions then arrive as classic. When the athlete says the watch
/// cannot record skating, the Garmin type key and Garmin's automatic title
/// are no evidence for a technique: the session stays «Technik offen» until
/// the athlete assigns it. Assignments are stored apart from the session so
/// that a later re-import cannot undo them.
library;

import 'package:clock/clock.dart';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:xc_coach/domain/normalized_session_adapters.dart';
import 'package:xc_coach/domain/xc_modality.dart';

import 'coach_store.dart';
import 'today_home.dart' show formatMinutes;
import 'xc_design.dart';

/// Techniques the athlete can assign to a snow or roller ski session.
const snowTechniques = [
  XcModality.skiSkating,
  XcModality.skiClassic,
  XcModality.doublePoling,
];
const rollerTechniques = [
  XcModality.rollerSkiSkating,
  XcModality.rollerSkiClassic,
  XcModality.rollerSkiDoublePoling,
];

bool isSnowSki(XcModality m) =>
    m == XcModality.skiSkating ||
    m == XcModality.skiClassic ||
    m == XcModality.skiNordicUnknown ||
    m == XcModality.doublePoling;

bool isRollerSki(XcModality m) =>
    m == XcModality.rollerSkiSkating ||
    m == XcModality.rollerSkiClassic ||
    m == XcModality.rollerSkiDoublePoling ||
    m == XcModality.rollerSkiUnknown;

/// Short chip label of a technique.
String techniqueLabel(XcModality m) => switch (m) {
  XcModality.skiSkating || XcModality.rollerSkiSkating => 'Skating',
  XcModality.skiClassic || XcModality.rollerSkiClassic => 'Klassisch',
  XcModality.doublePoling || XcModality.rollerSkiDoublePoling => 'Doppelstock',
  _ => 'Technik offen',
};

/// Garmin names a session after its activity profile. These words are
/// the watch's, not the athlete's.
final _autoTitle = RegExp(
  r'cross country classic skiing|klassischer langlauf|langlauf klassisch|xc ski',
  caseSensitive: false,
);

/// Marks an assignment of another sport (a Garmin sport key) rather than a
/// ski technique, e.g. `sport:backcountry_skiing`.
const sportPrefix = 'sport:';

class SkiTechniqueBook {
  SkiTechniqueBook(this.store, this.athlete);
  final CoachStore store;
  final String athlete;

  String get _watchKey => 'xc.device.$athlete.skating';
  String get _overrideKey => 'xc.technique.$athlete';

  /// Can the athlete's watch record skating? null: not answered yet.
  bool? get watchRecordsSkating => switch (store.platform.appState(_watchKey)) {
    'yes' => true,
    'no' => false,
    _ => null,
  };

  void setWatchRecordsSkating(bool value) {
    _set(_watchKey, value ? 'yes' : 'no');
    apply();
  }

  /// From this day the watch records skating as classic: the day after the
  /// last session it did record as skating. Without any: all sessions.
  DateTime? get classicOnlySince {
    final last = store.db.raw
        .select(
          r'''SELECT MAX(started_at_utc_us) AS t FROM normalized_session_record
           WHERE athlete_id = ? AND source = 'garmin' AND modality = 'ski_skating'
             AND provenance = 'explicit_source_metadata' ''',
          [athlete],
        )
        .single['t'];
    if (last == null) return null;
    final d = DateTime.fromMicrosecondsSinceEpoch(last as int);
    return DateTime(d.year, d.month, d.day + 1);
  }

  Map<String, String> get overrides {
    final raw = store.platform.appState(_overrideKey);
    if (raw == null) return {};
    return (jsonDecode(raw) as Map).cast<String, String>();
  }

  /// The athlete says [ids] were [sport] (a Garmin sport key).
  void assignSport(Iterable<String> ids, String sport) {
    final map = overrides;
    for (final id in ids) {
      map[id] = '$sportPrefix$sport';
    }
    _set(_overrideKey, jsonEncode(map));
    apply();
  }

  /// The athlete assigns [technique] to the sessions [ids].
  void assign(Iterable<String> ids, XcModality technique) {
    final map = overrides;
    for (final id in ids) {
      map[id] = technique.key;
    }
    _set(_overrideKey, jsonEncode(map));
    apply();
  }

  /// Ski sessions since 2019 whose technique is open, newest first.
  List<({String id, DateTime start, String title, int minutes, bool roller})>
  open() => [
    for (final r in store.db.raw.select(
      r'''SELECT id, started_at_utc_us, title, moving_time_seconds, modality
            FROM xc_normalized_session
           WHERE athlete_id = ? AND modality IN ('ski_nordic_unknown', 'roller_ski_unknown')
             AND started_at_utc_us >= ?
           ORDER BY started_at_utc_us DESC''',
      [athlete, DateTime(2019).microsecondsSinceEpoch],
    ))
      (
        id: r['id'] as String,
        start: DateTime.fromMicrosecondsSinceEpoch(
          r['started_at_utc_us'] as int,
        ),
        title: (r['title'] as String?) ?? '',
        minutes: ((r['moving_time_seconds'] as int?) ?? 0) ~/ 60,
        roller: r['modality'] == 'roller_ski_unknown',
      ),
  ];

  /// Applies the watch rule and the athlete's assignments to the stored ski
  /// sessions. Returns the number of changed sessions.
  int apply() {
    final assigned = overrides;
    final classicOnly = watchRecordsSkating == false;
    final since = classicOnly ? classicOnlySince : null;
    final sinceUs = since?.microsecondsSinceEpoch ?? 0;
    final rows = store.db.raw.select(
      r'''SELECT id, modality, technique, provenance, title, started_at_utc_us,
                 json_extract(data_json, '$.rawMetadata.originalSportType') AS sport
            FROM normalized_session_record
           WHERE athlete_id = ? AND source IN ('garmin', 'manual')
             AND (modality LIKE 'ski%' OR modality LIKE 'roller_ski%' OR modality = 'double_poling'
                  -- «Sonstiges» of old watches the athlete confirmed as ski.
                  OR id IN (SELECT key FROM json_each(?)))''',
      [athlete, jsonEncode(assigned)],
    );
    var changed = 0;
    store.db.raw.execute('BEGIN IMMEDIATE');
    try {
      for (final r in rows) {
        final id = r['id'] as String;
        final sport = r['sport'] as String?;
        ({String m, String t, String p})? want;
        String? chosenSport;
        if (assigned[id] case final key? when key.startsWith(sportPrefix)) {
          // Another sport the athlete chose, e.g. ski touring: classified
          // like a Garmin activity of that sport, so load and statistics
          // treat it the same way.
          chosenSport = key.substring(sportPrefix.length);
          final c = EvidenceBasedModalityClassifier.classify(
            sport: chosenSport,
            title: '',
          );
          want = (
            m: c.modality.key,
            t: c.technique.key,
            p: ClassificationProvenance.manual.key,
          );
        } else if (assigned[id] case final key?) {
          final m = XcModality.values.firstWhere(
            (v) => v.key == key,
            orElse: () => XcModality.skiNordicUnknown,
          );
          want = (
            m: m.key,
            t:
                m == XcModality.doublePoling ||
                    m == XcModality.rollerSkiDoublePoling
                ? XcTechnique.doublePoling.key
                : XcTechnique.unknown.key,
            p: ClassificationProvenance.manual.key,
          );
        } else if (sport != null) {
          var title = (r['title'] as String?) ?? '';
          final base = sport.toLowerCase().replaceFirst(RegExp(r'_ws$'), '');
          if (classicOnly &&
              (base == 'cross_country_skiing' ||
                  base == 'classic_cross_country_skiing') &&
              (r['started_at_utc_us'] as int) >= sinceUs) {
            title = title.replaceAll(_autoTitle, ' ');
          }
          final c = EvidenceBasedModalityClassifier.classify(
            sport:
                classicOnly &&
                    base == 'classic_cross_country_skiing' &&
                    (r['started_at_utc_us'] as int) >= sinceUs
                ? 'cross_country_skiing'
                : sport,
            title: title,
          );
          want = (m: c.modality.key, t: c.technique.key, p: c.provenance.key);
        }
        if (want == null ||
            (want.m == r['modality'] &&
                want.t == r['technique'] &&
                want.p == r['provenance'] &&
                (chosenSport == null || chosenSport == sport))) {
          continue;
        }
        if (chosenSport != null) {
          store.db.raw.execute(
            r'''UPDATE normalized_session_record
                   SET data_json = json_set(data_json, '$.rawMetadata.originalSportType', ?)
                 WHERE id = ?''',
            [chosenSport, id],
          );
        }
        store.db.raw.execute(
          r'''UPDATE normalized_session_record
                 SET modality = ?, technique = ?, provenance = ?,
                     data_json = json_set(data_json, '$.modality', ?, '$.technique', ?, '$.classificationProvenance', ?),
                     analysis_json = CASE WHEN analysis_json IS NULL THEN NULL
                       ELSE json_set(analysis_json, '$.modality', ?, '$.technique', ?, '$.classificationProvenance', ?) END
               WHERE id = ?''',
          [
            want.m,
            want.t,
            want.p,
            want.m,
            want.t,
            want.p,
            want.m,
            want.t,
            want.p,
            id,
          ],
        );
        changed++;
      }
      store.db.raw.execute('COMMIT');
    } catch (_) {
      store.db.raw.execute('ROLLBACK');
      rethrow;
    }
    if (changed > 0) store.today.invalidate(athlete);
    return changed;
  }

  void _set(String key, String value) => store.platform.setAppState(
    key: key,
    value: value,
    nowUtcUs: clock.now().microsecondsSinceEpoch,
  );
}

/// «Kann deine Uhr Skating aufzeichnen?» – answered once per athlete.
class WatchSkatingQuestion extends StatelessWidget {
  const WatchSkatingQuestion({
    super.key,
    required this.book,
    required this.onChanged,
  });
  final SkiTechniqueBook book;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final answer = book.watchRecordsSkating;
    final since = book.classicOnlySince;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Kann deine Uhr Skating aufzeichnen?',
                style: XcType.number(c),
              ),
            ),
            XcInfo(
              'Manche Uhren (z. B. Forerunner 265) kennen nur «Klassischer '
              'Langlauf». Dann kommen auch Skating-Einheiten als klassisch an. '
              'Mit «Nein» gilt die Technik dieser Aufzeichnungen als offen, '
              'bis du sie zuordnest – der Coach rechnet nicht mit falscher Technik.',
            ),
          ],
        ),
        const SizedBox(height: 8),
        SegmentedButton<bool>(
          emptySelectionAllowed: true,
          segments: const [
            ButtonSegment(value: true, label: Text('Ja')),
            ButtonSegment(value: false, label: Text('Nein, nur klassisch')),
          ],
          selected: {?answer},
          onSelectionChanged: (s) {
            if (s.isEmpty) return;
            book.setWatchRecordsSkating(s.first);
            onChanged();
          },
        ),
        if (answer == false) ...[
          const SizedBox(height: 6),
          Text(
            since == null
                ? 'Gilt für alle Langlauf-Aufzeichnungen der Uhr.'
                : 'Gilt ab ${since.day}.${since.month}.${since.year} – am Tag '
                      'davor hat die Uhr zuletzt Skating aufgezeichnet.',
            style: XcType.small(c),
          ),
        ],
      ],
    );
  }
}

/// Banner with the open ski sessions and a one-tap assignment.
class OpenTechniqueCard extends StatelessWidget {
  const OpenTechniqueCard({
    super.key,
    required this.book,
    required this.onChanged,
  });
  final SkiTechniqueBook book;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final open = book.open();
    final unanswered = book.watchRecordsSkating == null;
    if (open.isEmpty && !unanswered) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.only(bottom: Gap.m),
      padding: const EdgeInsets.all(Gap.m),
      decoration: xcSurface(c, radius: Radii.card),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              XcIconBadge(Icons.downhill_skiing, color: c.power),
              const SizedBox(width: Gap.s),
              Expanded(
                child: Text(
                  open.isEmpty
                      ? 'Langlauf-Technik'
                      : '${open.length} Skieinheit${open.length == 1 ? '' : 'en'} ohne Technik',
                  style: XcType.section(c),
                ),
              ),
            ],
          ),
          if (unanswered) ...[
            const SizedBox(height: Gap.s),
            WatchSkatingQuestion(book: book, onChanged: onChanged),
          ],
          if (open.isNotEmpty) ...[
            const SizedBox(height: Gap.s),
            for (final s in open.take(6))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Wrap(
                  spacing: Gap.s,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SizedBox(
                      width: 260,
                      child: Text(
                        '${s.start.day}.${s.start.month}.${s.start.year} · '
                        '${s.title} · ${formatMinutes(s.minutes)}',
                        style: XcType.small(c).copyWith(color: c.ink),
                      ),
                    ),
                    TechniqueChooser(
                      current: null,
                      roller: s.roller,
                      onSelected: (m) {
                        book.assign([s.id], m);
                        onChanged();
                      },
                    ),
                  ],
                ),
              ),
            if (open.length > 1) ...[
              const SizedBox(height: Gap.xs),
              Wrap(
                spacing: Gap.s,
                children: [
                  for (final m in snowTechniques.take(2))
                    TextButton(
                      onPressed: () {
                        final ids = [
                          for (final s in open)
                            if (!s.roller) s.id,
                        ];
                        book.assign(ids, m);
                        onChanged();
                      },
                      child: Text(
                        'Alle ${open.length} als ${techniqueLabel(m)}',
                      ),
                    ),
                ],
              ),
            ],
          ],
        ],
      ),
    );
  }
}

/// Segmented choice Skating / Klassisch / Doppelstock.
class TechniqueChooser extends StatelessWidget {
  const TechniqueChooser({
    super.key,
    required this.current,
    required this.onSelected,
    this.roller = false,
  });
  final XcModality? current;
  final bool roller;
  final ValueChanged<XcModality> onSelected;

  @override
  Widget build(BuildContext context) {
    final options = roller ? rollerTechniques : snowTechniques;
    // Large text on a phone: shrink rather than overflow.
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: SegmentedButton<XcModality>(
        emptySelectionAllowed: true,
        showSelectedIcon: false,
        style: const ButtonStyle(
          visualDensity: VisualDensity.compact,
          padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 10)),
          textStyle: WidgetStatePropertyAll(
            TextStyle(
              fontFamily: xcFont,
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        segments: [
          for (final m in options)
            ButtonSegment(value: m, label: Text(techniqueLabel(m))),
        ],
        selected: {if (current != null && options.contains(current)) current!},
        onSelectionChanged: (s) {
          if (s.isNotEmpty) onSelected(s.first);
        },
      ),
    );
  }
}
