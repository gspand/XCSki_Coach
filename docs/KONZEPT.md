# XC Ski Coach – Konzept

Stand 29.11.2026. Dieses Dokument beschreibt, was die App sein soll, nach welchem Trainingsmodell sie plant, wie das geprüft wird und wie sie aussieht. Es ist die Vorgabe für alle folgenden Änderungen. Regeln mit Kennung stehen im [Register](COACH_RULES.md), die Gestaltung im [Designsystem](DESIGN_SYSTEM.md).

**Leitsatz: Öffnen. Wissen, was heute dran ist – und warum es dich zum Ziel bringt.**

## 1. Was die beste Langlauf-Trainingsapp ausmacht

Es gibt viele Apps, die Training aufzeichnen und Kurven zeigen (Garmin Connect, Strava, TrainingPeaks, intervals.icu). Es gibt wenige, die planen, und keine, die für Skilanglauf so plant wie ein guter Trainer. Ein guter Trainer tut fünf Dinge:

1. Er kennt den **Ist-Stand**: was du in den letzten Monaten wirklich trainiert hast, in welcher Sportart, wie hart, und was deine Diagnostik sagt.
2. Er kennt das **Soll**: welches Rennen, wann, in welcher Zeit, und was dieses Rennen physiologisch verlangt.
3. Er baut den **Weg** dazwischen von oben nach unten: Saison → Block → Woche → Tag. Erst stehen die Schlüsseleinheiten der Woche, dann wird aufgefüllt.
4. Er **misst nach**: Jeden Morgen entscheidet die Tagesform, ob die geplante Einheit passt; jede Woche wird verglichen, was geplant war und was passiert ist.
5. Er **erklärt** jede Einheit so, dass man sie ohne ihn durchführen kann.

Die App macht genau das, deterministisch, nachvollziehbar und mit Quellen. Keine generative KI erfindet Trainingsinhalte. Was nicht durch Studien belegt ist, heißt **Trainingspraxis**.

## 2. Befund: warum die Wochen bisher nicht stimmten

Der bisherige Planer entschied jeden Tag einzeln mit der Tagesengine und hängte dann Wochenregeln an (XC-WOCHE-1 bis -10, XC-UMFANG-1 bis -3, Verteilungsfaktor 1,5 auf drei Tage, Zwangspausen, Ausnahme für den dritten Ruhetag …). Jede Regel reparierte ein Symptom; die Woche als Ganzes hatte keinen Plan. Die Closed-Loop-Simulation (`test/audit/`) zeigt das Ergebnis für einen Jan-ähnlichen Athleten mit Ercolina, Rad und Laufen unter der Woche und Schnee am Wochenende:

```
W 1  315 min  hard 2  H45L 30L 30L 0 30L H90S 90S
W 2  320 min  hard 1  30L 30L 30L 0 H50L 90S 90S
W 5  405 min  hard 1  45L 45L 45L 0 H60R 120S 90S
```

Unter der Woche 30-Minuten-Läufe, obwohl Ercolina daheim steht; oft nur eine harte Einheit; keine Kraft; kein Rollski; harte Einheiten als Laufintervalle statt skispezifisch. Das ist kein Parameterfehler, sondern eine Folge des Aufbaus von unten nach oben: Der erste Tag der Woche nimmt sich, was er bekommt, der Rest wird verteilt, was übrig bleibt.

**Entscheidung:** Der Wochenaufbau wird ersetzt durch einen Planer von oben nach unten (Abschnitt 4). Die Tagesengine bleibt, aber sie wählt nur noch die konkrete Einheit **innerhalb** des Platzes, den der Wochenplan vorgibt, und reagiert auf die Tagesform.

## 3. Der Regelkreis

```
          ┌──────────── Soll ─────────────┐
 Ziel ──► │ Rennanforderung: Umfang,      │
          │ lange Einheit, Schwelle,      │
          │ Spezifität, Kraft             │
          └──────────────┬────────────────┘
                         ▼
 Ist ──► Saisonmodell ──► Wochenvorgabe ──► Wochenplan ──► Tag ──► Training
  ▲        (Phasen,        (Minuten, harte    (Schlüssel-     (Tagesform:   │
  │        Rampe, 3:1,     Reize, Fokus,      einheiten       HRV, Ruhepuls, │
  │        Taper)          lang, Kraft)       zuerst)         Check-in)      │
  │                                                                          │
  └──────── Wochenrückblick: Plan gegen Ist, Intensitätsverteilung ◄─────────┘
```

### 3.1 Ist – was die App über dich weiß

