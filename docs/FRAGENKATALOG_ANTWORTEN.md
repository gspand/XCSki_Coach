# Antworten auf den Fragenkatalog (Stand 27.11.2026, Version 0.13.0)

Belegt an der laufenden App und am Live-Archiv. Jede Antwort nennt Ergebnis, Datei/Objekt, Quelle und die verbleibende Lücke.

## Nachtrag 0.13.0 – Gegenprüfung und Trainingsvorgaben

| Befund | Tatsächliche Ursache | Geänderte Datei/Funktion | Geprüfter Datensatz / Testfall | Beobachtetes Ergebnis | Verbleibende Grenze |
|---|---|---|---|---|---|
| Einheit ohne Puls-, Watt- und Laktatvorgabe | Der Plan speicherte nur Titel, Dauer und eine Wortstufe | `lib/training_targets.dart` (`targetsFor`, `IntensityReferences`), `lib/coach_plan.dart` (`targets_json`), `lib/targets_view.dart` | Live-Plan 27.11.–10.12.; `training_targets_test.dart` | Rad Grundlage 60 min: 10 min 95–120 W / 106–123 bpm, 45 min 125–145 W / 125–138 bpm / 1,1–1,7 mmol/L, 5 min wie Einrollen; Summe 60 min. Heute, Plan, Kalender und Coach-Detail lesen dieselben gespeicherten Werte | Radtest 5,8 Jahre alt und Zuordnung unbestätigt; Skating ohne Laktat- und Leistungsziel |
| Skating 3 × 8 min ergab 54 statt 60 min | Pausen fehlten als Abschnitt | `_structure` in `training_targets.dart` | `training_targets_test` | 15 + 3 × 8 + 2 × 3 + 15 = 60 min | Pausenlänge aus dem Strukturtext gelesen |
| Herkunft „import-demo“ und 196 bpm | Tests stammen aus `Lactate_Test/pa7win_reconstruction/data/reference_tests.json` (Athlet `ANON_001`, „legally available historical reference findings“, importiert aus den Demo-Dateien der Laktat-App); 196 bpm ist die Schätzung XC-HF-1 aus 508 Einheiten | Kennzeichnung in jeder Vorgabe („Zuordnung zu dir nicht bestätigt“) | `performance_test`, `threshold_result`, Pulsspitzen | Höchste beobachtete Spitzen: 214 (Rad 08.09.2024, Einzelwert), 201 (Schwimmen 16.10.2021), 198 (Rad 12.05.2025, Lauf 28.01.2023, Lauf 22.09.2021). Test 18.02.2021: max. 193 bpm bei 280 W | Bestätigung durch Jan offen; ohne sie bleibt der Test eine unbestätigte Referenz |
| Wochenbudget 10 h | Nur Tagesfenster (14 h) gespeichert | `CanonicalTodayService.weeklyBudgetOf`, `xc.budget.own-athlete.weeklyMinutes = 600` | `coach_week_test` (Budget 150 min) | Jedes Sieben-Tage-Fenster ≤ Budget; ausgeschöpft → Ruhetag mit Grund. Live: 5 h 35 min in den nächsten 7 Tagen | Tagesfenster unverändert (bestätigte Angaben) |
| Garmin-Erholungswerte nur an 3 Tagen | Konto seit 08.11. mit GIULIA verbunden; Gesundheitsdaten nimmt nur die XC-Verbindung ab 26.11. an, die älteren Verbindungen nur Ski-Aktivitäten | – (Server unverändert) | `sessions.json` (Verbindungen 08.11., 16.11., 25.11., 26.11.), `xc_history` | Garmin hat 08.–25.11. gesendet, der Server hat es nicht gespeichert; Backfill verweigert („required HISTORICAL_DATA_EXPORT“ für die Client-ID, Starter-Zugang) | Nur der Garmin-Datenexport (ZIP) bringt diese Tage |
| Ercolina-Puls außerhalb der Einheit | Spitzenwert nahm alle Proben ab Start | `withRecordedHeartRate` | Code | Nur Proben zwischen Start und Ende; doppelte Zeitpunkte zählen 0 s | Kein Test mit unregelmäßiger 2-Hz-Folge |
| Nachnormalisierung bei Teilfehler | Marker wurde immer gesetzt | `main.dart` | Code | Marker `v2` nur nach fehlerfreiem Lauf aller Profile | – |
| Wochenendtest prüfte nur „Ski oder ≥ 90 min“ | Assertion zu weit | `coach_week_test` | Test | Unterscheidet Skating, Radalternative und Ruhetag; mindestens ein Skatingtag | Lange Skating-Einheit erst nach echten Skieinheiten (Dosis) |

