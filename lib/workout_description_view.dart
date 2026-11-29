/// The procedure of a session: goal, warm-up, main set, intensity, pauses,
/// cool-down, material and place, and for tests how to test. Heute and the
/// plan tab show the same stored text.
library;

import 'package:flutter/material.dart';
import 'package:xc_coach/intelligence/workout_selection/workout_description.dart';

import 'targets_view.dart';
import 'xc_design.dart';

class WorkoutDescriptionView extends StatelessWidget {
  const WorkoutDescriptionView({
    super.key,
    required this.description,
    this.framed = true,
  });

  final WorkoutDescription description;
  final bool framed;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionLabel(
          description.isTest ? 'Ablauf des Tests' : 'Ablauf',
          Icons.format_list_numbered,
          c,
        ),
        for (final part in description.parts)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: '${part.label}: ',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  TextSpan(text: part.text),
                ],
              ),
              style: XcType.small(c).copyWith(color: c.ink, height: 1.35),
            ),
          ),
      ],
    );
    if (!framed) return content;
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      decoration: xcSurface(c, radius: 18),
      child: content,
    );
  }
}
