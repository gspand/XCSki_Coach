/// XC-ERCOLINA-KALIB-1 · Kalibrierstand der Ercolina-Leistung je Firmware.
///
/// Die Leistung entsteht in der Sensor-Firmware aus Schwungrad, Bremskennfeld
/// und Rückholgummi. Ob eine Einheit absolute Watt liefert, hängt deshalb an
/// der Firmware, mit der sie aufgezeichnet wurde, nicht an einem Datum oder an
/// einem bestimmten Gerät. Jede Ercolina mit dieser Firmware ist gleich
/// kalibriert; die Firmware-Version liegt in jeder Einheit im
/// Sensor-Snapshot.
///
/// Referenz: Abgleich der Arbeit je Zug mit einer Kraftmessdose am Seil
/// (Tindeq Progressor), Firmware 0.23.41 (Trägheitsmoment 0,0025 kg·m²,
/// gemessenes Gummi-Modell). Ergebnis an der linken Seite: systematische
/// Abweichung im Median unter 1 %, Summe einer Einheit unter 1 %, einzelner
/// Zug in 95 % der Fälle innerhalb von etwa ±6 %. Die rechte Seite ist nur über
/// das Bremskennfeld abgeglichen, Sprints über 500 rad/s sind kaum belegt,
/// andere Ercolina-Typen nutzen dieselbe Kennlinie ungeprüft.
///
/// Ältere Firmware rechnete mit anderen Konstanten (bis 0.23.35 rund 15–20 %
/// zu hoch, 0.23.36–0.23.40 rund 4 % zu tief). Diese Einheiten bleiben im
/// Trainingsbuch, belegen aber keine Schwelle und keinen Leistungsvergleich.
library;

/// Erste Firmware mit referenzgeprüfter Leistung.
const String ercolinaCalibratedSinceFirmware = '0.23.41';

/// Ob eine mit [firmwareVersion] aufgezeichnete Einheit absolute,
/// untereinander vergleichbare Watt liefert.
bool ercolinaPowerCalibrated(String? firmwareVersion) {
  final version = _parse(firmwareVersion);
  if (version == null) return false;
  final since = _parse(ercolinaCalibratedSinceFirmware)!;
  for (var i = 0; i < 3; i++) {
    if (version[i] != since[i]) return version[i] > since[i];
  }
  return true;
}

/// «0.23.43+0» → [0, 23, 43]; alles andere → null.
List<int>? _parse(String? version) {
  if (version == null) return null;
  final match = RegExp(r'^\s*(\d+)\.(\d+)\.(\d+)').firstMatch(version);
  if (match == null) return null;
  return [for (var i = 1; i <= 3; i++) int.parse(match.group(i)!)];
}
