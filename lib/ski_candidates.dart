/// Sessions that old watches stored as «Sonstiges» (XC-UHR-2).
///
/// Older Garmin watches without a ski profile record cross-country skiing,
/// ski touring and downhill skiing alike as "other". The app never relabels
/// them on its own: it proposes the likely sport with plain reasons, the
/// athlete decides (also any other sport), and each decision is stored and
/// sharpens later proposals (places of confirmed ski sessions count for,
/// places the athlete ruled out count against).
library;

import 'package:clock/clock.dart';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/xc_modality.dart';

import 'coach_store.dart';
import 'ski_technique.dart';
import 'today_home.dart' show formatMinutes;
import 'xc_design.dart';

/// A sport the athlete can give a «Sonstiges» session: a ski technique or
/// a Garmin sport key, classified like a Garmin activity of that sport so
/// load and statistics treat it the same way.
typedef SportPick = ({String label, XcModality? technique, String? sport});

const pickXc = (
  label: 'Langlauf',
  technique: XcModality.skiNordicUnknown,
  sport: null,
);
const pickClassic = (
  label: 'Klassisch',
  technique: XcModality.skiClassic,
  sport: null,
);
const pickSkating = (
  label: 'Skating',
  technique: XcModality.skiSkating,
  sport: null,
);
const pickTour = (
  label: 'Skitour',
  technique: null,
  sport: 'backcountry_skiing',
);
const pickAlpine = (label: 'Alpin', technique: null, sport: 'resort_skiing');

/// Shown as chips; the rest under «Andere Sportart».
const mainPicks = <SportPick>[pickClassic, pickSkating, pickTour, pickAlpine];
const morePicks = <SportPick>[
  (label: 'Doppelstock', technique: XcModality.doublePoling, sport: null),
  (label: 'Wandern', technique: null, sport: 'hiking'),
  (label: 'Schneeschuh', technique: null, sport: 'snow_shoe'),
  (label: 'Laufen', technique: null, sport: 'running'),
  (label: 'Rad', technique: null, sport: 'cycling'),
  (label: 'Kraft', technique: null, sport: 'strength_training'),
];

typedef SkiCandidate = ({
  String id,
  DateTime start,
  String title,
  int minutes,
  String reason,
  SportPick suggestion,
});

class SkiCandidates {
  SkiCandidates(this.store, this.athlete);
  final CoachStore store;
  final String athlete;

  String get _dismissedKey => 'xc.skiCandidates.dismissed.$athlete';

  /// Sessions the athlete said were no ski session.
  Set<String> get dismissed {
    final raw = store.platform.appState(_dismissedKey);
    return raw == null ? {} : (jsonDecode(raw) as List).cast<String>().toSet();
  }

  /// The athlete says [ids] were [pick].
  void confirm(Iterable<String> ids, SportPick pick) {
    final book = SkiTechniqueBook(store, athlete);
    if (pick.technique case final m?) {
      book.assign(ids, m);
    } else {
      book.assignSport(ids, pick.sport!);
    }
  }

  /// Every proposal as suggested, in one go.
  void confirmAll(List<SkiCandidate> found) {
    final groups = <SportPick, List<String>>{};
    for (final f in found) {
      (groups[f.suggestion] ??= []).add(f.id);
    }
    groups.forEach((pick, ids) => confirm(ids, pick));
  }

  /// The athlete keeps [ids] as «Sonstiges»; they are not proposed again.
  void dismiss(Iterable<String> ids) => store.platform.setAppState(
    key: _dismissedKey,
    value: jsonEncode({...dismissed, ...ids}.toList()..sort()),
    nowUtcUs: clock.now().microsecondsSinceEpoch,
  );

