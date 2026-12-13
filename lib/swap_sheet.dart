/// XC-TAUSCH-1 · «Tag tauschen»: zwei Tage einer Woche tauschen ihre
/// Einheiten (Jan, 13.12.2026: «Samstags-Training mach ich Sonntag und
/// umgekehrt»). Der Coach zeigt vorher, was danach im Plan steht und welche
/// Schutzregel der Tausch berührt; tauschen darf der Athlet trotzdem.
library;

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:xc_coach/app/canonical_today.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/ui/sheet.dart';

import 'coach_plan.dart';
import 'coach_store.dart';
import 'today_home.dart';
import 'xc_design.dart';

/// Opens the swap sheet for [day]; true when the plan changed.
Future<bool> showSwapDays(
  BuildContext context, {
  required CoachStore store,
  required String athlete,
  required CalendarDay day,
}) async {
  final changed = await showXcSheet<bool>(
    context: context,
    builder: (context) =>
        SwapDaysSheet(store: store, athlete: athlete, day: day),
  );
  return changed ?? false;
}

String _short(CalendarDay d) =>
    '${weekdayOf(d).substring(0, 2)} ${d.day}.${d.month}.';

String _planLabel(PlanDay? d) => d == null
    ? 'nicht im Plan'
    : d.isRest || d.minutes <= 0
    ? 'Ruhetag'
    : '${d.title} · ${formatMinutes(d.minutes)}';

class SwapDaysSheet extends StatefulWidget {
  const SwapDaysSheet({
    super.key,
    required this.store,
    required this.athlete,
    required this.day,
  });
  final CoachStore store;
  final String athlete;
  final CalendarDay day;

  @override
  State<SwapDaysSheet> createState() => _SwapDaysSheetState();
}

class _SwapDaysSheetState extends State<SwapDaysSheet> {
  CalendarDay? partner;
  Future<SwapPreview>? preview;

  CoachStore get store => widget.store;

  void pick(CalendarDay other) => setState(() {
    partner = other;
    // The sheet opens first; the coach computes the week with the swap.
    preview = Future<SwapPreview>.delayed(
      const Duration(milliseconds: 50),
      () => store.today.swapPreview(widget.athlete, widget.day, other),
    );
  });

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final d = widget.day;
    final existing = store.swapOn(widget.athlete, d);
    final plan = {for (final p in store.plan.days(widget.athlete)) p.day: p};
    final today = CalendarDay.ofLocal(clock.now());
    final week = [
      for (var i = 0; i < 7; i++)
        if (d.weekStart.addDays(i) case final o
            when o != d && !o.isBefore(today))
          o,
    ];
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(Gap.l, 0, Gap.l, Gap.l),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Tag tauschen · ${_short(d)}',
              style: XcType.title(c).copyWith(fontSize: 26),
            ),
            const SizedBox(height: Gap.xs),
            if (existing != null) ...[
              Text(
                '${_short(d)} ist mit ${_short(existing.partnerOf(d)!)} '
                'getauscht: hier jetzt «${_planLabel(plan[d])}», dort '
                '«${_planLabel(plan[existing.partnerOf(d)!])}». Aufheben '
                'gibt beiden Tagen den Plan des Coaches zurück.',
                style: XcType.small(c),
              ),
              const SizedBox(height: Gap.m),
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.icon(
                  key: const ValueKey('swap-undo'),
                  onPressed: () {
                    store.unswap(widget.athlete, d);
                    Navigator.pop(context, true);
                  },
                  icon: const Icon(Icons.undo, size: 18),
                  label: const Text('Tausch aufheben'),
                ),
              ),
            ] else if (partner == null) ...[
              Text(
                'Hier steht «${_planLabel(plan[d])}». Mit welchem Tag dieser '
                'Woche willst du tauschen? Beide Tage bekommen die Einheit '
                'des anderen, ganz, mit Zeitfenster und Sportarten des '
                'anderen Wochentags. Die übrigen Tage plant der Coach darum '
                'herum.',
                style: XcType.small(c),
              ),
              const SizedBox(height: Gap.m),
              if (week.isEmpty)
                Text(
                  'In dieser Woche liegt kein weiterer Tag vor dir.',
                  style: XcType.small(c),
                ),
              for (final o in week)
                _DayChoice(
                  key: ValueKey('swap-with-${o.key}'),
                  day: o,
                  label: _planLabel(plan[o]),
                  blocked: store.today.swapBlocker(widget.athlete, o),
                  onTap: () => pick(o),
                ),
            ] else
              FutureBuilder<SwapPreview>(
                future: preview,
                builder: (context, snap) {
                  final p = snap.data;
                  if (p == null) {
                    return const Padding(
                      padding: EdgeInsets.symmetric(vertical: Gap.l),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                          SizedBox(width: Gap.s),
                          Flexible(
                            child: Text('Der Coach rechnet die Woche …'),
                          ),
                        ],
                      ),
                    );
                  }
                  return _Preview(
                    preview: p,
                    // What the other day shows now moves here, as shown.
                    shown: (x) => _planLabel(plan[p.swap?.partnerOf(x)]),
                    day: d,
                    partner: partner!,
                    onBack: () => setState(() {
                      partner = null;
                      preview = null;
                    }),
                    onSwap: p.swap == null
                        ? null
                        : () {
                            store.saveSwap(widget.athlete, p.swap!);
                            Navigator.pop(context, true);
                          },
                  );
                },
              ),
          ],
        ),
      ),
    );
  }
}

