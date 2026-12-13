/// XC-TAUSCH-1 · Zwei Tage einer Woche tauschen («Samstags-Training mache
/// ich am Sonntag und umgekehrt», Jan, 13.12.2026).
///
/// Ein Tausch bewegt ganze Tage: Jeder Tag bekommt die Einheit, die der
/// andere zeigte, als getauscht wurde (Art, Minuten, Sportart), und die
/// Verfügbarkeit des anderen Wochentags (Zeitfenster, Sportarten, Regeln).
/// Die übrigen Tage plant der Coach darum herum neu. Die Schutzregeln
/// (Abstand harter Tage, keine Ercolina zwei Tage am Stück, kein Lauf nach
/// Lauf ohne Laufpraxis) warnen, verbieten aber nicht: Der Coach empfiehlt,
/// der Athlet entscheidet.
library;

import 'dart:convert';

import '../domain/training_plan.dart';
import '../intelligence/planning/week_composer.dart';

/// Was ein Tag beim Tausch zeigte.
class SwapPlace {
  const SwapPlace({required this.kind, required this.minutes, this.sport});

  factory SwapPlace.of(DaySlot s) =>
      SwapPlace(kind: s.kind, minutes: s.minutes, sport: s.sport);

  final SlotKind kind;
  final int minutes;
  final SlotSport? sport;

  bool get isRest => kind == SlotKind.rest || minutes <= 0;

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    'minutes': minutes,
    if (sport != null) 'sport': sport!.name,
  };

  static SwapPlace? fromJson(Object? j) {
    if (j is! Map) return null;
    final kind = SlotKind.values.where((k) => k.name == j['kind']).firstOrNull;
    if (kind == null) return null;
    return SwapPlace(
      kind: kind,
      minutes: (j['minutes'] as num?)?.toInt() ?? 0,
      sport: SlotSport.values.where((s) => s.name == j['sport']).firstOrNull,
    );
  }

  /// «Schwelle · 75 min Rollski», «Ruhetag».
  String get label => isRest
      ? 'Ruhetag'
      : '${kind.label} · $minutes min${sport == null ? '' : ' ${sport!.label}'}';
}

/// Ein Tausch zweier Tage derselben Kalenderwoche.
class DaySwap {
  DaySwap({
    required CalendarDay a,
    required CalendarDay b,
    required SwapPlace placeA,
    required SwapPlace placeB,
  }) : a = a.isBefore(b) ? a : b,
       b = a.isBefore(b) ? b : a,
       placeA = a.isBefore(b) ? placeA : placeB,
       placeB = a.isBefore(b) ? placeB : placeA;

  /// Der frühere und der spätere Tag.
  final CalendarDay a, b;

  /// Was [a] und [b] beim Tausch zeigten.
  final SwapPlace placeA, placeB;

  bool involves(CalendarDay day) => day == a || day == b;

  /// Der andere Tag des Tauschs; null, wenn [day] nicht dazugehört.
  CalendarDay? partnerOf(CalendarDay day) => day == a
      ? b
      : day == b
      ? a
      : null;

  /// Was [day] nach dem Tausch trainiert: die Einheit des anderen Tags.
  SwapPlace? placeFor(CalendarDay day) => day == a
      ? placeB
      : day == b
      ? placeA
      : null;

  Map<String, Object?> toJson() => {
    'a': a.key,
    'b': b.key,
    'placeA': placeA.toJson(),
    'placeB': placeB.toJson(),
  };

  static CalendarDay? _day(Object? v) {
    if (v is! String) return null;
    try {
      return CalendarDay.parse(v);
    } on FormatException {
      return null;
    }
  }

  static DaySwap? fromJson(Object? j) {
    if (j is! Map) return null;
    final a = _day(j['a']);
    final b = _day(j['b']);
    final pa = SwapPlace.fromJson(j['placeA']);
    final pb = SwapPlace.fromJson(j['placeB']);
    if (a == null || b == null || pa == null || pb == null || a == b) {
      return null;
    }
    return DaySwap(a: a, b: b, placeA: pa, placeB: pb);
  }

  static List<DaySwap> decodeAll(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw);
      if (list is! List) return const [];
      return [for (final j in list) ?fromJson(j)];
    } on FormatException {
      return const [];
    }
  }

  static String encodeAll(List<DaySwap> list) =>
      jsonEncode([for (final s in list) s.toJson()]);
}

/// Die Vorschau eines Tauschs: was die Tage danach zeigen und welche
/// Schutzregel er berührt.
class SwapPreview {
  const SwapPreview({
    required this.swap,
    this.blocked,
    this.warnings = const [],
  });

  final DaySwap? swap;

  /// Warum die beiden Tage nicht getauscht werden können (Vergangenheit,
  /// verschiedene Wochen, ein fester Tag); null: Tausch möglich.
  final String? blocked;

  /// Schutzregeln, die der Tausch berührt; der Athlet darf trotzdem.
  final List<String> warnings;
}
