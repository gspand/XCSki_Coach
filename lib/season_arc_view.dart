/// XC-SAISON-1 · Der Saisonbogen im Plan: Blöcke bis zum Ziel als Band,
/// die aktuelle Woche markiert, darunter wozu sie dient.
library;

import 'package:flutter/material.dart';
import 'package:xc_coach/app/season_arc.dart';
import 'package:xc_coach/domain/training_plan.dart';

import 'xc_design.dart';

/// Farbe eines Blockschwerpunkts (hell und dunkel aus den Tokens).
Color focusColor(BlockFocus f, XcColors c) => switch (f) {
  BlockFocus.threshold => c.alert,
  BlockFocus.specific => c.power,
  BlockFocus.base => c.accent,
  BlockFocus.deload => c.planned,
  BlockFocus.taper => c.ok,
  BlockFocus.entry => c.planned,
  BlockFocus.open => c.accent,
};

class SeasonArcStrip extends StatelessWidget {
  const SeasonArcStrip({super.key, required this.arc, required this.today});

  final SeasonArc arc;
  final CalendarDay today;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    if (arc.blocks.isEmpty) return const SizedBox.shrink();
    final current = arc.blockOf(today);
    final toRace = arc.raceDay == null
        ? null
        : (today.daysUntil(arc.raceDay!) / 7).ceil();
    String date(CalendarDay d) => '${d.day}.${d.month}.';
    return Container(
      key: const Key('season-arc'),
      decoration: xcSurface(c, radius: Radii.card),
      padding: const EdgeInsets.all(Gap.m),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: Gap.m,
            runSpacing: Gap.xs,
            crossAxisAlignment: WrapCrossAlignment.end,
            children: [
              Text('Saisonbogen', style: XcType.section(c)),
              Text(
                arc.goalName == null || arc.raceDay == null
                    ? 'Die nächsten ${arc.weeks.length} Wochen'
                    : '${arc.goalName} am ${date(arc.raceDay!)}'
                          '${toRace == null || toRace <= 0 ? '' : ' · noch $toRace Wochen'}',
                style: XcType.small(c),
              ),
            ],
          ),
          const SizedBox(height: Gap.s),
          // One segment per block, as wide as its weeks.
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Row(
              children: [
                for (final b in arc.blocks)
                  Expanded(
                    flex: b.weeks.length,
                    child: Container(
                      key: Key('season-block-${b.index}'),
                      height: 30,
                      margin: const EdgeInsets.only(right: 2),
                      alignment: Alignment.center,
                      color: focusColor(
                        b.focus,
                        c,
                      ).withValues(alpha: b == current ? 1 : .45),
                      child: Text(
                        '${b.weeks.length}',
                        style: XcType.small(c).copyWith(
                          color: c.onAction,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: Gap.s),
          for (final b in arc.blocks)
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 10,
                    height: 10,
                    margin: const EdgeInsets.only(top: 4, right: Gap.s),
                    decoration: BoxDecoration(
                      color: focusColor(b.focus, c),
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      '${b.title} · ${date(b.start)}–${date(b.end)} · '
                      '${b.weeks.length} ${b.weeks.length == 1 ? 'Woche' : 'Wochen'}'
                      '${b.weeks.any((w) => w.focus == BlockFocus.deload) ? ', mit Entlastung' : ''}',
                      style: XcType.small(c).copyWith(
                        fontWeight: b == current
                            ? FontWeight.w700
                            : FontWeight.w400,
                        color: b == current ? c.ink : c.muted,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (arc.purposeOf(today) case final purpose?) ...[
            const SizedBox(height: Gap.s),
            Text(
              purpose,
              key: const Key('season-purpose'),
              style: XcType.body(c),
            ),
          ],
          const SizedBox(height: Gap.xs),
          Text(
            'Bis zum Plan sind es die geplanten Wochen, danach die Prognose bei '
            'deinen Einstellungen. Jede Einheit, HRV und jeder Test rechnen '
            'den Bogen neu.',
            style: XcType.small(c),
          ),
        ],
      ),
    );
  }
}