| Größe | Herkunft | Verwendung |
|---|---|---|
| Chronischer Wochenumfang | Mittel der letzten 4 Wochen, echte Minuten aus allen Quellen | Ausgangspunkt der Rampe (XC-UMFANG-2) |
| Umfang je Sportart, längste belegte Einheit | ganze Garmin-/Ercolina-Historie, auch Vorsaison (XC-DOSIS-SAISON) | Dosisgrenze je Sportart |
| Intensitätsverteilung | Zeit in Zonen (Sekundenpuls, sonst Session-Methode), 8 Wochen | Intensitätsfokus des Blocks (3.3) |
| Letzter harter Reiz je Art | XC-HF-3 | Abstand, Bedarf |
| Schwellen LT1/LT2 je Sportart | Stufentests, Laktat im Training (XC-LAKTAT-1–3) | Zonen in bpm/W/mmol, Formmarker |
| Tagesform | HRV-Nacht und 7-Tage-Trend, Ruhepuls, Schlaf, Check-in (XC-ERHOLUNG-2) | nur der heutige Tag |
| Eigene Reaktion | XC-REAKTION-1/2 | Abstand nach harten und langen Tagen |

### 3.2 Soll – was das Rennen verlangt

Ein 50-km-Skatingrennen dauert für Jan etwa 2:15–2:30 h und wird überwiegend zwischen LT1 und LT2 gelaufen. Daraus folgen fünf Anforderungen:

| Anforderung | Soll in der wettkampfspezifischen Phase | Grundlage |
|---|---|---|
| Wochenumfang | aus Zielzeit und Rennzeitmodell (XC-SOLL-1, Tanda 2011), Obergrenze eigenes Budget | Umfang ist der stärkste Trainingsprädiktor für Ausdauerleistung über 2 h (Tanda 2011); Weltklasse 750–950 h/Jahr (Sandbakk & Holmberg 2017) |
| Lange Einheit | einmal pro Woche, wachsend bis 70–80 % der Renndauer, auf Schnee oder Rollski | Trainingspraxis im Langdistanz-Langlauf (Torvik et al. 2021: lange Einheiten 2,5–5 h); Ermüdungsresistenz (Maunder et al. 2021) |
| Schwelle | 2 harte Einheiten pro Woche, davon mindestens eine an der Schwelle (LT2, 2,5–4 mmol/L), 25–45 min Belastungszeit | Polarisierte/pyramidale Verteilung mit ~2 harten Einheiten (Seiler & Kjerland 2006; Stöggl & Sperlich 2014; Sandbakk & Holmberg 2017); Schwellenintervalle laktatgesteuert (Casado et al. 2022) |
| Skispezifik | auf Schnee, Rollski oder Skigang so viel wie möglich; harte und lange Einheiten zuerst spezifisch | Spezifität der Bewegung: Leistung und Ökonomie sind technikabhängig (Sandbakk & Holmberg 2017; Losnegard 2019) |
| Kraft | 2 × pro Woche Maximal-/Schnellkraft Oberkörper und Rumpf, im Winter 1 × zum Erhalt | Maximalkrafttraining verbessert die Doppelstockökonomie (Østerås et al. 2002; Hoff et al. 2002) und die Leistung (Losnegard et al. 2011; Rønnestad & Mujika 2014) |

### 3.3 Intensitätsfokus aus der eigenen Verteilung

Die Intensitätsverteilung der letzten 8 Wochen (Zeit in Zonen) bestimmt, welche harten Einheiten der Block bekommt:

- **Schwellenlücke** (Zone 3–4 unter 4 % der Zeit, oder kein Schwellenreiz in 21 Tagen): In der Grundlagenphase beide harten Einheiten an der Schwelle (z. B. 4 × 8 min, 5 × 6 min, 3 × 12 min bei LT2), in der wettkampfspezifischen Phase eine Schwelle und eine VO₂max- bzw. Renntempo-Einheit. Jans Jahr: rund 95 % Zone 1 – genau dieser Fall.
- **VO₂max-Lücke** (Zone 5 unter 1 % und Schwelle vorhanden): eine VO₂max-Einheit (4 × 4 min, 5 × 4 min; Helgerud et al. 2007), eine Schwelle.
- **Ausgewogen:** abwechselnd.

Das Ziel ist eine pyramidale Verteilung mit 80–90 % locker, 5–15 % Schwelle, 2–6 % hoch (Seiler 2010; Stöggl & Sperlich 2014; Torvik et al. 2021). Die Verteilung ist eine Richtgröße für den Block, keine Tagesquote.

### 3.4 Saisonmodell – vom Ist zum Soll

Die Saison zwischen heute und dem A-Rennen wird in Wochen geteilt:

| Phase | Zeitraum | Woche |
|---|---|---|
| Grundlage und Aufbau | bis 8 Wochen vor dem Rennen | Umfang steigt, 2 harte Reize mit Fokus aus 3.3, 2 × Kraft, Technik |
| Wettkampfspezifisch | 8 bis 1,5 Wochen vor dem Rennen | lange Einheiten renn-nah, 1 Schwelle + 1 VO₂max/Renntempo, 1 × Kraft |
| Entlastung | nach drei Aufbauwochen (XC-UMFANG-3) | 65 % Umfang, 1 harter Reiz kurz, Frequenz bleibt |
| Taper | letzte 10 Tage | 55 % Umfang, Intensität bleibt (Bosquet et al. 2007) |
| Rennen, Regeneration | Renntag, 3 Tage danach | Aktivierung am Vortag, danach locker ≤ 45 min |