**Bereinigte jüngste Summen (Live-Archiv, Aufzeichnungen ≠ Einheiten):** 7 Tage 29 Aufzeichnungen an 4 Tagen, 5,1 h (4,6 h mit Puls); 14 Tage 71 / 11 Tage / 7,0 h (5,5 h); 28 Tage 125 / 22 Tage / 9,7 h (7,0 h); 56 Tage 146 / 30 Tage / 13,4 h (10,5 h). Längste Einheit jeweils 2 h 26 min (Rad 22.11.). Kurze Ercolina-Aufzeichnungen mit < 20 min Abstand bilden im Dosismodell einen Trainingsblock; das Trainingsbuch zeigt sie einzeln.

**Woher die Vorgaben kommen (Rad):** Der Puls an den Schwellen stammt aus dem Radtest (LTP1 141 bpm / 1,7 mmol/L, LTP2 176 bpm / 5,5 mmol/L, Hofmann-Rekonstruktion). Die Watt rechnet die aktuelle Beziehung Leistung ≈ a + b × Puls aus eigenen Fahrten mit Favero der letzten 180 Tage (≥ 30 min) um – der Schwellenpuls ändert sich mit der Form weniger als die Leistung. Laktat: Probe nach 30 min im Hauptteil; über 1,7 mmol/L 10–15 W weniger und nach 10 min erneut messen. Ziel und Messwert werden getrennt gespeichert.

**Frage an Jan (nicht aus den Daten ableitbar):** Sind die Tests vom 18.02.2021 (Rad) und 12.03.2021, 24.09.2021, 25.02.2022 (Lauf) deine eigenen? Bis zur Bestätigung tragen die Vorgaben den Hinweis „Zuordnung zu dir nicht bestätigt“.

## Kurzübersicht

