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
| Kraft | Karte „Kraft und Kurzzeitleistung“ | – | Kraft-/Kurzzeittests | keine gespeichert; Ercolina-Ausdauerwatt werden nicht in Maximalkraft umgerechnet |
| Technik | Ercolina-Zugleistung je Einheit (Doppelstock) | Einheitenliste / Trainingsdetail | GIULIA/Ercolina-Sessions | Videos und Technikfeedback nicht vorhanden |
| Verpflegung und Körperdaten | – | – | – | keine Daten erfasst |
| Ausrüstung und Bedingungen | – | – | – | keine Daten erfasst |
| Verbindungen und Datenstand | Status-Chip (letztes Training, Nächte mit Schlaf, Anzahl Lücken) | Datenstand: Einheiten je Quelle (gespeichert/freigegeben/im Trainingsbuch), Gesundheitswerte Tage mit Wert, was der Anbieter nicht liefert, Lücken | DB-Zählung + Garmin-Verbindungsstatus | – |

## Gleiche Zahl überall

- Wochenumfang: eine Funktion (`trainingSessions`) für Heute, Tagebuch und Plan/Ist.
- Plan: Heute, 7-Tage-Streifen, 14-Tage-Plan, Kalender und Trainingsdetail lesen denselben gespeicherten Tag inkl. `targets_json`.
- Intensitätsbezeichnung: eine Funktion (`workoutIntensityLevel/Label`).
- HF-Zonen: `heartRateZoneOf` (Olympiatoppen).
- Zeitraum: `Period` gilt gemeinsam für Umfang, Intensität, Belastung und Ercolina auf Heute.

## Herkunft

Gemessen (Gerät), selbst eingetragen (Check-in, Ziel, Budget), vom Gerät geschätzt (Garmin), von uns berechnet (HFmax-Schätzung, Leistungsbeziehung W≈a+b·HF, Lastmodelle) – die jeweilige Karte nennt die Herkunft in Untertitel oder Fußnote.
