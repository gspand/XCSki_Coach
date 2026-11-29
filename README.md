# XC Ski Coach

Privater Langlauf-Coach für Jan und Karina. Flutter für Android, iPhone, iPad, macOS und Windows. Die native watchOS-Begleitapp empfängt den Tagesplan des auf dem gekoppelten iPhone gewählten Uhrenprofils. Sie zeigt Datum, Dauer, Intensität, Ablauf und Begründung an.

## Starten

Mit Flutter 3.44.8 und Dart 3.12.2 im Projektverzeichnis `flutter pub get` und beispielsweise `flutter run -d macos` ausführen. Für Windows auf einem Windows-Rechner mit Flutter und den Visual-Studio-C++-Desktoptools `flutter build windows` verwenden. Für iPhone und Watch das iOS-Workspace mit Xcode öffnen und beide Targets für das eigene Entwicklungsteam signieren.

Beim ersten Start ein vollständiges GIULIA-SQLite-Archiv auswählen oder mit zwei leeren Profilen anfangen. Der Import erstellt einen eigenen Datenbankstand. Eine bestehende Coach-Datenbank wird beim Erstimport geschützt. Daten bleiben lokal auf dem jeweiligen Gerät. Auf der Uhr wird der letzte übertragene Trainingstag mit Datum angezeigt. Die Zuordnung erfolgt im Profilmenü des iPhones.

## Training und Quellen

Heute, Plan und die Coach-Antwort auf die heutige Einheit lesen dieselbe Tagesentscheidung. Training, Wettkampfziele, Verfügbarkeit, Diagnostik und Check-ins fließen in den Langlauf-Coach ein. Über das Profilmenü lassen sich Einheiten planen, Leistungsdiagnostik öffnen und FIT-Dateien importieren. Die Rohdatei bleibt beim FIT-Import erhalten.

**Stabi** und **Mobilisation** (Blackroll und Dehnen) sind eigene Einheiten mit Übungen, Dosierung, Anleitung und dem Forschungsstand. Stabi kommt nach der Dosis der Langlaufstudie RG01 dreimal pro Woche für etwa 15 Minuten in den Plan, nie an Tagen mit intensiver Einheit. Mobilisation wird bevorzugt am Tag nach hoher Belastung vorgeschlagen. Sie verspricht Beweglichkeit und weniger Muskelschmerz, keine schnellere Erholung und keinen Verletzungsschutz (RG02, RG04–RG07). Beide Stabi-Einheiten und die Mobilisation enthalten Übungen für den unteren Rücken. Bei Langläufern erhöhen hoher Umfang und frühere Episoden das Risiko für Kreuzschmerz (RG08), regelmässiges Training senkt es allgemein (RG09). Der untere Rücken wird mobilisiert und gedehnt, aber nicht gerollt. Als dritte Stabi-Einheit gibt es das Stabilisationsprogramm aus der Trainerpraxis (elf Übungen, eine Serie, etwa 15 Minuten); die drei Stabi-Einheiten kommen der Reihe nach dran. Ein Vorschlag wird mit **Einplanen** übernommen und ohne Aufzeichnung als **Erledigt** bestätigt. Die Einheiten stehen neben dem Training des Tages und ändern die Tagesentscheidung nicht.

**Technikeinheiten** gibt es für Skating und Klassisch, je eine für den Saisonstart (Gleiten und Gewichtsverlagerung, Abstoss und Gleiten im Diagonalschritt) und eine für Gangwechsel bzw. Technikwahl nach Steigung. Jede Einheit dauert 35–60 Minuten ruhig in Z1–Z2 und hat einen Videoblock mit Rückmeldung. Die Schwerpunkte folgen Studien (XC15–XC18, TE01): Zykluslänge und Technikwahl hängen mit der Leistung zusammen, Video-Feedback verbessert Technik. Die einzelnen Übungen sind übliche Trainingspraxis und als solche gekennzeichnet, weil keine Studie Langlauf-Technikübungen direkt verglichen hat. Die Tagesentscheidung wählt sie über die Technikfamilien; im Wochenplan lassen sie sich direkt einplanen.

Unter **Plan → Monatskalender** stehen Wettkämpfe, geplante und absolvierte Einheiten je Tag. **Leistungsdiagnostik → Einzelproben** erfasst die Anzeige eines Laktatmessgeräts mit Probezeit und Stufe. **Trainingswissen → Quellen suchen** öffnet die Offline-Forschungsbibliothek.

Die Trainingsübersicht zeigt die heutige Coach-Empfehlung, die geplanten und absolvierten Minuten je Wochentag sowie das wichtigste kommende Saisonziel. Garmin-Messwerte sind nach Profil und Messtag abrufbar.

Über das Uhr-Symbol öffnet **Mit Garmin verbinden** die Kontofreigabe. Garmin liefert neue freigegebene Aktivitäten und Gesundheitsdaten über den XC-Eingang. Die App bestätigt eine Lieferung nach dem lokalen Speichern und aktualisiert die Grundlage der Tagesentscheidung. Der Server fordert historische Daten mit derselben Verbindung an. Bei einer Ablehnung durch Garmin zeigt die App den Status an. Unter **Optionaler Direktabruf** bleibt ein separater persönlicher Zugang verfügbar.

Über **Übersicht anpassen** lassen sich Karten je Profil anordnen und einblenden. **Trainingsbuch** filtert nach Quelle. **Zuletzt von Garmin** zeigt, ob die letzte Aktivität im Trainingsumfang der aktuellen Empfehlung enthalten ist. [Abnahmestand](docs/ACCEPTANCE.md) · [Funktionsmatrix](docs/FEATURE_MATRIX.md)

Die Strava-Anbindung ist bis zur fachbezogenen Partnerfreigabe gesperrt. Der FIT-Import fragt nach der direkten Bezugsquelle. Einzelheiten stehen im [Herkunftsnachweis](docs/PROVENANCE.md).

## Herkunft und Prüfung

Der Coach-Kern ist als eigenständiges Flutter-Paket unter `packages/xc_coach` enthalten. Grundlage ist der Arbeitsstand von `Documents/Giulia/giulia_training_app`, einschließlich der dort entwickelten Langlauf-Logik. Das Datenbankschema stammt aus dem GIULIA-Stand `ea0c8d329891` mit Archivversion 31. Version 32 ergänzt im XC Coach die Korrekturhistorie für manuell übernommene Laktatproben. Das Projekt benötigt beim Bauen keinen GIULIA-Checkout.

Die App-Tests laufen mit `flutter test`. Die übernommenen fachlichen Regressionstests laufen im Verzeichnis `packages/xc_coach` ebenfalls mit `flutter test`. Für den optionalen Archivtest setzen `XC_SOURCE_ARCHIVE` und `XC_NEW_ARCHIVE` die Quelldatei und einen neuen, noch unbenutzten Zielpfad. Der Test kopiert das Archiv tatsächlich, vergleicht die Tabellenbestände und berechnet eine Empfehlung für beide Profile.