**Wochenumfang:** Ziel ist das Soll aus der Zielzeit. Von der echten Ausgangslage steigt der Umfang höchstens um den Faktor der Steigerungsgrenze (XC-UMFANG-2) gegenüber den vier Wochen davor. Ohne Ziel gilt das eigene Wochenbudget, sonst die Steigerung von der Ausgangslage.

### 3.5 Wochenplan von oben nach unten (Mikrozyklus)

Für jede Kalenderwoche (Montag bis Sonntag) erhält der Planer die **Wochenvorgabe** (Minuten, Zahl und Art der harten Einheiten, Ziellänge der langen Einheit, Krafteinheiten) und die **Verfügbarkeit** je Tag (Zeit, Sportarten, Schnee, fester Ruhetag, Ausnahmen, schon trainiert). Die Woche entsteht in dieser Reihenfolge:

1. **Feste Tage:** Rennen, Aktivierung, eigene Einheiten, feste Ruhetage, heute schon Trainiertes.
2. **Lange Einheit** auf dem Tag mit der meisten Zeit, Schnee zuerst, dann Rollski.
3. **Harte Einheiten** auf die Tage, die den größten Abstand zueinander und zum letzten echten harten Tag haben (mindestens zwei lockere Tage dazwischen, XC-WOCHE-1; Walther et al. 2025), mit mindestens 60 min Zeit, bevorzugt skispezifisch. Nicht am Tag vor der langen Einheit, wenn es eine Alternative gibt.
4. **Kraft** an lockeren Tagen (nie an harten Tagen oder neben einem Wettkampf, möglichst nicht vor einem harten oder langen Tag), mit drei Tagen Abstand; sie zählt als Stabi-Einheit der Woche. Weltklasse-Langläufer legen Kraft und hochintensive Ausdauer selten auf denselben Tag; Kraft macht rund 6 % der Jahreszeit aus (Walther et al. 2026, C-XC14).
5. **Lockere Tage** teilen sich den Rest zu gleichen Teilen, nicht nach verfügbarer Zeit (XC-WOCHE-11): Häufigkeit vor Dauer. Eine lockere Einheit trägt höchstens die mittlere Einheit einer Sechs-Tage-Woche (90–135 min). Erst was so nicht unterkommt, verlängert einzelne Tage: zuerst lockere Tage abseits der langen Einheit (unter 2:30 h), dann harte Tage (bis 120 min mit längerem lockerem Teil), dann die lange Einheit (höchstens ein Drittel der Woche und 30 min über der längsten der letzten acht Wochen), zuletzt die Nachbarn der langen Einheit (höchstens 60 % davon). Was danach noch übrig ist, bleibt draußen, statt einen zweiten sehr langen Tag zu bauen, und die Seite Trainingswoche sagt es (XC-WOCHE-12). Keine lockere Einheit unter 45 min (Ausnahme: Regeneration 30 min). Reicht der Rest nicht für alle Tage, fällt der Tag mit der wenigsten Zeit weg – aber nie so, dass zwei freie Tage aufeinander folgen, solange die Verfügbarkeit es zulässt.
5a. **Doppeltage** (XC-DOPPEL-1): Ein zweites Zeitfenster je Wochentag (20–60 min, Früh, Mittag oder Abend, früh auf Wunsch nüchtern) wird an lockeren Tagen eine lockere Zweiteinheit. Sie gehört zum Wochenumfang: Sie nimmt zuerst Minuten, die die lockeren Tage nicht tragen, sonst wird die Haupteinheit desselben Tages kürzer – der Tag wird geteilt, nicht verdoppelt. Nie an harten Tagen, am Tag der langen Einheit oder im Taper. Sind die Erholungswerte des Morgens belastet, entfällt sie.
5b. **Ercolina** (XC-ERCOLINA-1): Ist die Ercolina an einem lockeren Tag verfügbar, gibt es pro Woche eine Doppelstockeinheit darauf, bevorzugt als Zweiteinheit. Ihre Dauer folgt der eigenen Ercolina-Dosis; ist die kürzer als eine lockere Einheit, wird sie eine kurze Zweiteinheit des kürzesten lockeren Tages.
6. **Ruhetag:** mindestens einer pro Woche, höchstens sechs Trainingstage in Folge über die Wochengrenze hinweg.
7. **Sportart** je Platz in der Reihenfolge der Spezifität: Schnee > Rollski > Ercolina (Doppelstock) > Laufen/Skigang > Rad. Harte Reize zuerst spezifisch; Laufen steigt höchstens wie ein Laufprogramm (XC-UMFANG-LAUF); Rad lang nur, wenn kein Ski möglich ist.

Jeder Tag kennt danach seinen **Platz**: Ruhe, locker, lang, Schwelle, VO₂max, Renntempo, Technik, plus optional Kraft. Die Tagesengine wählt die konkrete Einheit aus dem Katalog für genau diesen Platz, in der Dauer des Platzes, im Rahmen der eigenen Dosis.

### 3.5.1 Bauregeln eines Langlauf-Mikrozyklus (maschinell geprüft)