  /// Likely ski sessions among "other", newest first.
  List<SkiCandidate> find() {
    final all = store.storage.loadNormalizedSessions(athlete, limit: null);
    final skip = dismissed;
    final at = starts();
    final skiPlaces = [
      for (final s in all)
        if (isSnowSki(s.modality)) ?at[s.id],
    ];
    final noSkiPlaces = [
      for (final s in all)
        if (skip.contains(s.id)) ?at[s.id],
    ];
    final found = <SkiCandidate>[];
    for (final s in all) {
      if (s.modality != XcModality.other && s.modality != XcModality.unknown) {
        continue;
      }
      if (skip.contains(s.id) ||
          // Decided by the athlete already, e.g. ski touring.
          s.classificationProvenance == ClassificationProvenance.manual ||
          s.source == NormalizedSessionSource.strava ||
          s.isIndoor) {
        continue;
      }
      final hit = evaluate(
        s,
        at: at[s.id],
        skiPlaces: skiPlaces,
        noSkiPlaces: noSkiPlaces,
      );
      if (hit == null) continue;
      found.add((
        id: s.id,
        start: s.startedAtLocal,
        title: s.title,
        minutes: s.movingTimeSeconds ~/ 60,
        reason: hit.reason,
        suggestion: hit.suggestion,
      ));
    }
    found.sort((a, b) => b.start.compareTo(a.start));
    return found;
  }

  /// The likely sport of [s] and why, or null when nothing points to one.
  ///
  /// Explicit rules instead of a model, so every proposal can be explained.
  /// All need winter (Nov–May) and at least 15 minutes. Then, in order:
  /// - Alpin: much more descent than climb (over 500 m; the lift climbs).
  /// - Skitour: at least 400 m of climb at a slow pace (under 8 km/h).
  /// - Langlauf (Nov–Apr): a cross-country speed of 6–30 km/h (walking is
  ///   slower, cycling and driving faster), plus points for heart rate and
  ///   the place of earlier confirmed ski sessions; ruled-out places count
  ///   against.
  static ({String reason, SportPick suggestion})? evaluate(
    NormalizedSession s, {
    (double, double)? at,
    List<(double, double)> skiPlaces = const [],
    List<(double, double)> noSkiPlaces = const [],
  }) {
    final month = s.startedAtLocal.month;
    if (!const {11, 12, 1, 2, 3, 4, 5}.contains(month)) return null;
    if (s.movingTimeSeconds < 15 * 60) return null;
    String n(num v, [int digits = 0]) => v
        .toStringAsFixed(digits)
        .replaceAll('.', ',')
        .replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+(?!\d))'), (m) => '${m[1]}.');
    final loss = s.elevationLossMetres ?? 0, gain = s.elevationGainMetres ?? 0;
    final km = s.distanceKm;
    final kmh = km != null && km > 0 ? km / (s.movingTimeSeconds / 3600) : null;
    final pace = kmh == null ? '' : ' · ${n(kmh, 1)} km/h';
    if (loss > 500 && loss > 3 * gain) {
      return (
        reason: 'Winter · ${n(loss)} Hm bergab, ${n(gain)} bergauf (Lift)',
        suggestion: pickAlpine,
      );
    }
    if (gain >= 400 && (kmh == null || kmh < 8)) {
      return (
        reason: 'Winter · ${n(gain)} Hm bergauf$pace',
        suggestion: pickTour,
      );
    }
    if (month == 5) return null;
    var score = 0;
    final why = <String>['Winter'];
    if (kmh != null) {
      if (kmh < 6 || kmh > 30) return null;
      score += 2;
      why.add('${n(kmh, 1)} km/h');
    }
    final hr = s.internalMetrics.averageHeartRateBpm;
    if (hr != null && hr >= 110) {
      score += 1;
      why.add('Puls ${hr.round()}');
    }
    if (at != null) {
      if (skiPlaces.any((p) => distanceKm(p, at) <= 5)) {
        score += 2;
        why.add('wo du schon Langlauf hattest');
      }
      if (noSkiPlaces.any((p) => distanceKm(p, at) <= 2)) score -= 2;
    }
    return score >= 2 ? (reason: why.join(' · '), suggestion: pickXc) : null;
  }

  /// Start positions Garmin delivered with the sessions, by session id.
  /// Read from the archived record; the analysis copy leaves them out.
  Map<String, (double, double)> starts() {
    String path(String key) =>
        "json_extract(data_json, '\$.rawMetadata.garmin.$key')";
    String api(String key) =>
        "json_extract(data_json, '\$.rawMetadata.garmin.personalApi.$key')";
    final rows = store.db.raw.select(
      '''SELECT id,
                COALESCE(${path('startLatitude')}, ${path('startingLatitudeInDegree')}, ${api('startLatitude')}) AS lat,
                COALESCE(${path('startLongitude')}, ${path('startingLongitudeInDegree')}, ${api('startLongitude')}) AS lon
           FROM normalized_session_record WHERE athlete_id = ?''',
      [athlete],
    );
    return {
      for (final r in rows)
        if (r['lat'] is num &&
            r['lon'] is num &&
            (r['lat'] != 0 || r['lon'] != 0))
          r['id'] as String: (
            (r['lat'] as num).toDouble(),
            (r['lon'] as num).toDouble(),
          ),
    };
  }

  /// Great-circle distance in km.
  static double distanceKm((double, double) a, (double, double) b) {
    const r = 6371.0;
    double rad(double d) => d * math.pi / 180;
    final dLat = rad(b.$1 - a.$1), dLon = rad(b.$2 - a.$2);
    final h =
        math.pow(math.sin(dLat / 2), 2) +
        math.cos(rad(a.$1)) *
            math.cos(rad(b.$1)) *
            math.pow(math.sin(dLon / 2), 2);
    return 2 * r * math.asin(math.sqrt(h));
  }
}

