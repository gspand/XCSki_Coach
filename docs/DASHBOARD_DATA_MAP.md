# Daten- und Ansichtenmatrix

Stand 0.15.0. Jede Zeile: Datenbereich → Übersicht (wo man ihn auf einen Blick sieht) → Detailansicht → Quelle → Grenzen. Alle Ansichten lesen pro Profil (`own-athlete` Jan, `karina-puercher` Karina); ein Profilwechsel baut die Seite mit den Daten nur dieses Profils neu auf.

Navigation: **Heute · Plan · Tagebuch · Analyse**. Datenstand über den Status-Chip oben auf Heute.

| Bereich | Übersicht (Heute) | Detail | Quelle | Grenzen / fehlend |
|---|---|---|---|---|
| Coach und Heute | Karte „Heutige Einheit“: Titel, Dauer, Sportart, Intensität, Zweck, Begründung, Ablauf (`PhaseBar`), Vorgaben Hauptteil (W / bpm / mmol/L), „Training öffnen“, „Alle Vorgaben und Steuerung“ | Trainingsdetail (Coach), Vorgabentabelle `targets_view.dart` | `xc_coach_plan_day` (heutiger Tag, `targets_json`) | Check-in-Rückmeldung im Coach-Detail; Entscheidungsverlauf als Plan-Revisionen |
| Planung und Zeit | „Die nächsten 7 Tage“ (Woche 1/2), Summe geplanter Zeit | Plan-Tab: 14-Tage-Plan mit Begründung und Änderungsverlauf, Monatskalender, Wochenauswertung | `CoachPlan.days/validOn`, Wochenbudget `xc.budget.<id>.weeklyMinutes` | Saisonplan nur als Phasenangabe des Ziels |
| Wettkampfziel | Karte „Mein Ziel“: Rennen, Distanz, Technik, Zielzeit, Tage bis zum Start, Phase, Einordnung, Quelle | Ziel-Editor | Ziel im Archiv + `xc.goal.<id>.source` | keine persönliche Rennzeitprognose (ausdrücklich so beschriftet) |
| Aktivitäten | Umfang je Woche (gestapelt nach Sport, Plan als Umriss) | Tagebuch (Plan/Ist je Tag, Woche blätterbar), Einheitenliste, Trainingsdetail mit Karte/Kanälen | `xc_normalized_session` → `trainingSessions` (parallele Aufzeichnungen einer Einheit zählen einmal; Strava-Archiv ab 2019 freigegeben) | Ercolina-Protokoll pro Einheit nicht gespeichert |
| Ausdauer und Belastung | Intensität nach Puls (Zonenanteile, Anteil mit Puls), Belastung akut/chronisch | Analyse: Belastung und Form, Intensität und Reize, Sportarten 7/28/90 Tage | HF-Stream je Einheit, HFmax (Schätzung `xc-estimate` 196 bpm oder gemessen), Lastmodell (Banister-TRIMP bzw. mechanische Arbeit) | Zeit ohne Puls ist keiner Zone zugeordnet und wird so genannt |
| Leistung und Diagnostik | Leistungsprofil: LTP1/LTP2 Rad, LTP2 Laufen, Ercolina-Schwelle, Skating-Schwelle, HFmax, Ski-Saison – jeweils mit Datum/Herkunft | Diagnostik | `xc_performance_test`, `threshold_result`, `profile.<id>.estimate`, bestätigte Tests `xc.test.<id>.confirmed` | Skating-Schwelle „nicht gemessen“ |
| Laktat | Laktat-Stufentests: echte Proben je Test, Schwellenlinien | Diagnostik / Testdetail | Stufen der Leistungstests (Lactate Scout / Rekonstruktion) | Linien verbinden nur Proben, keine erfundene Kurve |
| Erholung | Schlaf, HRV nachts, Ruhepuls als kleine Zeitreihen 14 Tage, Anzahl Nächte mit Wert | Analyse: Erholung letzte Nacht / 28 Tage, Datenstand | Garmin-Push (`xc_observation`) ab Verbindung 22.11.2026 | ältere Werte nur über Garmin-Datenexport (ZIP); Garmin-Rückabruf = HTTP 412 (Enterprise) |
| Frauengesundheit | – (bewusst nicht auf Heute) | Profilmenü „Zyklus & Befinden“, nur wenn für das Profil zutreffend (Karina) | eigene Eingaben | nur im eigenen Profil sichtbar |
| Kraft | Karte „Kraft und Kurzzeitleistung“ | Ercolina | beste Zyklusleistung (Arbeit ÷ Zeit) je Dauerfenster, letzte 4 Wochen gegen die 4 davor | Trainingsaufzeichnungen, keine Maximaltests; keine Umrechnung in Maximalkraft |
| Technik | Ercolina-Zugleistung je Einheit (Doppelstock) | Einheitenliste / Trainingsdetail | GIULIA/Ercolina-Sessions | Videos und Technikfeedback nicht vorhanden |
| Verpflegung und Körperdaten | – | – | – | keine Daten erfasst |
| Ausrüstung und Bedingungen | – | – | – | keine Daten erfasst |
| Verbindungen und Datenstand | Status-Chip (letztes Training, Nächte mit Schlaf, Anzahl Lücken) | Datenstand: Einheiten je Quelle (gespeichert/freigegeben/im Trainingsbuch), Gesundheitswerte Tage mit Wert, was der Anbieter nicht liefert, Lücken | DB-Zählung + Garmin-Verbindungsstatus | – |