Der Planer baut die Woche, `WeekQuality` (XC-WOCHE-12) prüft sie unabhängig davon. Ausgangspunkt ist die publizierte Praxis der Weltklasse: 10–14 Einheiten pro Woche, rund 90 % der Zeit locker, zwei bis drei intensive Einheiten, eine lange Einheit, der übrige Umfang in mittellangen Einheiten (Sandbakk & Holmberg 2017; Tønnessen et al. 2014; Solli et al. 2017; Seiler 2010).

| Regel | Inhalt | Herkunft |
|---|---|---|
| Eine lange Einheit | Höchstens eine Einheit über 2:30 h pro Woche | Sandbakk & Holmberg 2017; Solli et al. 2017 |
| Keine zwei sehr langen Tage am Stück | Zwei Einheiten über 2:30 h an aufeinanderfolgenden Tagen sind ein Verstoß | Trainingspraxis |
| Anteil der langen Einheit | Höchstens ein Drittel der Woche (mindestens 90 min) | Trainingspraxis; in der Weltklasse 15–25 % (Solli et al. 2017) |
| Häufigkeit vor Dauer | Lockere Tage zu gleichen Teilen, mittellange Einheiten bis 135 min, erst dann länger | Sandbakk & Holmberg 2017; Grenze Trainingspraxis |
| Ruhetage nicht am Stück | Zwei Ruhetage hintereinander nur, wenn die Verfügbarkeit es erzwingt oder das Budget erreicht ist | XC-WOCHE-10, Trainingspraxis |
| Mindestens ein Ruhetag | In jeder vollen Woche | XC-WOCHE-1 |
| Harte Tage mit Abstand | Nie zwei intensive Tage hintereinander; im Plan mindestens zwei lockere Tage dazwischen | Seiler 2010; Walther et al. 2025 |
| Polarisiert | Höchstens drei intensive Einheiten pro Woche | Seiler 2010; Tønnessen et al. 2014 |
| Lang auf frischen Beinen | Die lange Einheit nicht am Tag nach einem harten Tag; der Ruhetag folgt bei hohem Umfang der langen Einheit | Trainingspraxis |
| Zweiteinheiten | Nur locker, nur an lockeren Tagen, höchstens 60 min | XC-DOPPEL-1 |
| Budget | Nie mehr als der Wochenumfang (ausgenommen kurze Einheiten, die einen dritten Ruhetag brechen) | XC-WOCHE-5 |
| Eigener Umfang | Passt er nicht in die Woche, ohne eine Regel zu brechen, sagt die App, wie viel passt und was hilft | XC-UMFANG-4 |

Jeder Verstoß kostet Punkte einer **Qualitätszahl** (0–100). Ein Verstoß, den die eingetragene Verfügbarkeit erzwingt, zählt halb und ist kein Planerfehler; die Seite Trainingswoche nennt ihn mit den Hebeln (mehr Zeit an den kurzen Tagen, ein zweites Zeitfenster). Ein Raster aus 2352 Wochen (3–20 h, sieben Verfügbarkeitsmuster von gleichmäßig bis drei Tage, Aufbau, Entlastung und Taper, mit und ohne Schnee, Coach und eigener Umfang, mit und ohne Doppeltage) prüft jede erzeugte Woche; vorher fand es auf dem alten Planer 200 Verstöße in 1176 Wochen (zwei sehr lange Tage am Stück 84, mehrere lange Einheiten 76, Ruhetage am Stück 16, über dem Budget 16, lang nach hart 8), Qualität im Mittel 96,4. Jetzt: 0 Planerfehler, Qualität 99,7.

**Beispiel Jan, 29.11.2026:** 12 h eingestellt, Mo/Di 60, Mi 45, Do Ruhetag, Fr 120, Sa/So 240 min. Vorher Sa und So je 4 h – die Woche war in zwei Tagen. Jetzt: lange Einheit So 4 h, Sa harter Tag 2 h, Fr 2 h locker, Do Ruhetag; 645 von 720 min passen ohne zwei sehr lange Tage am Stück, und die App sagt das. Mit einem zweiten Zeitfenster von 45 min Mo–Fr passen alle 12 h, der Samstag wird kürzer.

### 3.6 Tagesform – nur heute

Die Erholungswerte der letzten Nacht ändern nur den heutigen Tag:

- **Normal:** Plan wie vorgesehen.
- **Auffällig** (XC-ERHOLUNG-2): Harte Einheit wird locker; der harte Reiz wandert auf den nächsten passenden Tag der Woche, wenn der Abstand es erlaubt, sonst entfällt er. Er wird nie nachgeholt, indem zwei harte Tage zusammenrücken.
- **Deutlich / krank:** aktive Erholung oder Ruhe.

Danach wird der Rest der Woche mit dem neuen Ist neu verteilt.

### 3.7 Wochenrückblick – der Regelkreis schließt sich

Jeden Montag vergleicht die App die vergangene Woche:

