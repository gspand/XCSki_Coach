/// Eine Einheit aktiver Regeneration mit allen Übungen zum Mitmachen.
library;

import 'package:flutter/material.dart';

import '../../training/active_recovery.dart';
import '../design_system.dart';

IconData recoveryIcon(RecoveryKind kind) => switch (kind) {
  RecoveryKind.mobility => Icons.self_improvement,
  RecoveryKind.stability => Icons.accessibility_new,
  RecoveryKind.strength => Icons.fitness_center,
};

class RecoverySessionScreen extends StatelessWidget {
  const RecoverySessionScreen({
    super.key,
    required this.session,
    this.reason,
    this.statusLabel,
    this.actionLabel,
    this.onAction,
  });

  final RecoverySession session;

  /// Warum diese Einheit an diesem Tag vorgeschlagen wird.
  final String? reason;
  final String? statusLabel;
  final String? actionLabel;

  /// Wird ausgeführt, danach schliesst die Ansicht.
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      backgroundColor: GiuliaTokens.surface0,
      appBar: AppBar(
        backgroundColor: GiuliaTokens.surface0,
        title: Text(session.kind.label),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          Row(
            children: [
              Icon(recoveryIcon(session.kind), color: GiuliaTokens.accent),
              const SizedBox(width: GiuliaTokens.spacingS),
              Expanded(
                child: Text(
                  session.name,
                  style: text.headlineSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            [
              'ca. ${session.minutes} min',
              '${session.exercises.length} Übungen',
              ?statusLabel,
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
          if (reason != null) ...[
            const SizedBox(height: GiuliaTokens.spacingM),
            Container(
              padding: const EdgeInsets.all(GiuliaTokens.spacingM),
              decoration: BoxDecoration(
                color: GiuliaTokens.accentSoft,
                borderRadius: BorderRadius.circular(GiuliaTokens.radiusM),
              ),
              child: Text(reason!, style: text.bodyMedium),
            ),
          ],
          const SizedBox(height: GiuliaTokens.spacingM),
          Text(
            'WAS DIE FORSCHUNG SAGT',
            style: text.labelSmall?.copyWith(
              fontWeight: FontWeight.bold,
              letterSpacing: 0.6,
              color: GiuliaTokens.textSecondary,
            ),
          ),
          const SizedBox(height: 4),
          Text(session.evidence, style: text.bodyMedium),
          const SizedBox(height: 4),
          Text(
            'Quellen: ${session.evidenceClaimIds.map((id) => id.replaceFirst('C-', '')).join(', ')} '
            '· Trainingswissen → Quellen suchen',
            style: text.bodySmall?.copyWith(color: GiuliaTokens.textMuted),
          ),
          const SizedBox(height: GiuliaTokens.spacingL),
          for (var i = 0; i < session.exercises.length; i++) ...[
            _ExerciseCard(index: i + 1, exercise: session.exercises[i]),
            const SizedBox(height: GiuliaTokens.spacingS),
          ],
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

class _ExerciseCard extends StatelessWidget {
  const _ExerciseCard({required this.index, required this.exercise});

  final int index;
  final RecoveryExercise exercise;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return GiuliaPanel(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 14,
            backgroundColor: GiuliaTokens.accentSoft,
            child: Text(
              '$index',
              style: text.labelMedium?.copyWith(
                color: GiuliaTokens.accent,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          const SizedBox(width: GiuliaTokens.spacingM),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  exercise.name,
                  style: text.titleSmall?.copyWith(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 2),
                Text(
                  exercise.dose,
                  style: text.bodyMedium?.copyWith(
                    color: GiuliaTokens.accent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  exercise.focus,
                  style: text.bodySmall?.copyWith(
                    color: GiuliaTokens.textMuted,
                  ),
                ),
                const SizedBox(height: 6),
                Text(exercise.instructions, style: text.bodyMedium),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