/// «Sonstiges» zuordnen: proposals the athlete confirms, changes or keeps,
/// one by one or all at once.
class SkiCandidateCard extends StatelessWidget {
  const SkiCandidateCard({
    super.key,
    required this.candidates,
    required this.onChanged,
  });
  final SkiCandidates candidates;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final found = candidates.find();
    if (found.isEmpty) return const SizedBox.shrink();
    final c = XcColors.of(context);
    void pick(String id, SportPick p) {
      candidates.confirm([id], p);
      onChanged();
    }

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
                  '${found.length} „Sonstiges“ zuordnen',
                  style: XcType.section(c),
                ),
              ),
            ],
          ),
          const SizedBox(height: Gap.xs),
          Text(
            'Ältere Uhren speichern Langlauf, Skitouren und Skifahren oft als '
            '„Sonstiges“. Vorschlag prüfen und antippen – erst dann zählt die '
            'Einheit in Belastung und Statistik als diese Sportart.',
            style: XcType.small(c),
          ),
          const SizedBox(height: Gap.s),
          for (final f in found.take(8))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${f.start.day}.${f.start.month}.${f.start.year} · '
                    '${f.title} · ${formatMinutes(f.minutes)}',
                    style: XcType.small(c).copyWith(color: c.ink),
                  ),
                  Text(
                    'Vorschlag ${f.suggestion.label}: ${f.reason}',
                    style: XcType.small(c),
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      for (final p in [
                        if (f.suggestion == pickXc) pickXc,
                        ...mainPicks,
                      ])
                        ChoiceChip(
                          label: Text(p.label),
                          selected: p == f.suggestion,
                          visualDensity: VisualDensity.compact,
                          onSelected: (_) => pick(f.id, p),
                        ),
                      PopupMenuButton<SportPick>(
                        tooltip: 'Andere Sportart',
                        onSelected: (p) => pick(f.id, p),
                        itemBuilder: (_) => [
                          for (final p in morePicks)
                            PopupMenuItem(value: p, child: Text(p.label)),
                        ],
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 6,
                          ),
                          child: Text(
                            'Andere …',
                            style: XcType.small(c).copyWith(color: c.ink),
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () {
                          candidates.dismiss([f.id]);
                          onChanged();
                        },
                        child: const Text('Bleibt Sonstiges'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          if (found.length > 1) ...[
            const SizedBox(height: Gap.xs),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () {
                  candidates.confirmAll(found);
                  onChanged();
                },
                child: Text('Alle ${found.length} wie vorgeschlagen'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
