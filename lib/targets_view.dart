/// The targets table of a session: one row per section with power, heart
/// rate and lactate, then steering, deviations, source and calibration.
/// Today, plan, calendar and coach detail show the same stored values.
library;

import 'package:flutter/material.dart';

import 'training_targets.dart';

const _ink = Color(0xff172d29),
    _muted = Color(0xff526760),
    _border = Color(0xffd7dfd9),
    _green = Color(0xff15745e),
    _warn = Color(0xff9a5b13);

String _range(num? lo, num? hi, String unit, {int digits = 0}) {
  String f(num v) => digits == 0
      ? v.round().toString()
      : v.toStringAsFixed(digits).replaceFirst('.', ',');
  if (lo == null && hi == null) return '—';
  if (lo == null) return '≤ ${f(hi!)} $unit';
  if (hi == null) return '≥ ${f(lo)} $unit';
  return '${f(lo)}–${f(hi)} $unit';
}

String bandPower(TargetBand b) => _range(b.wattLow, b.wattHigh, 'W');
String bandHeart(TargetBand b) => _range(b.hrLow, b.hrHigh, 'bpm');
String bandLactate(TargetBand b) =>
    _range(b.lactateLow, b.lactateHigh, 'mmol/L', digits: 1);

/// The main section in one line, e.g. «125–145 W · 125–138 bpm · …».
String? mainTargetSummary(TrainingTargets? t) {
  if (t == null) return null;
  final main = t.phases
      .where((p) => p.name == 'Hauptteil' || p.name.startsWith('Intervall'))
      .firstOrNull;
  if (main == null) return null;
  return [
    if (main.band.wattLow != null) bandPower(main.band),
    if (main.band.hrLow != null) bandHeart(main.band),
    if (main.band.lactateHigh != null) bandLactate(main.band),
  ].join(' · ');
}

class TrainingTargetsView extends StatelessWidget {
  const TrainingTargetsView({
    super.key,
    required this.targets,
    this.framed = true,
  });
  final TrainingTargets targets;
  final bool framed;

  @override
  Widget build(BuildContext context) {
    final t = targets;
    final hasPower = t.phases.any((p) => p.band.wattLow != null);
    final hasLactate = t.phases.any((p) => p.band.lactateHigh != null);
    final content = LayoutBuilder(
      builder: (context, box) {
        final narrow = box.maxWidth < 560;
        Widget cell(String text, {bool strong = false, Color? color}) =>
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 4),
              child: Text(
                text,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: strong ? FontWeight.w700 : FontWeight.w500,
                  color: color ?? _ink,
                ),
              ),
            );
        final rows = [
          for (final p in t.phases)
            (
              '${p.name} · ${p.repeats > 1 ? '${p.repeats} × ' : ''}${p.minutes} min',
              p,
              p.name == 'Hauptteil' || p.name.startsWith('Intervall'),
            ),
        ];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.tune, size: 18, color: _green),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Vorgaben · ${t.totalMinutes} min',
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: _ink,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            if (narrow)
              for (final (label, p, main) in rows)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        style: TextStyle(
                          fontWeight: main ? FontWeight.w800 : FontWeight.w600,
                          color: _ink,
                        ),
                      ),
                      Text(
                        [
                          if (hasPower) bandPower(p.band),
                          bandHeart(p.band),
                          if (hasLactate) bandLactate(p.band),
                        ].join(' · '),
                        style: TextStyle(
                          color: main ? _green : _muted,
                          fontWeight: main ? FontWeight.w700 : FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                )
            else
              Table(
                columnWidths: const {0: FlexColumnWidth(2.2)},
                defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                children: [
                  TableRow(
                    decoration: const BoxDecoration(
                      border: Border(bottom: BorderSide(color: _border)),
                    ),
                    children: [
                      cell('Abschnitt', color: _muted),
                      if (hasPower) cell('Leistung', color: _muted),
                      cell('Puls', color: _muted),
                      if (hasLactate) cell('Laktat', color: _muted),
                    ],
                  ),
                  for (final (label, p, main) in rows)
                    TableRow(
                      decoration: BoxDecoration(
                        color: main ? const Color(0xfff0f6ec) : null,
                      ),
                      children: [
                        cell(label, strong: main),
                        if (hasPower)
                          cell(
                            bandPower(p.band),
                            strong: main,
                            color: main ? _green : null,
                          ),
                        cell(bandHeart(p.band), strong: main),
                        if (hasLactate) cell(bandLactate(p.band), strong: main),
                      ],
                    ),
                ],
              ),
            const SizedBox(height: 10),
            Text(
              t.steering,
              style: const TextStyle(fontWeight: FontWeight.w700, color: _ink),
            ),
            for (final d in t.deviations)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Text('• $d', style: const TextStyle(color: _ink)),
              ),
            if (t.lactateCheck != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  t.lactateCheck!,
                  style: const TextStyle(color: _ink),
                ),
              ),
            const SizedBox(height: 8),
            for (final s in t.sources)
              Text(
                s,
                style: const TextStyle(
                  fontSize: 12,
                  color: _muted,
                  height: 1.35,
                ),
              ),
            if (t.calibration != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  'Nächster Schritt: ${t.calibration}',
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: _warn,
                    height: 1.35,
                  ),
                ),
              ),
          ],
        );
      },
    );
    if (!framed) return content;
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _border),
      ),
      child: content,
    );
  }
}