| Nr. | Ergebnis | Beleg (Datei · Objekt · Datenstand) | Lücke |
|---|---|---|---|
| 1 | Jan nutzt den eigenständigen XC Ski Coach, nicht einen GIULIA-Projektstand | Repo `gspand/XCSki_Coach`, Branch `main`, Einstieg `lib/main.dart`, App `/Volumes/SkyBase-Expansion/CodexBuilds/XCSki_Coach/Privatversion-0.12.0/XC Ski Coach.app` (läuft, PID geprüft), Bundle `at.skybase.xcSkiCoach`, Datenbank `~/Library/Containers/at.skybase.xcSkiCoach/…/xc-coach.db`. Nachweis: Die laufende App legte die Tabelle `xc_coach_plan_day` erst nach dem Start von 0.11.0 an und schrieb Plan-Version 2 nach dem Start von 0.12.0 | Keine |
| 2 | 14 Tage gespeichert: 12 Trainingstage, 2 Ruhetage, 0 ungeplant (Tabelle unten) | `xc_coach_plan_day`, Profil `own-athlete`, berechnet 27.11. | Bis 0.10.0 wurde nur die heutige Empfehlung gerechnet und ein 7-Tage-Plan im Speicher gehalten, nie gespeichert; der Plan-Tab zeigte nur selbst eingetragene Einheiten. Die kommenden Einheiten existierten also nicht |
| 3 | Ein Ablauf, eine Ablage | `CoachPlan.days` (`lib/coach_plan.dart`) → `CanonicalTodayService.week(days: 14)` → je Tag `buildCurrentState` (mit den davor geplanten Tagen als erwartete Einheiten) → `TrainingNeedEngine` → `DailyDecisionEngine.decide` → `xc_coach_plan_day` (Version je Tag). Heute-Ansicht, Vorschau, Plan-Tab, Monatskalender, Wochenauswertung und Coach-Ausblick lesen `store.plan.days`. Neustart: `coach_plan_test`; im Live-Archiv behielten die Tage ohne geänderte Grundlage (02.12., 07.12., 09.12.) nach dem Neustart ihre Version 1 | Trainingsdetails des Coach-Tabs zeigen nur den heutigen Tag ausführlich |
| 4 | Neuberechnung bei neuem Tag, neuen Daten (Training, Check-in, Garmin, Verfügbarkeit) und App-Start; nur geänderte Tage bekommen eine neue Version mit „Vorher: …“ | `CanonicalTodayService.generation`, `CoachPlan._recalculate`; Beleg: Wochenendschnee eingetragen → 11 Tage Version 2 | Ausgefallene Einheiten werden nicht als „ausgefallen“ markiert, nur durch fehlendes Training berücksichtigt. Der Änderungshinweis nennt den Anlass allgemein, nicht konkret. Vergangene Tage bleiben unverändert gespeichert. Offline: alles lokal außer dem Garmin-Empfang |
| 5 | Garmin Connect Developer Program (Business, Push) über den GIULIA-Server; Konto seit 08.11. mit GIULIA verbunden, XC-Verbindung (mit Gesundheitsdaten) seit 26.11. 16:26 | Freigaben ACTIVITY_EXPORT, HEALTH_EXPORT, WORKOUT_IMPORT, MCT_EXPORT, COURSE_IMPORT (`xc.personal.own-athlete.pushPermissions`); letzte Lieferung 27.11. 07:53. Historie: 16 Datenarten mit HTTP 412 abgelehnt; Garmins Antwort am 27.11. nachgeprüft: „required HISTORICAL_DATA_EXPORT“ für die Client-ID der App – Starter-Zugang ohne historische Daten, nicht durch Jan behebbar. Geräte: Forerunner 265, Edge Explore 2; Radleistung (Favero) in den Aktivitäten | Vor dem 26.11. nur, was die Uhr danach hochlud (22.11.). Persönlicher Direktabruf nie benutzt (kein Schlüssel). Garmin liefert für Jan weder VO₂max noch Laktatschwelle, nur `fitnessAge` 21. Die Historie kommt nur über den Garmin-Datenexport (Import vorhanden, noch nicht mit einer echten Datei geprüft) |
| 6 | Abgleich 02.10.–27.11. siehe [DATENABGLEICH.md](DATENABGLEICH.md) | Strava-Archiv endet 04.10.; Ercolina 161 Aufzeichnungen / 14,2 h; Garmin 4 Einheiten ab 22.11.; Garmin 23.–25.11. nichts geliefert | Behoben: Strava-Historie seit 2019 freigegeben (0.10), Ercolina-Brustgurtpuls (32 Einheiten, 0.12), Ercolina-Technik (0.12), Tagessummen des laufenden Tages (0.11). Offen: Garmin-Export |
| 7 | Trainingsstand aus den Daten (Abschnitt unten) | `normalized_session_record`, Pulshistogramme `streamFeatures` | Belastbar: starker Umfangsrückgang seit August. Nicht belastbar: eine „schwache Grundlagenausdauer“ als Diagnose (kein aktueller Test) |
| 8 | Zonen und Schwellen (Abschnitt unten) | `athlete_attribute` (Quelle `xc-estimate`), `threshold_result`, `performance_test` | Keine Schwelle jünger als Februar 2022; keine Skating- oder Ercolina-Schwelle |
| 9 | Lactate Scout Sport: Einzelproben von Hand (`lib/scout_screen.dart`, Anzeige inkl. LO/HI) und Stufentests in der Diagnostik nutzbar; 38 Laktatproben gespeichert (Tests 2021/22 und Karina 2026) | `lactate_sample`, `test_stage`, `LactateImportAccess` (Schnittstelle ohne Transport) | Keine Geräteübertragung im Produkt; ein Übertragungstest fand nicht statt |
| 10 | Ercolina liefert Leistung (W), Arbeit (J), Zugrate, Zugzahl, Seitenarbeit links/rechts, Einarmzüge, Rohsensor (Kraft N, Geschwindigkeit m/s) und Brustgurtpuls (≈ 2 Werte/s, Epoch-µs) | `stroke`, `side_stroke_record`, `raw_sensor_sample`, `heart_rate_sample`; Doppelstock/Diagonal je Zug (`stroke.technique`) | Bisher fehlten Puls und richtige Technik im Trainingsbuch (behoben). Modalität bleibt „Ercolina Doppelstock“ auch bei Wechselzug-Einheiten |
| 11 | Ercolina + Uhr: eine Einheit, Ercolina-Satz bleibt (Leistung, Züge, Brustgurt) | `trainingSessions` (`isSameRecordedActivity` + neue Kardio-Regel), `training_sessions_test` | Kanäle werden nicht zusammengeführt (Uhr-Puls ersetzt keinen fehlenden Brustgurtpuls) |
| 12 | Ausrichtung auf 50 km Skating (Abschnitt Plan) | `canonical_today.dart` XC-WOCHE-1…4, `modality_dose.dart` | Rollski fehlen im Verfügbarkeitsmodell. Armprobleme sind nicht erfasst. Skating-Dosis steigt erst mit echten Einheiten |
| 13 | Ziel gespeichert: Steiralauf, 30.01.2027, Skating, 50 km, 8.100 s, Priorität A; Herkunft des Termins sichtbar; Wochenbudget 600 min als Obergrenze (XC-WOCHE-5) | `training_goal` `goal-1791048212566615-0`; `xc.goal.<id>.source`; Verfügbarkeit `training_availability` 60/60/60/60/120/240/240 min | Tagesfenster ergeben 14 h, das Wochenbudget 10 h begrenzt die geplante Summe. Der Planer füllt das Budget nicht (aktueller Plan 5 h 53 min/Woche), weil Dosisgrenzen aus dem bisherigen Training gelten |
| 14 | Zielzeit-Einschätzung (Abschnitt unten), keine Erfolgswahrscheinlichkeit | Strava-Archiv Winter 2025/26 | Kein aktueller Test, Technik der Skieinheiten nicht gespeichert, Strecke 2027 nicht bestätigt |
| 15 | Startseite mit Heute, Die nächsten Tage, Mein Ziel; 14-Tage-Plan und Kalender | Screenshots `Screenshots-0.11.0`, `lib/today_home.dart`, `lib/plan_days_view.dart` | Dunkler Modus und Tablet-/Watch-Abnahme offen |
| 16 | Jans App funktioniert ohne Karina | Karina: kein Ziel, keine Verfügbarkeit, kein Garmin; ihr Plan wird nur beim Öffnen ihres Profils berechnet | Beide Profile liegen noch in einer Installation; eine eigene Installation für Karina ist möglich, aber nicht eingerichtet |

