/// Eine Zeile für Stabi oder Mobilisation im Wochenplan, mit Detailansicht.
library;

import 'package:flutter/material.dart';

import '../design_system.dart';
import '../plan/plan_view_model.dart';
import 'recovery_session_screen.dart';

class RecoveryUnitTile extends StatelessWidget {
  const RecoveryUnitTile({
    super.key,
    required this.unit,
    this.onPlan,
    this.onComplete,
  });

  final RecoveryUnitView unit;

  /// Übernimmt einen Vorschlag in den Plan.
  final VoidCallback? onPlan;

  /// Bestätigt eine geplante Einheit ohne Aufzeichnung.
  final VoidCallback? onComplete;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final status = unit.isSuggestion
        ? 'Vorschlag'
        : unit.isDone
        ? 'Erledigt'
        : unit.isSkipped
        ? 'Ausgelassen'
        : 'Geplant';
    final String? actionLabel;
    final VoidCallback? action;
    if (unit.isSuggestion && onPlan != null) {
      actionLabel = 'Einplanen';
      action = onPlan;
    } else if (unit.isOpen && onComplete != null) {
      actionLabel = 'Erledigt';
      action = onComplete;
    } else {
      actionLabel = null;
      action = null;
    }
    return InkWell(
      borderRadius: BorderRadius.circular(GiuliaTokens.radiusM),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => RecoverySessionScreen(
            session: unit.session,
            reason: unit.reason,
            statusLabel: status,
            actionLabel: actionLabel,
            onAction: action,
          ),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              unit.isDone ? Icons.check_circle : recoveryIcon(unit.kind),
              size: 20,
              color: unit.isSuggestion
                  ? GiuliaTokens.textMuted
                  : GiuliaTokens.accent,
            ),
            const SizedBox(width: GiuliaTokens.spacingS),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    unit.title,
                    style: text.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    '$status · ca. ${unit.session.minutes} min · '
                    '${unit.session.exercises.length} Übungen',
                    style: text.bodySmall?.copyWith(
                      color: GiuliaTokens.textSecondary,
                    ),
                  ),
                  if (unit.reason != null)
                    Text(
                      unit.reason!,
                      style: text.bodySmall?.copyWith(
                        color: GiuliaTokens.textMuted,
                      ),
                    ),
                ],
              ),
            ),
            if (action != null)
              TextButton(onPressed: action, child: Text(actionLabel!)),
          ],
        ),
      ),
    );
  }
}
