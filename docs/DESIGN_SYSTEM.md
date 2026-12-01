# Designsystem XC Ski Coach

Stand 0.15.0. Quelle: [`lib/xc_design.dart`](../lib/xc_design.dart), Theme in [`lib/main.dart`](../lib/main.dart) (`xcTheme({dark})`).

## Grundsätze

- Ruhig, sportlich, nordisch: Tannengrün und tiefes Blaugrün, warme helle Flächen, ein einziger heller Aktionston (Lindgrün) für die Hauptaktion.
- Zahlen sind groß und stehen immer mit Einheit; Erklärung und Quelle stehen klein darunter.
- Jede Farbe hat genau eine Bedeutung (siehe Datenfarben). Farbe ist nie der einzige Träger einer Aussage: Legenden, Beschriftungen und Semantics-Texte nennen den Wert.
- Fehlende Werte erscheinen als „kein Wert“ / „—“ / Lücke im Diagramm, nie als 0.

## Tokens

| Token | Werte |
|---|---|
| Abstände `Gap` | xs 4 · s 8 · m 16 · l 24 · xl 32 |
| Radien `Radii` | Karte 16 · Chip 10 · Balken 3 |
| Breakpoints (Heute) | Inhalt < 700 → 1 Spalte · < 1100 → 2 · sonst 3; Wochenstreifen < 480 → Liste · < 1000 → 4 je Zeile · sonst 7 |

## Gestaltung ab 0.25.0

- **Schrift:** Inter (SIL Open Font License, `assets/fonts/inter`, Gewichte 400–800) für App, Diagramme und Vorschau; `xcFont`. Überschriften 800 mit engerer Laufweite, Zahlen mit Tabellenziffern.
- **Seitenleiste** (`lib/app_sidebar.dart`, ab 850 px; unter 1100 px nur Symbole): Kiefern-Verlauf mit Polarlicht-Schimmer, Marke, Athlet mit Initialen und Wechsel, Navigation mit Akzentbalken, „Nächstes Rennen“ mit Countdown, Werkzeuge. Auf dem Handy bleibt die untere Leiste.
- **Flächen:** `xcSurface` – Haarlinie und weicher, zweistufiger Schatten (hell) bzw. gehobene Fläche (dunkel), Radius 18. Gilt für alle Karten, Kacheln und Analyse-Karten.
- **Dunkle Hero-Flächen:** `XcHeroSurface` – Verlauf mit Schimmer (Mein Ziel, Weg zum Ziel, Seitenleiste).
- **Karten-Symbole:** `XcIconBadge` – Symbol auf getöntem Quadrat.
- **Bedienelemente** im Theme: Kapsel-Knöpfe (gefüllt = Lindgrün, Umriss = Fläche), Umschalter mit dunkler Auswahl, Menüs, Tooltips und Snackbars einheitlich.
- **Heute-Karte:** Sportsymbol, Intensitäts-Pille, Zielwerte als farbige Kacheln (Leistung/Puls/Laktat), Aktionen unten bündig; Ziel-Karte mit kompakter Prognose-Kachel, Herleitung im Tooltip.

## Farben (`XcColors`, ThemeExtension)

| Rolle | Hell | Dunkel | Verwendung |
|---|---|---|---|
| page / surface / surfaceMuted | f4f5f0 / fff / f1f4ef | 0d1715 / 15221f / 1b2a26 | Hintergrund, Karten, Kacheln |
| hero / onHero | 123b3c / fff | 0f3130 / eef4f1 | Zielkarte |
| ink / muted / line | 172d29 / 4d625b / d5ddd7 | e6eee9 / a3b5ad / 2c3d38 | Text, Nebentext, Linien |
| accent | 15745e | 5cc3a2 | Links, Auswahl, „Heute“ |
| action / onAction | d9ef86 / 122829 | gleich | Hauptaktion („Training öffnen“) |
| ok / warn / alert | 15745e / 94560f / a3402e | 5cc3a2 / e0a64e / ef8a74 | Status, Datenqualität, hart |

### Datenfarben (überall gleich)

