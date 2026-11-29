/// Das Intensitätsprofil einer Einheit (Konzept 6.2): Abschnitte als
/// Balkenfolge, Breite = Dauer, Höhe und Farbe = Zone. Wer draufschaut,
/// sieht Einlaufen, Intervalle, Pausen und Auslaufen auf einen Blick.
library;

import 'package:flutter/material.dart';

import 'training_targets.dart';
import 'xc_design.dart';

/// Ein Abschnitt des Profils: Dauer und Zone (0 = Z1 … 4 = Z5).
typedef ProfileSegment = ({int minutes, int zone, String name});

/// Die Abschnitte in zeitlicher Folge; Intervalle und Pausen wechseln sich
/// ab. Die Zone des Hauptteils folgt der Laktatvorgabe: bis 2 mmol/L
/// Grundlage (Z2), bis 4 mmol/L Schwelle (Z3), darüber Z5.
List<ProfileSegment> profileSegments(TrainingTargets t) {
  int zoneOf(TargetPhase p) {
    final name = p.name;
    if (name == 'Einrollen' || name == 'Ausrollen' || name == 'Pause') {
      return 0;
    }
    final la = p.band.lactateHigh;
    if (la == null) return name.startsWith('Intervall') ? 2 : 1;
    if (la <= 2.0) return 1;
    if (la <= 4.0) return 2;
    return 4;
  }

  final interval = t.phases.where((p) => p.name.startsWith('Intervall'));
  final pause = t.phases.where((p) => p.name == 'Pause').firstOrNull;
  final out = <ProfileSegment>[];
  for (final p in t.phases) {
    if (p.name == 'Pause') continue;
    if (interval.contains(p)) {
      for (var i = 0; i < p.repeats; i++) {
        out.add((minutes: p.minutes, zone: zoneOf(p), name: p.name));
        if (pause != null && i < p.repeats - 1 && pause.minutes > 0) {
          out.add((minutes: pause.minutes, zone: 0, name: pause.name));
        }
      }
    } else if (p.totalMinutes > 0) {
      out.add((minutes: p.totalMinutes, zone: zoneOf(p), name: p.name));
    }
  }
  return out;
}

class SessionProfile extends StatelessWidget {
  const SessionProfile({super.key, required this.targets, this.height = 44});

  final TrainingTargets targets;
  final double height;

  static const _labels = ['Z1', 'Z2', 'Z3', 'Z4', 'Z5'];

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final segments = profileSegments(targets);
    if (segments.isEmpty) return const SizedBox.shrink();
    final total = segments.fold(0, (a, s) => a + s.minutes);
    final zones = {for (final s in segments) s.zone}.toList()..sort();
    return Semantics(
      label:
          'Profil der Einheit: '
          '${segments.map((s) => '${s.name} ${s.minutes} min ${_labels[s.zone]}').join(', ')}',
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: height,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (final s in segments)
                  Expanded(
                    flex: s.minutes,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: .75),
                      child: Container(
                        height: height * (.3 + .175 * s.zone),
                        decoration: BoxDecoration(
                          color: c.zones[s.zone],
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 3),
          Row(
            children: [
              Text('0', style: XcType.small(c).copyWith(fontSize: 10.5)),
              const Spacer(),
              for (final z in zones) ...[
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: c.zones[z],
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(width: 3),
                Text(
                  _labels[z],
                  style: XcType.small(c).copyWith(fontSize: 10.5),
                ),
                const SizedBox(width: 8),
              ],
              const Spacer(),
              Text(
                '$total min',
                style: XcType.small(c).copyWith(fontSize: 10.5),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