## 2. Gespeicherter Plan 27.11.–10.12.2026 (Version, Stand 27.11. nach Wochenendschnee)

| Tag | Art | Einheit | Dauer | Intensität | Zweck | Version |
|---|---|---|---|---|---|---|
| Fr 27.11. | Training | Rad Grundlagenausdauer | 60 min | Locker · kontrolliert | Aerobe Grundlage | 2 (vorher Rad lang 90 min) |
| Sa 28.11. | Training | Skating Grundlagenausdauer | 45 min | Locker · kontrolliert | Aerobe Grundlage | 2 |
| So 29.11. | Training | Rad Langzeitausdauer | 90 min | Locker · kontrolliert | Langzeitausdauer | 2 |
| Mo 30.11. | Training | Ercolina E2 Kraftausdauer (5×3) | 40 min | Locker · kontrolliert | Doppelstock-Kraft | 2 |
| Di 01.12. | Training | Rad Grundlagenausdauer | 60 min | Locker · kontrolliert | Aerobe Grundlage | 2 |
| Mi 02.12. | Ruhetag | — | — | — | Erholung nach 6 Trainingstagen | 1 |
| Do 03.12. | Training | Ercolina E2 Kraftausdauer (5×3) | 40 min | Locker · kontrolliert | Doppelstock-Kraft | 2 |
| Fr 04.12. | Training | Rad Grundlagenausdauer | 60 min | Locker · kontrolliert | Aerobe Grundlage | 2 |
| Sa 05.12. | Training | Skating Schwellenintervalle 3 × 8 min | 60 min | Kontrolliert hart | Schwelle (LT2) | 2 |
| So 06.12. | Training | Rad Langzeitausdauer | 90 min | Locker · kontrolliert | Langzeitausdauer | 2 |
| Mo 07.12. | Training | Rad Grundlagenausdauer | 60 min | Locker · kontrolliert | Aerobe Grundlage | 1 |
| Di 08.12. | Training | Ercolina E2 Kraftausdauer (5×3) | 40 min | Locker · kontrolliert | Doppelstock-Kraft | 2 |
| Mi 09.12. | Ruhetag | — | — | — | Erholung | 1 |
| Do 10.12. | Training | Rad Grundlagenausdauer | 60 min | Locker · kontrolliert | Aerobe Grundlage | 2 |

