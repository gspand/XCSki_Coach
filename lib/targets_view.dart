/// The targets table of a session: one row per section with power, heart
/// rate and lactate, then steering, deviations, source and calibration.
/// Today, plan, calendar and coach detail show the same stored values.
library;

import 'package:flutter/material.dart';

import 'session_profile.dart';
import 'xc_design.dart';

import 'training_targets.dart';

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
  final main = t.mainPhase;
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
    this.showBasis = true,
  });
  final TrainingTargets targets;
  final bool framed;

  /// Sources and calibration; the plan shows them in its own basis block.
  final bool showBasis;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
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
                  color: color ?? c.ink,
                ),
              ),
            );
        // Intervall und Pause als ein Block im Wechsel, in der Reihenfolge,
        // in der man sie macht.
        final mainPhase = t.mainPhase;
        final rows = [
          for (final b in targetBlocks(t.phases)) ...[
            (
              b.rest == null
                  ? '${b.phase.name} · ${b.repeats > 1 ? '${b.repeats} × ' : ''}${b.phase.durationLabel}'
                  : '${b.repeats} × im Wechsel: ${b.phase.name} · ${b.phase.durationLabel}',
              b.phase,
              identical(b.phase, mainPhase),
            ),
            if (b.rest case final r?)
              ('  danach Pause · ${r.durationLabel}', r, false),
          ],
        ];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.tune, size: 18, color: c.ok),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Vorgaben · ${t.totalMinutes} min',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: c.ink,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            SessionProfile(targets: t),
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
                          color: c.ink,
                        ),
                      ),
                      Text(
                        [
                          if (hasPower) bandPower(p.band),
                          bandHeart(p.band),
                          if (hasLactate) bandLactate(p.band),
                        ].join(' · '),
                        style: TextStyle(
                          color: main ? c.ok : c.muted,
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
                    decoration: BoxDecoration(
                      border: Border(bottom: BorderSide(color: c.line)),
                    ),
                    children: [
                      cell('Abschnitt', color: c.muted),
                      if (hasPower) cell('Leistung', color: c.muted),
                      cell('Puls', color: c.muted),
                      if (hasLactate) cell('Laktat', color: c.muted),
                    ],
                  ),
                  for (final (label, p, main) in rows)
                    TableRow(
                      decoration: BoxDecoration(
                        color: main ? c.accent.withValues(alpha: .08) : null,
                      ),
                      children: [
                        cell(label, strong: main),
                        if (hasPower)
                          cell(
                            bandPower(p.band),
                            strong: main,
                            color: main ? c.ok : null,
                          ),
                        cell(bandHeart(p.band), strong: main),
                        if (hasLactate) cell(bandLactate(p.band), strong: main),
                      ],
                    ),
                ],
              ),
            const SizedBox(height: 14),
            SectionLabel('So steuerst du', Icons.route_outlined, c),
            Text(
              t.steering,
              style: TextStyle(fontWeight: FontWeight.w700, color: c.ink),
            ),
            for (final d in t.deviations)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Text('• $d', style: TextStyle(color: c.ink)),
              ),
            const SizedBox(height: 14),
            LactatePanel(targets: t),
            if (showBasis) ...[
              const SizedBox(height: 14),
              SectionLabel(
                'Worauf die Werte beruhen',
                Icons.dataset_outlined,
                c,
              ),
              for (final s in t.sources)
                Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Text(
                    s,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: c.muted,
                      height: 1.35,
                    ),
                  ),
                ),
              if (t.calibration != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    'Nächster Schritt: ${t.calibration}',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: c.warn,
                      height: 1.35,
                    ),
                  ),
                ),
            ],
          ],
        );
      },
    );
    if (!framed) return content;
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      decoration: xcSurface(c, radius: 18),
      child: content,
    );
  }
}

class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, this.icon, this.c);
  final String text;
  final IconData icon;
  final XcColors c;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Row(
      children: [
        Icon(icon, size: 16, color: c.accent),
        const SizedBox(width: 6),
        Flexible(child: Text(text.toUpperCase(), style: XcType.label(c))),
      ],
    ),
  );
}

/// Lactate: measure yes / optional / no, why, when, and what to do when the
/// value is above or below the target.
class LactatePanel extends StatelessWidget {
  const LactatePanel({super.key, required this.targets});
  final TrainingTargets targets;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final t = targets;
    final main = t.mainPhase;
    final band = main?.band;
    final hasBand = band?.lactateLow != null || band?.lactateHigh != null;
    // Plans stored before 0.31 have no advice; their check text still helps.
    final a =
        t.lactate ??
        (t.lactateCheck == null
            ? null
            : LactateAdvice(
                measure: 'optional',
                why: '',
                when: t.lactateCheck,
              ));
    if (a == null) return const SizedBox.shrink();
    final (label, color) = switch (a.measure) {
      'ja' => ('Ja, messen', c.lactate),
      'nein' => ('Nicht nötig', c.muted),
      _ => ('Optional', c.accent),
    };
    Widget row(String head, String text, {Color? tone}) => Padding(
      padding: const EdgeInsets.only(top: 6),
      child: LayoutBuilder(
        builder: (context, box) {
          final h = Text(
            head,
            style: TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: 13,
              color: tone ?? c.ink,
            ),
          );
          final body = Text(
            text,
            style: TextStyle(fontSize: 13, color: c.ink, height: 1.35),
          );
          if (box.maxWidth < 420) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [h, body],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: 108, child: h),
              Expanded(child: body),
            ],
          );
        },
      ),
    );
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: c.lactate.withValues(alpha: .06),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: c.lactate.withValues(alpha: .25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.water_drop_outlined, size: 16, color: c.lactate),
                  const SizedBox(width: 6),
                  Text('LAKTAT', style: XcType.label(c)),
                ],
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: .14),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: color,
                  ),
                ),
              ),
              if (hasBand)
                Text(
                  'Ziel ${bandLactate(band!)}',
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 13.5,
                    color: c.lactate,
                  ),
                ),
            ],
          ),
          if (a.why.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                a.why,
                style: TextStyle(fontSize: 13, color: c.muted, height: 1.35),
              ),
            ),
          if (a.measure != 'nein' && a.when != null) row('Wann', a.when!),
          if (a.measure != 'nein' && a.ifHigh != null)
            row('Zu hoch', a.ifHigh!, tone: c.alert),
          if (a.measure != 'nein' && a.ifLow != null)
            row('Zu niedrig', a.ifLow!, tone: c.power),
        ],
      ),
    );
  }
}
