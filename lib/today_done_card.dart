/// Heute after the training: what was done, the coach's verdict in one
/// line, and the way into the full workout analysis (XC-AUSWERTUNG-1).
library;

import 'package:flutter/material.dart';
import 'package:xc_coach/domain/normalized_session.dart';

import 'coach_store.dart';
import 'plan_actual.dart';
import 'plan_evidence.dart' show sportIcon;
import 'session_analysis.dart';
import 'session_review.dart';
import 'session_review_view.dart';
import 'today_home.dart' show formatMinutes;
import 'unit_kind.dart';
import 'xc_design.dart';

class TodayDoneCard extends StatelessWidget {
  const TodayDoneCard({
    super.key,
    required this.store,
    required this.athlete,
    required this.actual,
    required this.onOpen,
  });
  final CoachStore store;
  final String athlete;

  /// Plan against done of today; has at least one unit.
  final DayPlanActual actual;
  final ValueChanged<NormalizedSession> onOpen;

  /// The longest recording of a unit stands for it.
  static NormalizedSession mainOf(TrainingUnit u) =>
      (u.records.toList()..sort(
            (a, b) => b.movingTimeSeconds.compareTo(a.movingTimeSeconds),
          ))
          .first;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final units = actual.units;
    final main = mainOf(
      (units.toList()
            ..sort((a, b) => b.movingMinutes.compareTo(a.movingMinutes)))
          .first,
    );
    final detail = SessionDetail.load(store, athlete, main);
    final review = SessionReview.of(detail);
    final tone = reviewColor(review.tone, c);
    final plan = actual.planned;
    final hr = main.internalMetrics.averageHeartRateBpm;
    final km = main.distanceKm;
    final split = review.split;
    Widget figure(String label, String value) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label.toUpperCase(),
          style: XcType.label(c).copyWith(fontSize: 10.5),
        ),
        const SizedBox(height: 2),
        Text(value, style: XcType.figure(c, size: 22)),
      ],
    );
    return Container(
      padding: const EdgeInsets.all(Gap.l - 2),
      decoration: xcSurface(c),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: Gap.s,
            runSpacing: Gap.xs,
            children: [
              Text('HEUTIGE EINHEIT', style: XcType.label(c)),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: c.ok.withValues(alpha: .12),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.check,
                      size: 14,
                      color: readableOn(c.ok, context),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      'Erledigt',
                      style: XcType.small(c).copyWith(
                        color: readableOn(c.ok, context),
                        fontWeight: FontWeight.w700,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: Gap.s + 2),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              XcIconBadge(
                sportIcon(main.modality.label),
                color: plan?.unit == null
                    ? c.accent
                    : unitColor(plan!.unit!, c),
                size: 48,
              ),
              const SizedBox(width: Gap.m - 2),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    XcFitText(
                      main.title.isEmpty ? main.modality.label : main.title,
                      style: XcType.title(c).copyWith(
                        fontSize: MediaQuery.sizeOf(context).width < 380
                            ? 21
                            : 26,
                        letterSpacing: -.8,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      plan == null || plan.isRest || plan.isUnplanned
                          ? main.modality.label
                          : 'Geplant: ${plan.title} · ${formatMinutes(plan.minutes)}',
                      style: XcType.body(
                        c,
                      ).copyWith(fontWeight: FontWeight.w500),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: Gap.m),
          Wrap(
            spacing: Gap.xl,
            runSpacing: Gap.s,
            children: [
              figure('Dauer', formatMinutes(actual.doneMinutes)),
              if (km != null && km >= .5)
                figure('Distanz', '${deNumber(km, 1)} km'),
              if (hr != null && hr > 0) figure('Puls Ø', '${hr.round()} bpm'),
              if (split != null)
                figure(
                  'Locker',
                  '${(100 * split.below / split.total).round()} %',
                ),
            ],
          ),
          const SizedBox(height: Gap.m),
          Container(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 11),
            decoration: BoxDecoration(
              color: tone.withValues(alpha: c.isDark ? .16 : .08),
              borderRadius: BorderRadius.circular(12),
              border: Border(left: BorderSide(color: tone, width: 3)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'COACH · ${review.verdict.toUpperCase()}',
                  style: XcType.label(
                    c,
                  ).copyWith(fontSize: 10.5, color: readableOn(tone, context)),
                ),
                const SizedBox(height: 3),
                Text(
                  review.headline,
                  style: XcType.small(c).copyWith(color: c.ink),
                ),
              ],
            ),
          ),
          const SizedBox(height: Gap.m + 4),
          Divider(height: 1, color: c.line),
          const SizedBox(height: Gap.m),
          Wrap(
            spacing: Gap.s,
            runSpacing: Gap.s,
            children: [
              FilledButton.icon(
                key: const ValueKey('open-analysis'),
                onPressed: () => onOpen(main),
                icon: const Icon(Icons.insights, size: 18),
                label: const Text('Auswertung öffnen'),
              ),
              for (final (i, u) in units.indexed)
                if (mainOf(u).id != main.id)
                  OutlinedButton.icon(
                    onPressed: () => onOpen(mainOf(u)),
                    icon: Icon(sportIcon(u.sport), size: 18),
                    label: Text(
                      '${i + 1}. Einheit · ${formatMinutes(u.movingMinutes)}',
                    ),
                  ),
            ],
          ),
        ],
      ),
    );
  }
}