| Messgröße | Farbe |
|---|---|
| Puls (HF) | Orange |
| Leistung (Watt) | Blau |
| Laktat | Violett |
| Geplant | Graugrün, als Umriss |
| Sport: Ski/Ercolina · Rad · Laufen · Sonstiges | Grün · Blau · Ocker · Grau |
| HF-Zonen Z1–Z5 (Olympiatoppen 72/82/87/92 % HFmax) | hellgrün → grün → gelb → orange → rot |
| Planfarbe des Tages (`planColor`) | grün locker · blau lang (≥ 90 min) · rot intensiv · grau Ruhetag · ocker nicht geplant |

## Typografie (`XcType`)

Roboto; `title` (Seitentitel), `section` (Kartentitel), `body`, `small` (Erklärung, Quelle), `label` (Versalien, Abschnittsmarken), `figure` (große Kennzahl), `number` (Zahlen in Kacheln und Tabellen). Große Schrift (160 %) bricht um statt abzuschneiden; Kennzahlenreihen stapeln sich, wenn ein Wert nicht mehr in eine Zeile passt.

## Komponenten

| Komponente | Zweck |
|---|---|
| `XcCard` | Karte mit Symbol, Titel, Untertitel (Zeitraum · Quelle), Kennzahl mit Einheit, Inhalt, Fußnote und Detail-Link |
| `DataState` | Einheitlicher Hinweis für „keine Werte“ / „nicht kalibriert“ |
| `Legend` | Farbfeld + Text, umbrechend |
| `XcLineChart` | Zeitreihen mit echten Lücken (einzelne Werte zwischen Lücken als Punkt), runder y-Achse (`niceAxis`: 1, 2, 2,5, 5 × 10ⁿ oder eigene Schritte), verteilter Datumsachse (Tag, ab 300 Tagen Monat + Jahr), Fadenkreuz mit schwebendem Ablesefeld bei Maus-Hover, Tippen und Wischen; Semantics-Text aller Werte; nicht-negative Daten bekommen nie eine negative Achse |
| `XcLineChart` – Optionen | `format` (z. B. Rennzeit 2:36) mit `tickSteps` (Uhrzeitachse auf 5/10/15 min), `markers` (gestrichelte Referenzlinie mit Beschriftung, z. B. Form 0), `monthAxis` (Saisonvergleich nur Monate), `band` (schattierter Bereich mit Beschriftung: persönlicher Normalbereich, Platz 3 AK), `area` (Verlauf unter der Hauptlinie), echte Strichlinien für Referenzen (Zielzeit, frühere Saisons); Punkte nur bei bis zu 30 Werten, der letzte Wert immer markiert |
| `KeyFigures` | Kennzahlenleiste auf Heute: Wert mit Einheit, Bedeutung darunter, Ampelpunkt (grün im Normalbereich/auf Kurs, ocker/rot abweichend) |
| `XcBarChart` | gestapelte Wochenbalken (Plan als Umriss), runde Achse, höchstens ~5 Datumsmarken; Hover/Tippen hebt die Gruppe hervor und zeigt je Balken (`barNames`) bzw. je Segment (`segmentNames`) die Werte |
| `XcShareBar` | 100-%-Anteile (HF-Zonen) mit beschrifteten Anteilen |
| `XcLactateChart` | Laktat über Belastung: Punkte = echte Proben, monotone Kurve durch die Proben (Fritsch–Carlson, erfindet keine Spitzen oder Dellen), jüngster Test kräftig, ältere blass; 2 und 4 mmol/L gestrichelt; Schwellen als beschriftete Marken mit Wert („LT2 232“); Hover zeigt Probe mit Belastung und Laktat |
| `PhaseBar` | Ablauf einer Einheit (Einrollen, Hauptteil/Intervalle, Pausen, Ausrollen) mit Vorgabe je Abschnitt |
| Fitness, Ermüdung und Form | Last 42 T (Fitness) und 7 T (Ermüdung), darunter Form = (Fitness − Ermüdung) ÷ Fitness in % mit Aufbau-Band (−30 bis −10 %) und Einordnung nach intervals.icu |
| Intensität je Woche | locker (Z1–Z2) / mittel (Z3) / hart (Z4–Z5) / ohne Puls je Woche; Sekundenpuls, sonst ganze Einheit nach Ø-Puls (Session-Methode) |
| Weg zum Ziel (Heute) | dunkles Feld wie „Mein Ziel“: erreichbare Spanne groß, Platz 3 AK und Ziel als Kennzahlen; Rennzeit-Leiste von der Prognose nach rechts (schneller), je Hebel ein farbiges Segment (unteres Ende), schraffiert die Spanne bis zum oberen Ende, Marken für Prognose, Platz 3 AK (gestrichelt) und Ziel (Akzent); darunter eine Legende („So liest du die Leiste“: farbig = mindestens, schraffiert = zusätzlich wenn alle Hebel voll greifen, Marken) und je Hebel warum er schneller macht, Stand und Training, mit Minuten und Prozent; Urteil als Band |
| Fähigkeits-Kacheln | je Fähigkeit eine Karte: Status-Pille (Lücke/erreicht/offen), Ist groß, Fortschrittsbalken Ist ÷ Soll in der Statusfarbe, Soll, Quelle, Fußzeile „im Plan …“; 4/3/2/1 Spalten nach Breite; Schwerpunkte und fehlende Tests als Chips |
| `XcInfo` | ⓘ neben Titeln: Methode, Quelle und Lesehilfe auf Hover/Tippen statt Fußnote; `XcCard.source` erscheint so |
| `PaletteScope` / `activePalette` | hält die Palette für Painter und ältere Helfer ohne `BuildContext` aktuell und baut beim Wechsel hell/dunkel alles neu auf |
| `Period` | gemeinsamer Zeitraumfilter 4 Wochen / 12 Wochen / Saison (ab 1. Mai) |
| Einheit im Detail | dunkles Kennzahlenfeld; Verlaufsspuren mit gemeinsamer Zeitachse (eine Spur je Größe, ein Wert je ~3 px gemittelt, Puls in Zonenfarben, Runden als feine Senkrechte, Laktat als beschriftete Punkte, ein Ablesefeld für alle Spuren); Zonenbalken Z5→Z1 mit bpm-Grenzen; Strecke als Linie nach Pulszone ohne Kartenkacheln (Start grün, Ziel dunkel); Kennzahl-Kacheln mit ⓘ; Rundentabelle mit schnellster Runde grün und Puls in Zonenfarbe |
| `XcLactateChart` – `curve` | angepasste Beziehung aus Trainingsproben als eine Linie; Proben bleiben einzelne Punkte (keine Verbindung verstreuter Werte) |
| `DayExceptionBar` | „Urlaub & Zeiträume“ im Plan: je Zeitraum ein Chip (Notiz, Datum, Art, Zeit pro Tag), Tippen bearbeitet, × entfernt |
| `TechniqueChooser` | Umschalter Skating / Klassisch / Doppelstock; schrumpft bei großer Schrift statt zu überlaufen |
| Einstellungs-Baukasten (`lib/settings_kit.dart`) | `XcSettingsPage` (Titel, Einleitung, Abschnitte), `XcSection` (Überschrift, Fußnote, Zeilen mit Trennern), `XcSettingTile` (Symbol, Titel, aktueller Stand, Pfeil), `XcSwitchRow` (Schalter mit Wirkung auf den Plan), `XcStepperRow` (± in festen Schritten), `XcNote` (Hinweis mit Aktion). Jede Einstellungsseite – Einstellungen, Trainingswoche, Kraft, Regeln, Garmin, Datenquellen – nutzt nur diese Bausteine |

## Diagramm-Vertrag

1. Achsen auf runden Werten mit Einheit, Zeitachse mit mehreren Datumsmarken; jeder Wert per Hover/Tippen ablesbar.
2. Fehlende Messungen sind Lücken, keine Nullen.
3. Geschätzte Werte sind benannt (z. B. „≈ 147 W aus aktuellen Fahrten“), gemessene als Punkte.
4. Jede Diagrammkarte nennt Zeitraum, Methode und Quelle und führt zur Detailansicht.

## Hell / Dunkel

Umschalten in Einstellungen › App › Darstellung (Hell / Dunkel / Gerät), gespeichert als `xc.ui.theme`. Beide Modi nutzen dieselbe Theme-Basis, nur die Tokens wechseln. Die älteren Bildschirme im Paket (`GiuliaTokens`) folgen seit 0.26 ebenfalls: ihre Farben sind Getter auf `GiuliaTokens.dark`, das `PaletteScope` und `xcTheme` setzen. Dadurch gibt es keine hellen Felder mehr in der dunklen Darstellung, auch nicht in Laktat-, Ziel- und Importansichten.
