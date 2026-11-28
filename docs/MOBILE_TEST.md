# XC Ski Coach auf iPhone und Android testen

## iPhone

Die IPA ist mit dem Entwicklerprofil des Teams `47ZFYYF6MP` signiert. Sie läuft nur auf Geräten, die in diesem Profil eingetragen sind; Jans iPhone 12 ist eingetragen. Das Profil ist bis Oktober 2027 gültig. Die Watch-App ist eingebettet.

1. iPhone entsperren und per Kabel an den Mac anschließen. Beim ersten Mal „Diesem Computer vertrauen“ bestätigen.
2. Auf dem iPhone den Entwicklermodus einschalten: Einstellungen › Datenschutz & Sicherheit › Entwicklermodus. Danach startet das iPhone neu.
3. Im Ordner der Testversion `./install_iphone.sh` ausführen. Das Skript installiert die App und startet sie.

Alternativ: Xcode › Window › Devices and Simulators › iPhone wählen › „+“ › IPA auswählen.

Ein weiteres iPhone muss zuerst im Apple-Developer-Konto registriert werden. Danach die IPA neu bauen (`tool/package_mobile.sh`).

## Android

Die APK läuft auf allen Android-Geräten ab Android 7, also auf ARM-Handys und auf dem Emulator. Sie ist mit dem Entwicklungsschlüssel dieses Macs signiert. Spätere Testversionen lassen sich darüber installieren, ohne dass Daten verloren gehen.

- **Per Kabel:** Am Handy die Entwickleroptionen aktivieren (7 × auf „Build-Nummer“ tippen) und USB-Debugging einschalten. Dann `./install_android.sh` ausführen.
- **Ohne Kabel:** Die APK per Mail, Quick Share oder Cloud aufs Handy schicken und öffnen. Die Installation aus dieser Quelle einmal erlauben.

## Erster Start

- „Mit leeren Profilen starten“ legt Jan und Karina an.
- Danach unter Heute › Garmin verbinden anmelden. Das Handy lädt die Garmin-Daten selbst.
- Das Archiv des Macs (rund 3 GB) wird nicht übertragen.
- Ercolina-Einheiten kommen weiterhin über die Ercolina-App bzw. den Mac.

## Geprüft

- iOS-Simulator (iPhone 17, iOS 27): Erststart, Heute, Plan und Tagebuch über `integration_test/first_start_test.dart`.
- Android-Emulator (API 35): derselbe Test, dazu die Release-APK installiert und gestartet.
- Auf echten Geräten ist die App noch nicht getestet.

## Neu bauen

```
flutter test tool/app_icon_test.dart && tool/make_icons.sh   # nur wenn sich das Icon ändert
tool/package_mobile.sh
```
