/// Wie oft pro Woche Stabi und Mobilisation vorgeschlagen werden, und ob
/// Maximalkraft dazukommt (Häufigkeit nach Phase, siehe
/// `strengthPerWeekBefore`).
///
/// Ohne Einstellung gilt die Plan-Vorgabe (RG01: 3× Stabi, 2× Mobilisation).
/// Eine Ausnahme für eine einzelne Woche geht der dauerhaften Einstellung
/// vor und verfällt danach von selbst.
library;

import '../../domain/training_plan.dart';

class RecoveryFrequency {
  const RecoveryFrequency({
    this.stabilityPerWeek,
    this.mobilityPerWeek,
    this.weekOverride,
    this.strength,
  });

  static const defaults = RecoveryFrequency();
  static const defaultStability = 3;
  static const defaultMobility = 2;
  static const maxPerWeek = 4;

  /// Null: Plan-Vorgabe.
  final int? stabilityPerWeek;
  final int? mobilityPerWeek;

  /// Nur für eine Kalenderwoche.
  final RecoveryWeekOverride? weekOverride;

  /// Maximalkraft im Kraftraum. Null: an (Plan-Vorgabe). Aus für Athleten
  /// ohne Kraftraum; dann bleibt es bei Stabi.
  final bool? strength;

  bool get strengthOn => strength ?? true;

  bool get isDefault =>
      stabilityPerWeek == null &&
      mobilityPerWeek == null &&
      weekOverride == null &&
      strength == null;

  int get stability => stabilityPerWeek ?? defaultStability;
  int get mobility => mobilityPerWeek ?? defaultMobility;

  /// Was in der Woche ab [weekStart] gilt.
  ({int stability, int mobility}) forWeek(CalendarDay weekStart) {
    final o = weekOverride;
    if (o != null && o.weekStart == weekStart.weekStart) {
      return (stability: o.stability, mobility: o.mobility);
    }
    return (stability: stability, mobility: mobility);
  }

  RecoveryFrequency copyWith({
    int? stabilityPerWeek,
    int? mobilityPerWeek,
    RecoveryWeekOverride? weekOverride,
    bool clearOverride = false,
    bool? strength,
  }) => RecoveryFrequency(
    stabilityPerWeek: stabilityPerWeek ?? this.stabilityPerWeek,
    mobilityPerWeek: mobilityPerWeek ?? this.mobilityPerWeek,
    weekOverride: clearOverride ? null : weekOverride ?? this.weekOverride,
    strength: strength ?? this.strength,
  );

  Map<String, Object?> toJson() => {
    'stabilityPerWeek': stabilityPerWeek,
    'mobilityPerWeek': mobilityPerWeek,
    'weekOverride': weekOverride?.toJson(),
    'strength': strength,
  };

  factory RecoveryFrequency.fromJson(Object? json) {
    if (json is! Map) return defaults;
    return RecoveryFrequency(
      stabilityPerWeek: _count(json['stabilityPerWeek']),
      mobilityPerWeek: _count(json['mobilityPerWeek']),
      weekOverride: RecoveryWeekOverride.tryFromJson(json['weekOverride']),
      strength: json['strength'] is bool ? json['strength'] as bool : null,
    );
  }
}

class RecoveryWeekOverride {
  RecoveryWeekOverride({
    required CalendarDay weekStart,
    required this.stability,
    required this.mobility,
  }) : weekStart = weekStart.weekStart;

  final CalendarDay weekStart;
  final int stability;
  final int mobility;

  Map<String, Object?> toJson() => {
    'weekStart': weekStart.key,
    'stability': stability,
    'mobility': mobility,
  };

  static RecoveryWeekOverride? tryFromJson(Object? json) {
    if (json is! Map) return null;
    final day = json['weekStart'];
    final s = _count(json['stability']);
    final m = _count(json['mobility']);
    if (day is! String || s == null || m == null) return null;
    try {
      return RecoveryWeekOverride(
        weekStart: CalendarDay.parse(day),
        stability: s,
        mobility: m,
      );
    } on FormatException {
      return null;
    }
  }
}

int? _count(Object? v) =>
    v is num ? v.toInt().clamp(0, RecoveryFrequency.maxPerWeek) : null;