## 7. Trainingsstand aus den Aufzeichnungen

- **Letzte 8 Wochen (02.10.–27.11.):** 14,2 h in 161 Aufzeichnungen (überwiegend kurze Ercolina-Aufzeichnungen, Median wenige Minuten), Garmin ab 22.11. (Rad 2 h 26 min, Lauf 27 min, Indoor-Rad 40 min). Pulszeit 7,2 h: Z1 66 %, Z2 24 %, Z3 6 %, Z4 4 %, Z5 0 %.
- **Letzte 12 Monate:** 340 h, davon Juli 88 h und Juni 41 h (fast nur Rad), August bis Oktober 3–12 h pro Monat. Pulsverteilung Z1 78 %, Z2 18 %, Z3 3 %, Z4 1 %.
- **Winter 2025/26 (Dez–Feb):** 43 Skieinheiten, 56 h, 646 km aufgezeichnet (Dez 187, Jan 284, Feb 176). Längste: 01.01. 50,2 km in 2:52 h (Ø 17,5 km/h, Ø HF 146); 15.02. „Hebalm 50“ 50,2 km in 4:02 h mit 944 Hm. Die genannten 1.300 km sind damit nur zur Hälfte aufgezeichnet; Technik ist nicht gespeichert („Langlauf, Technik unbekannt“).
- **Erholung:** Garmin-Werte nur 22., 26., 27.11. (Ruhepuls 39–46, HRV 56–79 ms, Schlaf 8 h 32 min–8 h 45 min).
- **Belastbar:** Der Trainingsumfang ist seit August stark gesunken (von 6,5 h/Woche Jahresmittel auf rund 1,8 h/Woche in den letzten 8 Wochen); das passt zum Gefühl, schwächer zu sein. **Offen:** ob die Grundlagenausdauer der begrenzende Faktor ist – dafür fehlt ein aktueller Stufentest oder ein standardisierter Vergleich (z. B. Puls bei gleicher Leistung auf dem Rad).
- **Getrennt eingeordnet:** Austria-Cup-Erfahrung und 1.300 km sind Angaben, keine Aufzeichnung; das Zeitbudget (≈ 10 h) ist Verfügbarkeit, keine Belastbarkeit; die Ercolina-Stunden sind absolviertes Training (2026: 10,0 h in 206 Aufzeichnungen).

## 8. Zonen, Schwellen und Tests