## Neue Übersichten auf Heute (0.19.0)

| Element | Inhalt | Quelle | Grenzen |
|---|---|---|---|
| Kennzahlenleiste | Prognose vs. Ziel, Fitness (42-Tage-Last vs. vor 4 Wochen), HRV/Ruhepuls/Schlaf letzte Nacht gegen den persönlichen Normalbereich (Mittel ± 1 SD der 60 Tage davor), Woche Ist/Plan | `lib/overview_insights.dart`, Garmin-Tageswerte, Lastmodell, gespeicherter Plan | Normalbereich erst ab 14 Werten |
| Stand im Vergleich | 28 Tage jetzt / davor / vor 52 Wochen | `lib/form_compare.dart` | — |
| Weg zum Ziel | Prognose wöchentlich über 12 Monate, Zielzeit, Band Platz 3 AK | `RaceEstimate.timeline`, `lib/steiralauf_results.dart` | keine Prognose vor der ersten rennähnlichen Einheit |
| Saisonvergleich | kumulierte Stunden je Saison (1. Mai–30. April) seit 2019/20 | Garmin und Ercolina | Daten ab 2019 |
| Erholung | Schlaf, HRV, Ruhepuls mit Normalbereich als Band | Garmin | Lücken bleiben leer |

Trainingsdaten zählen ab 1.1.2019; ältere Garmin-Aktivitäten werden weder geladen noch angezeigt.

## Fähigkeiten Ist/Soll (0.21.0)

| Fähigkeit | Ist | Soll | Quelle |
|---|---|---|---|
| Aerobe Kapazität | Garmin-VO₂max (Laufen) | VO₂max × Prognose ÷ Zielzeit | Garmin, `RaceEstimate` |
| Grundlage | lockere Stunden 28 Tage | ≥ 12 h | Coach-Zustand |
| Langzeitausdauer | Skieinheiten ≥ 90 min, Skiumfang 28 Tage | ≥ 4 h bzw. ≥ 6 h (Coach-Schwelle) | Coach-Zustand |
| Schwelle | Ercolina 8–20 min, Radtest LTP2 | aktueller Stufentest | Ercolina, Laktattests |
| Anaerobe Kapazität / Schnelligkeit | Ercolina 31–120 s / ≤ 30 s | Maximaltest fehlt | Ercolina |

Spalte „Training“: Minuten im gespeicherten 14-Tage-Plan je Zweck (`PlanDay.purpose`). `lib/performance_profile.dart`.

## Erholung im Überblick (0.26.0)

| Element | Inhalt | Quelle |
|---|---|---|
| Erholung heute | Status und Signale der letzten Nacht wie im Coach | `ObjectiveRecoveryContext` |
| Kacheln | Ø 7 Tage, Abweichung zum Normalbereich (60 Tage bis gestern) | Garmin |
| Verläufe | Tageswert, 7-Tage-Mittel, Normalband, linearer Trend je 4 Wochen | Garmin |
| Schlafphasen | Tief/REM/leicht, Ø je Nacht und Woche | Garmin sleep |
| Training und Erholung | Wochenstunden gegen HRV-Wochenmittel; HRV/Ruhepuls am Morgen nach Ruhetag, < 75 min, ≥ 75 min | Garmin, Ercolina, Sessions |
| Wochenwerte | Training, HRV, Ruhepuls, Schlaf, Schlafwert, Body Battery, Stress | Garmin, Sessions |

## Gleiche Zahl überall

- Wochenumfang: eine Funktion (`trainingSessions`) für Heute, Tagebuch und Plan/Ist.
- Plan: Heute, 7-Tage-Streifen, 14-Tage-Plan, Kalender und Trainingsdetail lesen denselben gespeicherten Tag inkl. `targets_json`.
- Intensitätsbezeichnung: eine Funktion (`workoutIntensityLevel/Label`).
- HF-Zonen: `heartRateZoneOf` (Olympiatoppen).
- Zeitraum: `Period` gilt gemeinsam für Umfang, Intensität, Belastung und Ercolina auf Heute.

## Herkunft

Gemessen (Gerät), selbst eingetragen (Check-in, Ziel, Budget), vom Gerät geschätzt (Garmin), von uns berechnet (HFmax-Schätzung, Leistungsbeziehung W≈a+b·HF, Lastmodelle) – die jeweilige Karte nennt die Herkunft in Untertitel oder Fußnote.
