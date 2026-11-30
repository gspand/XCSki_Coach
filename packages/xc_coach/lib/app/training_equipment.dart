/// XC-GERAET-1 · Trainingsgeräte: was der Athlet zu Hause oder vor der Tür
/// hat. Ein Gerät gilt für die ganze Woche, nicht pro Wochentag – wer eine
/// Ercolina hat, hat sie jeden Tag.
///
/// Ohne eigene Angabe entscheidet die Historie: Wer in den letzten
/// [evidenceDays] Tagen auf dem Gerät trainiert hat, hat es. Die Einstellung
/// liegt pro Gerät; eine frische Installation hätte sonst die Ercolina
/// vergessen, obwohl der Coach 200 Ercolina-Einheiten kennt
/// (Jan, 30.11.2026: «warum keine Ercolina-Einheiten?»).
library;

import 'dart:convert';

import '../domain/xc_modality.dart';
import '../intelligence/planning/planning_models.dart';

enum Equipment {
  ercolina(
    'ercolina',
    'Ercolina',
    'Doppelstock-Zuggerät: Oberkörperausdauer für das Renntempo im Flachen, '
        'einmal pro Woche im Plan.',
    {XcModality.ercolinaDoublePoling},
  ),
  rollerSki(
    'rollerSki',
    'Rollski',
    'Skating und Klassisch ohne Schnee: die spezifischste Einheit, wenn kein '
        'Schnee liegt.',
    {
      XcModality.rollerSkiSkating,
      XcModality.rollerSkiClassic,
      XcModality.rollerSkiDoublePoling,
    },
  ),
  indoorBike(
    'indoorBike',
    'Rad-Rolle',
    'Rad drinnen, unabhängig vom Wetter: lockere Grundlage und Erholung.',
    {XcModality.cycling},
  );

  const Equipment(this.key, this.label, this.purpose, this.modalities);

  final String key;
  final String label;

  /// Wozu der Plan das Gerät nutzt, in einem Satz.
  final String purpose;

  /// Die Modalitäten, die das Gerät an jedem Trainingstag erlaubt.
  final Set<XcModality> modalities;

  /// Die Modalität, die in der Historie das Gerät belegt; die Rolle lässt
  /// sich von einer Ausfahrt nicht unterscheiden.
  bool provenBy(XcModality m) => switch (this) {
    Equipment.indoorBike => false,
    _ => modalities.contains(m),
  };

  static const evidenceDays = 180;

  /// Die Sportart der Wochenverfügbarkeit, die das Gerät nennt.
  TrainingModality get trainingModality => switch (this) {
    Equipment.ercolina => TrainingModality.ercolina,
    Equipment.rollerSki => TrainingModality.rollerSki,
    Equipment.indoorBike => TrainingModality.bikeIndoor,
  };
}

/// Eigene Angaben je Gerät; fehlt eine, entscheidet die Historie.
class EquipmentSettings {
  const EquipmentSettings(this.explicit);

  static String keyOf(String athleteId) => 'xc.personal.$athleteId.equipment';

  final Map<Equipment, bool> explicit;

  static EquipmentSettings decode(String? raw) {
    if (raw == null || raw.isEmpty) return const EquipmentSettings({});
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return EquipmentSettings({
        for (final e in Equipment.values)
          if (map[e.key] case final bool on) e: on,
      });
    } on FormatException {
      return const EquipmentSettings({});
    }
  }

  String encode() =>
      jsonEncode({for (final e in explicit.entries) e.key.key: e.value});

  EquipmentSettings withValue(Equipment e, bool on) =>
      EquipmentSettings({...explicit, e: on});

  /// Ob [e] da ist: die eigene Angabe, sonst [sessions] Einheiten auf dem
  /// Gerät in den letzten [Equipment.evidenceDays] Tagen.
  bool has(Equipment e, int sessions) => explicit[e] ?? sessions > 0;
}