| Messgröße | Wirkung auf die kommenden Wochen |
|---|---|
| Umfang erreicht < 75 % des Plans | keine Steigerung; die Rampe startet vom echten Umfang |
| harte Einheiten gemacht / geplant | Fokus bleibt, bis der Reiz zweimal gelungen ist |
| Intensitätsverteilung | Fokus des Blocks (3.3) |
| HRV-Trend fällt (XC-ERHOLUNG-2) | Entlastungswoche wird vorgezogen |

Der Rückblick steht in „Ziel & Entwicklung“ als eine Karte: geplant, gemacht, was das für die nächste Woche heißt.

Umsetzung (XC-RUECKBLICK-1): „Geplant“ ist der Plan, den der Coach am Montagmorgen der Woche mit dem damaligen Datenstand gerechnet hat; er wird beim Nachrechnen nicht als Entscheidung gespeichert. „Gemacht“ ist die Bewegungszeit der Aufzeichnungen, „hart“ ein belegter intensiver Reiz. Die Karte zeigt Umfang, harte Einheiten, längste Einheit, Trainingstage und den skispezifischen Anteil und nennt, was der Planer daraus für diese Woche macht. Die Wirkungen der Tabelle oben sind bereits im Planer: Die Steigerungsgrenze rechnet vom echten Schnitt, verpasste Reize rücken nicht zusammen, die Schwellenlücke setzt 2 × Schwelle, HRV wirkt über XC-ERHOLUNG-2.

## 4. Einheitenkatalog

Jede Einheit hat: Zweck in einem Satz, Einlaufen, Hauptteil mit Dauer und Intensität (Zone, bpm, W, mmol/L aus der eigenen Diagnostik), Pausen, Auslaufen, Hinweise zur Ausführung und zur Kontrolle, Quelle oder „Trainingspraxis“. Tests beschreiben genau, wie und was gemessen wird.

| Platz | Schnee | Rollski | Ercolina | Laufen / Skigang | Rad |
|---|---|---|---|---|---|
| Locker | Skating/Klassisch Grundlage 90–180 | Rollski Grundlage 45–90 | Doppelstock Grundlage | Lauf locker 30–75 | Rad locker 45–120 |
| Lang | Skating/Klassisch lang 120–240 | Rollski lang 105–150 | – | – | Rad lang 120–240 (nur ohne Ski) |
| Schwelle | 3 × 10, 4 × 8 (Skating), 4 × 6 (Klassisch) | 4 × 8, 3 × 12 | EB-Protokolle | Skigang bergauf 5 × 6, Lauf 4 × 6 | 3 × 10 |
| VO₂max | 4 × 4, 5 × 4 | 5 × 4 bergauf | VO₂-Protokolle | Skigang/Bergintervalle 4–5 × 4 | 5 × 4 |
| Renntempo | 3 × 15 min im Zieltempo (spezifische Phase) | 3 × 15 | – | – | – |
| Technik | Saisonstart, Gangwechsel (XC15–18) | Technik Rollski | Technik Doppelstock | – | – |
| Kraft | Maximalkraft 2 × pro Woche (Halbkniebeuge, Latzug 4 × 5; Kreuzheben, Doppelstockzug, Trizeps 3 × 6; Rumpfblock), Stabi (RG01) | | | | |
| Test | Feldstufentest Skating mit Laktat | Rollski-Stufentest | Ercolina-Stufen | | Radstufentest |

Neu gegenüber dem bisherigen Katalog: Rollski (Skating, Klassisch, Doppelstock) für locker, lang, Schwelle, VO₂max und Technik; Skigang/Imitation als skispezifischer harter Reiz ohne Schnee; Renntempo; Maximalkraft als eigene Einheit neben Stabi. Rollski wird in der Verfügbarkeit als eigene Sportart angeboten.

Stand der Umsetzung (XC-KAT-1): Rollski Skating und Klassisch (Grundlage, lang, Schwelle 4 × 8 / 3 × 12, VO₂max 5 × 4 bergauf), Skigang-Schwelle 5 × 6 min bergauf und Renntempo 3 × 15 min (Schnee und Rollski) sind im Katalog. Renntempo ist nur in den letzten acht Wochen bis fünf Tage vor dem Rennen wählbar und kommt dann höchstens einmal in sechs Tagen auf einen Schwellenplatz. Doppelstock auf Rollski bleibt bei Ercolina und den Doppelstock-Teilen der Klassik-Einheiten; der Rollski-Stufentest folgt mit der Validierung.

## 5. Validierung

Ein Plan ist erst gut, wenn er im geschlossenen Kreis gut bleibt. Drei Ebenen:

