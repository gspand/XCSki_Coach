import 'dart:convert';

import '../../database/giulia_database.dart';

/// Maximal tolerierte moderate plus intensive Minuten eines Tages, der ohne
/// aufgezeichnete Einheit als trainingsfrei gilt (Alltagswege, Treppen).
const deviceRestDayMaxIntensityMinutes = 10;

/// Liest Tage, an denen ein Wearable getragen wurde, aber kein Training
/// stattfand, aus den Garmin-Tageszusammenfassungen (`app_state`,
/// `xc.personal.<athlete>.day.<YYYY-MM-DD>.summary`).
///
/// Bedingungen je Tag: Wellnessdaten vorhanden, keine Aktivitätsdaten und
/// höchstens [deviceRestDayMaxIntensityMinutes] moderate plus intensive
/// Minuten. Ein Tag mit vielen Intensitätsminuten ohne Einheit bleibt
/// unbekannt, weil dort vermutlich unaufgezeichnet trainiert wurde.
///
/// Die Daten gehören ausschließlich zu [athleteId]; der Schlüssel enthält die
/// Athleten-ID. Rückgabe als lokale Kalendertage.
Set<DateTime> readDeviceObservedRestDays(
  GiuliaDatabase db, {
  required String athleteId,
  required DateTime asOf,
  int lookbackDays = 120,
}) {
  final prefix = 'xc.personal.$athleteId.day.';
  final local = asOf.toLocal();
  final from = DateTime(
    local.year,
    local.month,
    local.day,
  ).subtract(Duration(days: lookbackDays));
  String key(DateTime d) =>
      '$prefix${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  final rows = db.raw.select(
    'SELECT key, value FROM app_state '
    'WHERE key >= ? AND key < ? AND key GLOB ?',
    [
      key(from),
      key(DateTime(local.year, local.month, local.day + 1)),
      '$prefix*.summary',
    ],
  );
  final days = <DateTime>{};
  for (final row in rows) {
    final k = row['key'] as String;
    final day = k.substring(prefix.length, k.length - '.summary'.length);
    final date = DateTime.tryParse(day);
    if (date == null) continue;
    final Object? decoded;
    try {
      decoded = jsonDecode(row['value'] as String);
    } on FormatException {
      continue;
    }
    if (decoded is! Map) continue;
    if (decoded['includesWellnessData'] != true) continue;
    if (decoded['includesActivityData'] == true) continue;
    final moderate = decoded['moderateIntensityMinutes'];
    final vigorous = decoded['vigorousIntensityMinutes'];
    if (moderate is! num || vigorous is! num) continue;
    if (moderate + vigorous > deviceRestDayMaxIntensityMinutes) continue;
    days.add(DateTime(date.year, date.month, date.day));
  }
  return days;
}
