/// Ski sessions that old watches stored as «Sonstiges» (XC-UHR-2).
///
/// Older Garmin watches without a ski profile record every cross-country
/// session as "other". The app never relabels them on its own: it proposes
/// likely ski sessions with plain reasons, the athlete decides, and each
/// decision is stored and sharpens later proposals (places of confirmed ski
/// sessions count for, places the athlete ruled out count against).
library;

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/xc_modality.dart';

import 'coach_store.dart';
import 'ski_technique.dart';
import 'today_home.dart' show formatMinutes;
import 'xc_design.dart';

typedef SkiCandidate = ({
  String id,
  DateTime start,
  String title,
  int minutes,
  String reason,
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

  /// The athlete confirms [ids] as ski sessions in [technique].
  void confirm(Iterable<String> ids, XcModality technique) =>
      SkiTechniqueBook(store, athlete).assign(ids, technique);

  /// The athlete says [ids] were no ski sessions; they are not proposed again.
  void dismiss(Iterable<String> ids) => store.platform.setAppState(
    key: _dismissedKey,
    value: jsonEncode({...dismissed, ...ids}.toList()..sort()),
    nowUtcUs: DateTime.now().microsecondsSinceEpoch,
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
          s.source == NormalizedSessionSource.strava ||
          s.isIndoor) {
        continue;
      }
      final reason = evaluate(
        s,
        at: at[s.id],
        skiPlaces: skiPlaces,
        noSkiPlaces: noSkiPlaces,
      );
      if (reason == null) continue;
      found.add((
        id: s.id,
        start: s.startedAtLocal,
        title: s.title,
        minutes: s.movingTimeSeconds ~/ 60,
        reason: reason,
      ));
    }
    found.sort((a, b) => b.start.compareTo(a.start));
    return found;
  }

  /// Why [s] looks like a ski session, or null when it does not.
  ///
  /// Explicit rules instead of a model, so every proposal can be explained:
  /// snow season (Nov–Apr), at least 15 minutes, a cross-country speed
  /// (6–30 km/h; walking is slower, cycling and driving faster), no
  /// downhill-skiing profile (much more descent than climb), plus points
  /// for heart rate and for the place of earlier confirmed ski sessions.
  static String? evaluate(
    NormalizedSession s, {
    (double, double)? at,
    List<(double, double)> skiPlaces = const [],
    List<(double, double)> noSkiPlaces = const [],
  }) {
    final local = s.startedAtLocal;
    if (!const {11, 12, 1, 2, 3, 4}.contains(local.month)) return null;
    if (s.movingTimeSeconds < 15 * 60) return null;
    final loss = s.elevationLossMetres ?? 0, gain = s.elevationGainMetres ?? 0;
    if (loss > 500 && loss > 3 * gain) return null; // Lift and downhill.
    var score = 0;
    final why = <String>['Winter'];
    final km = s.distanceKm;
    if (km != null && km > 0) {
      final kmh = km / (s.movingTimeSeconds / 3600);
      if (kmh < 6 || kmh > 30) return null;
      score += 2;
      why.add('${kmh.toStringAsFixed(1).replaceAll('.', ',')} km/h');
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
    return score >= 2 ? why.join(' · ') : null;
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

/// «Sieht nach Langlauf aus»: proposals the athlete confirms or rules out,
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
    final ids = [for (final f in found) f.id];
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
                  '${found.length} „Sonstiges“ ${found.length == 1 ? 'sieht' : 'sehen'} nach Langlauf aus',
                  style: XcType.section(c),
                ),
              ),
            ],
          ),
          const SizedBox(height: Gap.xs),
          Text(
            'Ältere Uhren speichern Langlauf oft als „Sonstiges“. Bitte '
            'entscheiden – erst dann zählt die Einheit als Langlauf.',
            style: XcType.small(c),
          ),
          const SizedBox(height: Gap.s),
          for (final f in found.take(8))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${f.start.day}.${f.start.month}.${f.start.year} · '
                    '${f.title} · ${formatMinutes(f.minutes)}',
                    style: XcType.small(c).copyWith(color: c.ink),
                  ),
                  Text(f.reason, style: XcType.small(c)),
                  Wrap(
                    spacing: Gap.s,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      TechniqueChooser(
                        current: null,
                        onSelected: (m) {
                          candidates.confirm([f.id], m);
                          onChanged();
                        },
                      ),
                      TextButton(
                        onPressed: () {
                          candidates.dismiss([f.id]);
                          onChanged();
                        },
                        child: const Text('Kein Langlauf'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          if (found.length > 1) ...[
            const SizedBox(height: Gap.xs),
            Wrap(
              spacing: Gap.s,
              children: [
                for (final m in snowTechniques.take(2))
                  TextButton(
                    onPressed: () {
                      candidates.confirm(ids, m);
                      onChanged();
                    },
                    child: Text(
                      'Alle ${found.length} als ${techniqueLabel(m)}',
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