class _DayChoice extends StatelessWidget {
  const _DayChoice({
    super.key,
    required this.day,
    required this.label,
    required this.blocked,
    required this.onTap,
  });
  final CalendarDay day;
  final String label;
  final String? blocked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      enabled: blocked == null,
      leading: const Icon(Icons.swap_vert),
      title: Text('${weekdayOf(day)} ${day.day}.${day.month}.'),
      subtitle: Text(
        blocked ?? label,
        style: XcType.small(
          c,
        ).copyWith(color: blocked == null ? null : c.muted, fontSize: 13),
      ),
      trailing: blocked == null ? const Icon(Icons.chevron_right) : null,
      onTap: blocked == null ? onTap : null,
    );
  }
}

class _Preview extends StatelessWidget {
  const _Preview({
    required this.preview,
    required this.shown,
    required this.day,
    required this.partner,
    required this.onBack,
    required this.onSwap,
  });
  final SwapPreview preview;
  final String Function(CalendarDay) shown;
  final CalendarDay day, partner;
  final VoidCallback onBack;
  final VoidCallback? onSwap;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final s = preview.swap;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (s == null)
          Text(
            preview.blocked ?? 'Kein Tausch möglich.',
            style: XcType.small(c),
          )
        else ...[
          Text('NACH DEM TAUSCH', style: XcType.label(c)),
          const SizedBox(height: 4),
          for (final x in [day, partner]..sort((a, b) => a.compareTo(b)))
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Text('${_short(x)}: ${shown(x)}', style: XcType.body(c)),
            ),
          const SizedBox(height: Gap.s),
          if (preview.warnings.isEmpty)
            Text(
              'Der Tausch hält die Regeln des Coaches ein.',
              style: XcType.small(c).copyWith(color: c.ok),
            )
          else ...[
            Text(
              'Der Coach empfiehlt es so nicht – du kannst trotzdem tauschen:',
              style: XcType.small(c).copyWith(color: c.warn),
            ),
            for (final w in preview.warnings)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  '• $w',
                  style: XcType.small(c).copyWith(color: c.warn),
                ),
              ),
          ],
          const SizedBox(height: Gap.s),
          Text(
            'Die übrigen Tage der Woche plant der Coach neu, Wochenumfang '
            'und harte Einheiten bleiben gleich. Deine Erholungswerte am '
            'Morgen gelten weiter.',
            style: XcType.small(c).copyWith(fontSize: 12),
          ),
        ],
        const SizedBox(height: Gap.m),
        Wrap(
          spacing: Gap.s,
          children: [
            if (onSwap != null)
              FilledButton.icon(
                key: const ValueKey('swap-confirm'),
                onPressed: onSwap,
                icon: const Icon(Icons.swap_vert, size: 18),
                label: const Text('Tauschen'),
              ),
            TextButton(onPressed: onBack, child: const Text('Anderer Tag')),
          ],
        ),
      ],
    );
  }
}
