import 'package:flutter/material.dart';
import 'package:xc_coach/intelligence/race_forecast/race_forecast_model.dart';
import 'package:xc_coach/intelligence/race_forecast/race_forecast_repository.dart';

import 'coach_store.dart';
import 'race_estimate.dart';
import 'race_forecast_service.dart';
import 'xc_design.dart';

/// Tagesprognose mit Verlauf. Die Aktualisierung läuft nach dem ersten Frame,
/// nicht im Build; eine unveränderte Eingabe lässt die gespeicherte Zahl stehen.
class RaceForecastCard extends StatefulWidget {
  const RaceForecastCard({
    super.key,
    required this.store,
    required this.athlete,
    required this.distanceKm,
    required this.targetSeconds,
  });

  final CoachStore store;
  final String athlete;
  final double distanceKm;
  final int targetSeconds;

  @override
  State<RaceForecastCard> createState() => _RaceForecastCardState();
}

class _RaceForecastCardState extends State<RaceForecastCard> {
  List<RaceForecastSnapshot> _history = const [];

  @override
  void initState() {
    super.initState();
    _history = _load();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      RaceForecastService.refresh(
        widget.store,
        widget.athlete,
        distanceKm: widget.distanceKm,
        targetSeconds: widget.targetSeconds,
      );
      setState(() => _history = _load());
    });
  }

  List<RaceForecastSnapshot> _load() =>
      RaceForecastRepository(widget.store.db).history(widget.athlete);

  static String _statusText(ForecastStatus s) => switch (s) {
    ForecastStatus.newBasis => 'Neue Bezugseinheit eingeflossen',
    ForecastStatus.carriedForward => 'Keine neuen Daten, Wert übernommen',
    ForecastStatus.stale => 'Bezugseinheit veraltet, Unsicherheit erhöht',
  };

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    if (_history.isEmpty) {
      return XcCard(
        title: 'Rennzeitprognose',
        child: Text(
          'Noch keine rennähnliche Bezugseinheit vorhanden.',
          style: XcType.body(c),
        ),
      );
    }

    final latest = _history.last;
    final gap = latest.centralSeconds - widget.targetSeconds;
    final gapText = gap > 0
        ? '+${(gap / 60).round()} min über Ziel'
        : gap == 0
        ? 'Im Ziel'
        : '${(-gap / 60).round()} min unter Ziel';
    final tsb = latest.fatigueTsb;
    final fatigueText = tsb == null
        ? 'Ermüdung unbekannt'
        : tsb <= -30
        ? 'Deutliche Ermüdung (TSB ${tsb.round()})'
        : 'TSB ${tsb.round()}';

    final points = [
      for (final s in _history)
        (
          x: DateTime(s.day.year, s.day.month, s.day.day),
          central: s.centralSeconds / 3600,
          low: s.lowSeconds / 3600,
          high: s.highSeconds / 3600,
        ),
    ];

    return XcCard(
      title: 'Rennzeitprognose ${widget.distanceKm.round()} km',
      figure: RaceEstimate.clock(latest.centralSeconds),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Ziel ${RaceEstimate.clock(widget.targetSeconds)} · $gapText',
            style: XcType.body(c),
          ),
          Text(
            'Unsicherheit ${RaceEstimate.clock(latest.lowSeconds)} – '
            '${RaceEstimate.clock(latest.highSeconds)}',
            style: XcType.small(c),
          ),
          const SizedBox(height: Gap.s),
          XcLineChart(
            unit: 'h',
            height: 160,
            format: (v) => RaceEstimate.clock((v * 3600).round()),
            series: [
              (
                'Prognose',
                c.accent,
                [for (final p in points) (x: p.x, y: p.central)],
                false,
              ),
              (
                'Untere Grenze',
                c.muted,
                [for (final p in points) (x: p.x, y: p.low)],
                true,
              ),
              (
                'Obere Grenze',
                c.muted,
                [for (final p in points) (x: p.x, y: p.high)],
                true,
              ),
              (
                'Ziel',
                c.alert,
                [
                  for (final p in points)
                    (x: p.x, y: widget.targetSeconds / 3600),
                ],
                true,
              ),
            ],
          ),
          const SizedBox(height: Gap.s),
          Legend([
            (c.accent, 'Prognose', false),
            (c.muted, 'Unsicherheit', true),
            (c.alert, 'Ziel', true),
          ]),
          const SizedBox(height: Gap.s),
          Text(_statusText(latest.status), style: XcType.small(c)),
          Text(fatigueText, style: XcType.small(c)),
        ],
      ),
    );
  }
}
