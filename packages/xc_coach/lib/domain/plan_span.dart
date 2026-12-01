/// XC-URLAUB-1 · Ein Zeitraum, der von der Trainingswoche abweicht: Urlaub,
/// Trainingslager, Reise, ein Skitag unter der Woche. Ein Eintrag mit
/// Anfang und Ende statt einzelner Tage, damit der Planer die Tage als
/// zusammenhängenden Block plant – auch über eine Wochengrenze.
///
/// Reines Dart, ohne Datenbank und ohne Oberfläche.
library;

import 'dart:convert';

import 'training_plan.dart';
import 'xc_modality.dart';

/// Was in dem Zeitraum möglich ist. Der Coach empfiehlt eine Art aus der
/// eingetragenen Zeit ([PlanSpan.recommendedKind]), der Athlet entscheidet.
enum SpanKind {
  /// Mehr Zeit als sonst: ein Trainingsblock (Trainingslager, Skiurlaub).
  block('Trainingsblock', 'Mehr Zeit: viele lockere Stunden, wenige harte'),

  /// Wenig Zeit (Reise, Familienurlaub): kurz trainieren, Form halten.
  maintain('Form halten', 'Wenig Zeit: kurz, die Intensität bleibt'),

  /// Kein Training: Erholung.
  pause('Pause', 'Kein Training: Erholung, die Woche danach steigt behutsam');

  const SpanKind(this.label, this.summary);
  final String label;
  final String summary;

  static SpanKind? of(String? key) =>
      SpanKind.values.where((k) => k.name == key).firstOrNull;
}

/// Ein Zeitraum mit seiner Art, der Zeit pro Tag und den Sportarten.
class PlanSpan {
  const PlanSpan({
    required this.id,
    required this.from,
    required this.to,
    required this.kind,
    this.minutes = 0,
    this.modalities = const {},
    this.note = '',
    this.full = false,
  });

  final String id;
  final CalendarDay from;
  final CalendarDay to;
  final SpanKind kind;

  /// Zeit pro Tag; 0 in einer Pause.
  final int minutes;

  /// Mögliche Sportarten; leer: wie in der Trainingswoche.
  final Set<XcModality> modalities;
  final String note;

  /// Trainingsblock ohne Begrenzung: die ganze eingetragene Zeit, auch über
  /// dem 1,5-Fachen des eigenen Schnitts (der Athlet entscheidet).
  final bool full;

  int get days => from.daysUntil(to) + 1;

  bool covers(CalendarDay d) => !d.isBefore(from) && !to.isBefore(d);

  /// Tag [d] als «Tag 2 von 7».
  int dayIndex(CalendarDay d) => from.daysUntil(d);

  bool get skiing => modalities.any(
    (m) => m == XcModality.skiSkating || m == XcModality.skiClassic,
  );

  /// Minuten, die der Tag dem Planer bietet: 0 in einer Pause.
  int get dayMinutes => kind == SpanKind.pause ? 0 : minutes;

  /// Die Empfehlung des Coaches aus der Zeit pro Tag: ab 1,3-mal dem
  /// eigenen Tagesschnitt ([usualDayMinutes]) mehr Zeit als sonst, bis
  /// 60 % davon wenig Zeit (Trainingspraxis). Dazwischen ist ein Block mit
  /// der eigenen Zeit der natürliche Fall.
  static SpanKind recommendedKind(int minutes, int usualDayMinutes) {
    if (minutes <= 0) return SpanKind.pause;
    if (usualDayMinutes > 0 && minutes <= usualDayMinutes * .6) {
      return SpanKind.maintain;
    }
    return SpanKind.block;
  }

  PlanSpan copyWith({
    CalendarDay? from,
    CalendarDay? to,
    SpanKind? kind,
    int? minutes,
    Set<XcModality>? modalities,
    String? note,
    bool? full,
  }) => PlanSpan(
    id: id,
    from: from ?? this.from,
    to: to ?? this.to,
    kind: kind ?? this.kind,
    minutes: minutes ?? this.minutes,
    modalities: modalities ?? this.modalities,
    note: note ?? this.note,
    full: full ?? this.full,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'from': from.key,
    'to': to.key,
    'kind': kind.name,
    'min': minutes,
    'mod': [for (final m in modalities) m.key],
    'note': note,
    if (full) 'full': true,
  };

  static PlanSpan? fromJson(Map<String, dynamic> j) {
    final kind = SpanKind.of(j['kind'] as String?);
    CalendarDay? day(Object? k) {
      try {
        return k is String ? CalendarDay.parse(k) : null;
      } on FormatException {
        return null;
      }
    }

    final from = day(j['from']);
    final to = day(j['to']);
    if (kind == null || from == null || to == null || to.isBefore(from)) {
      return null;
    }
    return PlanSpan(
      id: j['id'] as String? ?? from.key,
      from: from,
      to: to,
      kind: kind,
      minutes: j['min'] as int? ?? 0,
      modalities: {
        for (final k in (j['mod'] as List? ?? const []).cast<String>())
          ...XcModality.values.where((m) => m.key == k),
      },
      note: j['note'] as String? ?? '',
      full: j['full'] as bool? ?? false,
    );
  }

  static String encodeAll(List<PlanSpan> spans) =>
      jsonEncode([for (final s in spans) s.toJson()]);

  static List<PlanSpan> decodeAll(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      return [
        for (final j in (jsonDecode(raw) as List).cast<Map<String, dynamic>>())
          ?fromJson(j),
      ]..sort((a, b) => a.from.compareTo(b.from));
    } on Object {
      return const [];
    }
  }
}