1. **Einheitentests** für den Wochenplaner: feste Wochenbilder (Jan, Karina, Einsteiger, Radfahrer, 4-h-Athlet, Urlaub mit Skitagen, Rennwoche) mit erwarteter Struktur.
2. **Closed-Loop-Simulation** (`test/audit/closed_loop_simulation_test.dart`): Jeden Morgen entscheidet der Coach, der Athlet macht genau das. Harte Grenzen aus der Literatur, für jedes Szenario geprüft:
   - höchstens 6 Trainingstage in Folge, höchstens 2 Ruhetage in Folge außerhalb von Taper und Regeneration;
   - mindestens 2 lockere Tage zwischen harten Tagen; 2 harte Einheiten pro Woche ab 6 Trainingstagen, 1 bei ≤ 5 (Seiler 2010);
   - keine lockere Einheit unter 45 min, außer Regeneration und Rennwoche;
   - Monotonie < 2 (Foster 1998); Wochensteigerung ≤ 1,4 × vier Wochen davor (Gabbett 2016);
   - Skispezifik: bei verfügbarer Ercolina/Rollski/Schnee mindestens 50 % der Minuten skispezifisch, harte und lange Einheiten bevorzugt spezifisch;
   - Schwellenlücke: in einem Schwellenblock mindestens 1 Schwelleneinheit pro Woche;
   - Kraft 2 × pro Woche in der Grundlagenphase;
   - Taper ≤ 60 % Umfang, Intensität bleibt; Regeneration nach dem Rennen ≤ 45 min.
3. **Replay mit echten Daten** (Ergebnis: `docs/VALIDIERUNG.md`) auf Jans Mac (`test/audit/real_replay_test.dart`, `real_week_diagnosis_test.dart`): Jans Archiv 2019–2026 und Karinas Daten, offen (was hätte der Coach an jedem Tag der Saison geplant?) und für die kommende Woche. Ergebnisse nur als Kennzahlen, Rohdaten bleiben auf dem Mac.

## 6. Erlebnis und Gestaltung

### 6.1 Informationsarchitektur

| Bereich | Frage, die er beantwortet |
|---|---|
| **Heute** | Was mache ich heute, und bin ich auf Kurs? Fünf Antworten: Einheit, Erholung, Belastung, Auf Kurs?, Zeit heute (unverändert). |
| **Plan** | Wie sieht meine Woche aus und warum? Wochenbild mit Schlüsseleinheiten, darunter die Tage. |
| **Tagebuch** | Was habe ich gemacht? Plan gegen Ist je Tag. |
| **Analyse** | Wie entwickle ich mich? Ziel & Entwicklung, Wochenrückblick, Verläufe. |

### 6.2 Gestaltungsprinzipien

- **Eine Woche ist ein Bild.** Der Plan zeigt die Woche als sieben Säulen: Höhe = Minuten, Farbe = Platz (locker, lang, Schwelle, VO₂max, Kraft, Ruhe), Symbol = Sportart. Wer drauf schaut, sieht in einer Sekunde: zwei harte Tage, ein langer Skitag, ein Ruhetag.
- **Eine Einheit ist ein Profil.** Jede Einheit zeigt ihr Intensitätsprofil als Balkenfolge (Einlaufen, Intervalle, Pausen, Auslaufen) in Zonenfarben, darunter die Schritte zum Abhaken.
- **Farbe hat eine Bedeutung.** Platzfarben: locker Tannengrün, lang Blau, Schwelle Bernstein, VO₂max/Renntempo Rot, Kraft Violett, Technik Türkis, Ruhe Grau. Diese Farben gelten in Plan, Tagebuch, Heute und Analyse gleich.
- **Zahlen mit Einheit, Herleitung auf Tipp** (bestehend).
- **Ruhig und nordisch:** helle warme Flächen, ein Aktionston (Lindgrün), dunkle Hero-Fläche nur für die Einheit von heute.

### 6.3 Neue und überarbeitete Komponenten

| Komponente | Inhalt |
|---|---|
| `WeekStrip` | sieben Säulen mit Platzfarbe, Minuten, Sportsymbol, Kennzeichen „heute“, Summe und Zahl der harten Einheiten |
| `SessionProfile` | Intensitätsprofil einer Einheit aus ihren Abschnitten |
| `SlotChip` | Platz einer Einheit (Locker, Lang, Schwelle …) in der Platzfarbe |
| Wochenrückblick-Karte | geplant/gemacht in Minuten und harten Einheiten, Intensitätsverteilung, Folge für die nächste Woche |
| Weg zum Ziel | Wochenumfang Soll und Ist über die Saison mit Phasenbändern |

Umgesetzt (Stand 29.11.2026): Platzfarben aus den Zonenfarben (`lib/unit_kind.dart`: locker Z2-Grün, lang Blau, Schwelle Z3-Bernstein, VO₂max Z5-Rot, Renntempo und Wettkampf Z4-Orange, Technik Türkis, Test Violett, Ruhe Grau); Schrift in Platzfarbe wird zur Tinte gemischt, bis sie 4,5 : 1 Kontrast hat. Das Wochenbild im Plan zeigt Minuten über jeder Säule und eine Legende der Plätze; jeder Tag trägt sein Platz-Etikett (`UnitChip`, außer locker). `SessionProfile` steht über den Vorgaben jeder Einheit (Breite = Dauer, Höhe und Farbe = Zone aus der Laktatvorgabe). Die Wochenrückblick-Karte steht in Ziel & Entwicklung. Heute bleibt unverändert.

### 6.4 Einstellungen und Seiten (Stand 29.11.2026, Abend)

