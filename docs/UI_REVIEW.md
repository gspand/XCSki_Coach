# UI-Prüfung 0.15.0

Gerendert am 27.11.2026 mit einer Kopie des Live-Archivs (`test/dashboard_preview_test.dart`, `XC_PREVIEW_ARCHIVE`) für Jan und Karina. Screenshots: `/Volumes/SkyBase-Expansion/CodexBuilds/XCSki_Coach/Screenshots-0.15.0/` (persönliche Daten, nicht im Repository).

## Geprüfte Ansichten

| Ansicht | 390 px | 390 px + 160 % Schrift | 768 px | 1440 px | Dunkel (alle Größen) |
|---|---|---|---|---|---|
| Heute | ✓ | ✓ | ✓ | ✓ | ✓ |
| Plan (14 Tage) | ✓ | ✓ | ✓ | ✓ | – |
| Tagebuch | ✓ | ✓ | ✓ | ✓ | – |
| Analyse | ✓ | ✓ | ✓ | ✓ | – |
| Kalender | ✓ | ✓ | ✓ | ✓ | – |
| Datenstand | ✓ | ✓ | ✓ | ✓ | – |

Fälle mit echten Daten: Trainingstag mit Vorgaben (Jan, Rad 60 min), Intervalltag (Karina, Skating 3 × 8 min), Ruhetag im Wochenstreifen, Profil ohne Wettkampfziel und ohne Puls/HFmax (Karina), fehlende Erholungsdaten (2 von 14 Nächten), alter Laktattest (2021/22), fehlender Skating-Test, keine Krafttests.

## In dieser Runde behoben

- Dunkler Modus wurde in der Vorschau nicht angewendet; Theme-Basis vereinheitlicht (kein Mischen unterschiedlicher Textstile beim Umschalten).
- Umrandeter Button im dunklen Modus unlesbar → eigene Vordergrundfarbe.
- Dauer im Wochenstreifen im dunklen Modus zu dunkel → aufgehellt.
- Kennzahlen Leistung/Puls/Laktat brachen bei großer Schrift und schmalen Karten mitten in der Zahl um → stapeln sich jetzt.
- Status-Chip wurde abgeschnitten → bricht um.
- Wochenstreifen auf dem Tablet als lange Liste → 4 Kacheln je Zeile.
- Belastungsachse zeigte −2 bei nicht-negativen Werten → Achse beginnt bei 0.
- „HFmax – bpm“ → „HFmax unbekannt“.
- Datumsmarken im Wochenbalken auf dem Handy abgeschnitten → höchstens ~5 Marken.

## Bekannte Lücken

- Ältere Detailansichten (Analyse-Cockpit, Kalender, Coach-Trainingsdetail, Diagnostik, Einstellungen) nutzen noch feste helle Farben; im dunklen Modus sind sie lesbar, aber nicht gestaltet.
- Diagramme: Auswahl per Tippen/Klick, noch keine Pfeiltasten-Navigation.
- Apple Watch und Windows nicht geprüft (nur macOS-Build).
- Offline/fehlgeschlagener Sync nur über den Datenstand-Text abgebildet, kein eigener Fehlerzustand gerendert.
- Keine Daten für Verpflegung, Ausrüstung, Technikvideos und Kraft – als fehlend ausgewiesen.
- Im Test-Renderer fehlt das Glyph „₂“ (VO₂max erscheint als Kästchen); in der App korrekt.
