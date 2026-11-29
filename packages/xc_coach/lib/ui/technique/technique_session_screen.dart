/// Eine Technikeinheit mit allen Übungen, Hinweisen und dem Forschungsstand.
library;

import 'package:flutter/material.dart';

import '../../training/technique_focus.dart';
import '../design_system.dart';

class TechniqueSessionScreen extends StatelessWidget {
  const TechniqueSessionScreen({
    super.key,
    required this.session,
    this.actionLabel,
    this.onAction,
  });

  final TechniqueSession session;
  final String? actionLabel;

  /// Wird ausgeführt, danach schliesst die Ansicht.
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final label = text.labelSmall?.copyWith(
      fontWeight: FontWeight.bold,
      letterSpacing: 0.6,
      color: GiuliaTokens.textSecondary,
    );
    return Scaffold(
      backgroundColor: GiuliaTokens.surface0,
      appBar: AppBar(
        backgroundColor: GiuliaTokens.surface0,
        title: Text('Technik ${session.style.label}'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          Text(
            session.name,
            style: text.headlineSmall?.copyWith(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          Text(
            [
              '${session.minutes} min',
              '${session.drills.length} Übungen',
              'ruhig (Z1–Z2)',
              if (session.earlySeason) 'Saisonanfang',
            ].join(' · '),
            style: text.bodyMedium?.copyWith(color: GiuliaTokens.textSecondary),
          ),
          const SizedBox(height: GiuliaTokens.spacingM),
          Text(session.purpose, style: text.bodyLarge),
          const SizedBox(height: GiuliaTokens.spacingS),
          Text(
            session.guidance,
            style: text.bodyMedium?.copyWith(color: GiuliaTokens.textSecondary),
          ),
          const SizedBox(height: GiuliaTokens.spacingM),
          Text('WAS DIE FORSCHUNG SAGT', style: label),
          const SizedBox(height: 4),
          Text(session.evidence, style: text.bodyMedium),
          const SizedBox(height: 4),
          Text(
            'Quellen: ${session.evidenceClaimIds.map((id) => id.replaceFirst('C-', '')).join(', ')} '
            '· Trainingswissen → Quellen suchen',
            style: text.bodySmall?.copyWith(color: GiuliaTokens.textMuted),
          ),
          const SizedBox(height: GiuliaTokens.spacingL),
          Text('ABLAUF', style: label),
          const SizedBox(height: GiuliaTokens.spacingS),
          _Row(
            minutes: TechniqueSession.warmupMinutes,
            title: 'Locker einlaufen',
          ),
          for (final drill in session.drills) _DrillCard(drill: drill),
          _Row(
            minutes: TechniqueSession.cooldownMinutes,
            title: 'Locker auslaufen',
          ),
        ],
      ),
      bottomNavigationBar: onAction == null || actionLabel == null
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(GiuliaTokens.spacingM),
                child: FilledButton(
                  onPressed: () {
                    onAction!();
                    Navigator.of(context).maybePop();
                  },
                  child: Text(actionLabel!),
                ),
              ),
            ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.minutes, required this.title});
  final int minutes;
  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Text(
      '$minutes min · $title',
      style: Theme.of(context).textTheme.bodyMedium,
    ),
  );
}

class _DrillCard extends StatelessWidget {
  const _DrillCard({required this.drill});
  final TechniqueDrill drill;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: GiuliaTokens.spacingS),
      child: GiuliaPanel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${drill.minutes} min · ${drill.name}',
              style: text.titleSmall?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 2),
            Text(
              drill.cue,
              style: text.bodyMedium?.copyWith(
                color: GiuliaTokens.accent,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            Text(drill.instructions, style: text.bodyMedium),
            const SizedBox(height: 4),
            Text(
              [
                drill.basis.label,
                if (drill.claimIds.isNotEmpty)
                  drill.claimIds
                      .map((id) => id.replaceFirst('C-', ''))
                      .join(', '),
              ].join(' · '),
              style: text.bodySmall?.copyWith(color: GiuliaTokens.textMuted),
            ),
          ],
        ),
      ),
    );
  }
}