**Grundsatz:** Der Coach empfiehlt, der Athlet entscheidet (Jan: „das was du machst ist eine Empfehlung, aber wenn ich das will, kann ich auch mehr“). Jede Schutzregel erscheint deshalb mit Wirkung in Stunden, Quelle und Schalter, nie als stille Sperre. Und: Jede Einstellung steht an genau einer Stelle und sagt, was sie im Plan bewirkt.

**Befund vorher:** vierzehn Einträge in einem ⋯-Menü; der Wochenumfang im Coach-Modell (Profil-Dialog mit „weeklyHoursMax“ als Text), die Zeiten je Wochentag im Ziel-Editor, Steigerungsgrenze und Entlastung unter „Trainingsregeln“, „Viel klassisch“ im Plan-Menü. Jan wusste nicht, warum bei 10 h eingestelltem Umfang 7,8 h im Plan standen.

**Informationsarchitektur:** Vier Bereiche unten bzw. in der Seitenleiste (Heute, Plan, Tagebuch, Analyse) und eine Einstellungsseite hinter dem Zahnrad:

| Gruppe | Zeile (zeigt ihren Stand) | Inhalt |
|---|---|---|
| Profil | Kopf mit Initialen, Profilwechsel, Bearbeiten | Name, Jahrgang |
| Training | Wettkampfziele | A/B/C-Rennen, Zielzeit, Prognose |
| | Trainingswoche | Wochenumfang, Zeit und Sportarten je Tag, Steigerungsgrenze, Entlastung, Vorlieben – mit Herleitung „So rechnet der Plan diese Woche“ |
| | Kraft, Stabi & Mobilisation | Maximalkraft, Häufigkeiten, nur nächste Woche |
| | Eigene Regeln | Mindest-/Höchstdauer, Ausschluss, Einstiegsphase |
| | Zyklus & Befinden | nur wo zutreffend |
| Leistung & Daten | Leistungsdiagnostik, Garmin, Datenquellen, Datenstatus | |
| Wissen | Trainingswissen, Coach-Einblick | |
| App | Darstellung (Hell, Dunkel, Gerät), Apple Watch | |

**Bausteine** (`lib/settings_kit.dart`): `XcSettingsPage`, `XcSection` (Gruppe auf einer Fläche, Titel in Versalien, Erklärung darunter), `XcSettingTile` (Symbol, Titel, Stand), `XcSwitchRow` (mit Zeile „Wirkung“ in Akzentfarbe), `XcStepperRow`, `XcPill`, `XcNote`. Alle Einstellungsseiten nutzen nur diese Bausteine.

**Trainingswoche:** oben dunkel „Diese Woche im Plan“ und „Nächste Woche“ mit einem Satz, welche Grenze greift; darunter Wochenumfang (Schritte zu 30 min, „Coach“ = kein eigener Wert, das Soll als Empfehlung), die Rechnung mit Pill „greift“, dann die sieben Tage (Tippen öffnet ein Blatt: Ruhetag, Zeit, Sportarten, langer Tag). Der Plan zeigt denselben Satz unter dem Titel und springt dorthin.

### 6.5 Auswertung einer Einheit (Stand 29.11.2026, Abend)

**Befund:** Nach dem Training führte „Training öffnen“ auf Heute zur Tagesentscheidung von vor dem Training; die vorhandene Detailansicht zeigte Rohwerte ohne Einordnung, Zonen nur in % HFmax, und „Plan und Durchführung“ verglich mit der Planversion „Heute trainiert“.

**Jetzt:** Heute zeigt nach dem Training die Karte „Erledigt“ mit Dauer, Distanz, Ø-Puls, Anteil locker und dem Urteil des Coachs in einem Satz; „Auswertung öffnen“ führt in die Analyse. Die Analyse beginnt mit der **Auswertung des Coachs** (Urteil, ein Satz, jede Feststellung mit Grund), dann Plan gegen Durchführung neben **Woche und nächste Einheit** (sieben Säulen in Platzfarben, geplant als Rahmen, gemacht gefüllt, diese Einheit in Aktionsfarbe), Verlauf, **Intensität** an den eigenen Schwellen (drei Bereiche, darunter die fünf HFmax-Zonen), Strecke, Kennzahlen, Laktat, Runden. Regeln: XC-AUSWERTUNG-1.

## 7. Umsetzung

In überprüfbaren Schritten auf `main`, jeder mit Tests und grüner Simulation:

1. **Wochenplaner** (`intelligence/planning/week_composer.dart`) und Anbindung in `CanonicalTodayService`; die alten Verteilungsregeln entfallen. Simulation mit den neuen Grenzen.
2. **Katalog:** Rollski in Verfügbarkeit und Familien, Skigang, Renntempo, Maximalkraft; vollständige Beschreibungen.
3. **Intensitätsfokus und Wochenrückblick.**
4. **Gestaltung:** Platzfarben, `WeekStrip`, `SessionProfile`, Heute-Karte, Wochenrückblick, Weg zum Ziel.
5. **Replay** mit Jans und Karinas echten Daten, Bericht in `docs/VALIDIERUNG.md`.

## Literatur