| Wert | Quelle · Datum · Sportart · Methode | Eignung |
|---|---|---|
| HFmax 196 bpm | Schätzung aus 508 Einheiten mit Puls (2023–2026), höchster Spitzenpuls, den ≥ 3 Einheiten bestätigen (XC-HF-1), überwiegend Rad/Lauf | Für Pulszonen nutzbar; sportartspezifische HFmax (Rad meist niedriger) offen |
| Ruhepuls 41 bpm | Median der Garmin-Nächte 22.–27.11. | Wenige Nächte |
| Pulszonen | Olympiatoppen % HFmax (XC-HF-2) | Für Ski und Lauf üblich; für Ercolina und Rad nicht validiert |
| Rad LT1 133 W @ 141 bpm, LT2 232 W @ 176 bpm | Laborstufentest 18.02.2021 (importierter Altbefund, Methode Hofmann Graz) | Fast 6 Jahre alt, nur Rad |
| Lauf LT2 10,5–13,9 km/h @ 168–175 bpm | Feldstufentests 12.03.2021, 24.09.2021, 25.02.2022 | Alt, nur Lauf |
| Skating / Ercolina | keine Schwelle | Ercolina-Referenzleistung 270 W (Profil) ohne Testprotokoll |
| Garmin | keine Laktatschwelle, kein VO₂max geliefert | — |

Rad-, Lauf-, Ercolina- und Skatingwerte werden nicht gleichgesetzt: Schwellen gelten nur innerhalb ihrer Sportart (`TrainingModality.sportKey`).

## 12. Ausrichtung des Plans auf 50 km Skating

- **Unter der Woche Ercolina:** Ercolina zählt als skispezifisch; die Einheiten werden nach Inhalt eingeordnet (E2 Kraftausdauer = Doppelstock-Kraft, E1 = Technik). Zweimal pro Woche, nie an zwei Tagen hintereinander (XC-WOCHE-2).
- **Schnee am Wochenende:** seit heute in der Verfügbarkeit eingetragen. An Schneetagen bevorzugt der Coach Skating (XC-WOCHE-4); die lange Einheit kommt nicht vor dem Schneewochenende (XC-WOCHE-3).
- **Dosis:** Ohne Skieinheit in den letzten 90 Tagen gilt für Skating die Einstiegsdosis von 45 min (Schwellenintervalle mit Pausen bis 60 min). Erst echte Skieinheiten heben die Grenze; deshalb liegt die lange Einheit vorerst auf dem Rad.
- **Rad und Laufen:** Rad für Grundlage und Langzeitausdauer bei geringer Armbelastung; Laufen ist erlaubt, wird derzeit nicht gewählt.
- **Rollski:** im Verfügbarkeitsmodell nicht vorhanden – Lücke.
- **Armprobleme / Ausdauer:** Nicht als Diagnose hinterlegt. Hinweis aus den Daten: In der längsten Ercolina-Einheit (21.11., 46 min) sank die Arbeit pro Zug von 101 auf 94 J (−7 %).
- **Budget:** Der Plan nutzt im Mittel 5 h 53 min pro Woche der eingetragenen 14 h; freie Zeit ist gewollt.

## 14. Zielzeit 2:15:00

- Nötig sind 22,2 km/h im Mittel (2:42 min/km). Beste vergleichbare Aufzeichnung: 50,2 km in 2:52 h am 01.01.2026 (17,5 km/h, Technik und Strecke unbekannt) – rund 27 % langsamer als das Ziel, unter anderen Bedingungen.
- Längere Leistungsbeständigkeit: Zwei 50-km-Einheiten im Winter 2025/26 belegen die Dauer, nicht das Tempo.
- **Es fehlen:** ein aktueller Skating- oder Ercolina-Stufentest (z. B. mit dem Lactate Scout), die Technik der Skieinheiten, das bestätigte Streckenprofil 2027 und eine Rennerfahrung auf vergleichbarer Strecke. Daraus folgt keine Wahrscheinlichkeit und keine Garantie.

## Offene Entscheidungen für Jan

1. Bestätigung, dass die Tests 2021/22 deine eigenen sind.
2. Rollski als eigene Modalität aufnehmen (offen).
3. Ein aktueller Stufentest (Rad mit Favero oder Ercolina mit Lactate Scout) als Grundlage für Schwellen und Zielzeit.