- Aird TP, Davies RW, Carson BP (2018). Effects of fasted vs fed-state exercise on performance and post-exercise metabolism: a systematic review and meta-analysis. Scand J Med Sci Sports 28(5), 1476–1493. doi:10.1111/sms.13054
- Holmberg H-C, Lindinger S, Stöggl T, Eitzlmair E, Müller E (2005). Biomechanical analysis of double poling in elite cross-country skiers. Med Sci Sports Exerc 37(5), 807–818.
- Nilsson JE, Holmberg H-C, Tveit P, Hallén J (2004). Effects of 20-s and 180-s double poling interval training in cross-country skiers. Eur J Appl Physiol 92, 121–127.
- Østerås S, Welde B, Danielsen J, van den Tillaar R, Ettema G, Sandbakk Ø (2016). Contribution of upper-body strength, body composition and maximal oxygen uptake to predict double poling power and overall performance in female cross-country skiers. J Strength Cond Res 30(9), 2557–2564.
- Sandbakk Ø, Holmberg H-C (2017). Physiological capacity and training routines of elite cross-country skiers: approaching the upper limits of human endurance. Int J Sports Physiol Perform 12(8), 1003–1011. doi:10.1123/ijspp.2016-0749
- Solli GS, Tønnessen E, Sandbakk Ø (2017). The training characteristics of the world's most successful female cross-country skier. Front Physiol 8, 1069. doi:10.3389/fphys.2017.01069
- Tønnessen E, Sylta Ø, Haugen TA, Hem E, Svendsen IS, Seiler S (2014). The road to gold: training and peaking characteristics in the year prior to a gold medal endurance performance. PLoS One 9(7), e101796. doi:10.1371/journal.pone.0101796

- Bosquet L, Montpetit J, Arvisais D, Mujika I (2007). Effects of tapering on performance: a meta-analysis. Med Sci Sports Exerc 39:1358–1365. doi:10.1249/mss.0b013e31806010e0
- Casado A, González-Mohíno F, González-Ravé JM, Foster C (2022). Training periodization, methods, intensity distribution, and volume in highly trained and elite distance runners: a systematic review. Int J Sports Physiol Perform 17:820–833. doi:10.1123/ijspp.2021-0435
- Foster C (1998). Monitoring training in athletes with reference to overtraining syndrome. Med Sci Sports Exerc 30:1164–1168.
- Gabbett TJ (2016). The training–injury prevention paradox. Br J Sports Med 50:273–280. doi:10.1136/bjsports-2015-095788
- Helgerud J et al. (2007). Aerobic high-intensity intervals improve VO₂max more than moderate training. Med Sci Sports Exerc 39:665–671.
- Hoff J, Gran A, Helgerud J (2002). Maximal strength training improves aerobic endurance performance. Scand J Med Sci Sports 12:288–295.
- Losnegard T et al. (2011). The effect of heavy strength training on muscle mass and physical performance in elite cross country skiers. Scand J Med Sci Sports 21:389–401.
- Losnegard T (2019). Energy system contribution during competitive cross-country skiing. Eur J Appl Physiol 119:1675–1690.
- Maunder E, Seiler S, Mildenhall MJ, Kilding AE, Plews DJ (2021). The importance of 'durability' in the physiological profiling of endurance athletes. Sports Med 51:1619–1628.
- Østerås H, Helgerud J, Hoff J (2002). Maximal strength-training effects on force-velocity and force-power relationships explain increases in aerobic performance in humans. Eur J Appl Physiol 88:255–263.
- Rønnestad BR, Mujika I (2014). Optimizing strength training for running and cycling endurance performance: a review. Scand J Med Sci Sports 24:603–612.
- Sandbakk Ø, Holmberg H-C (2017). Physiological capacity and training routines of elite cross-country skiers: approaching the upper limits of human endurance. Int J Sports Physiol Perform 12:1003–1011.
- Seiler S, Kjerland GØ (2006). Quantifying training intensity distribution in elite endurance athletes: is there evidence for an "optimal" distribution? Scand J Med Sci Sports 16:49–56.
- Seiler S (2010). What is best practice for training intensity and duration distribution in endurance athletes? Int J Sports Physiol Perform 5:276–291.
- Stöggl T, Sperlich B (2014). Polarized training has greater impact on key endurance variables than threshold, high intensity, or high volume training. Front Physiol 5:33.
- Tanda G (2011). Prediction of marathon performance time on the basis of training indices. J Hum Sport Exerc 6:511–520.
- Torvik PØ, Solli GS, Sandbakk Ø (2021). The training characteristics of world-class male long-distance cross-country skiers. Front Sports Act Living 3:641389.
- Walther J, Kocbach J, Sandbakk Ø (2025). Day-to-day endurance training periodization of world-class cross-country skiers. Eur J Sport Sci. doi:10.1002/ejsc.12322 (C-XC05)
- Walther J, Kocbach J, Haugen T, Schumann M, Sandbakk Ø (2026). Strength training integration in elite cross-country skiers. Int J Sports Physiol Perform. doi:10.1123/ijspp.2026-0012 (C-XC14)
