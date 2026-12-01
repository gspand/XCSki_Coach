# Abnahme der eigenständigen XC-Plattform

Stand 26.11.2026. **Teillieferung.** Die folgenden Nachweise stammen von einem Mac, dem tatsächlichen GIULIA-v31-Archiv, seinem redigierten Vergleichsstand und separaten synthetischen Regressionen. Eine bestandene Softwareprüfung weist genau den beschriebenen Pfad nach. Neu verbundene reale Uhren, Labortests, bestehende Garmin-Konten und fachliche Freigaben haben eigene Abnahmebedingungen.

## Aktualisierung mit der privaten Mac-Version 0.31.0

- Aufgeklappte Einheit (Plan): „Warum genau diese Einheit“ (Ziel und Gründe als Punkte), „Auf welcher Basis“ (Phase, Test/Proben, nächster Kalibrierschritt), „So gehst du vor“ (Vorgaben, Steuerung) und ein Laktat-Block: messen ja/optional/nicht nötig, warum, wann, was bei zu hohem und zu niedrigem Wert. Studien und Änderungen sind eingeklappt.
- iPhone und Android: eigenes App-Icon (alle Plattformen, Android adaptiv), Testpakete `Testversion-0.31.0` (Entwickler-IPA mit Watch-App, Universal-APK) mit Installationsskripten und Anleitung (`docs/MOBILE_TEST.md`). Integrationstest Erststart → Heute/Plan/Tagebuch bestanden im iOS-Simulator (iPhone 17, iOS 27) und Android-Emulator (API 35); Release-APK im Emulator installiert, gestartet und als Update ohne Datenverlust installiert. Physische Geräte noch offen (iPhone beim Bau nicht erreichbar).
- Laktat-Hinweise sind Teil der gespeicherten Vorgaben (`LactateAdvice`); Technik-Einheiten und Ercolina-Stufen unter 3 min haben kein Laktatziel.

## Aktualisierung mit der privaten Mac-Version 0.30.0

- Urlaub & Zeiträume (XC-URLAUB-1): ein Eintrag von–bis mit Art (Trainingsblock, Form halten, Pause; der Coach empfiehlt eine), Zeit pro Tag und Sportarten; der Plan plant ihn als Block über die Wochengrenze (Erholungstag nach drei Belastungstagen, harte Tage mit Abstand, Grenze 1,5 × Tagesschnitt mit Schalter „Ohne Begrenzung“). Plantage zeigen „Urlaub · Trainingsblock · Tag 2/7“. Im Alternativen Training „Heute auf die Loipe?“ legt einen Skitag an. Regression `test/plan_span_test.dart`.
- Watt aus Laktat (XC-LAKTAT-2): Ercolina-Schwelle und Rad-Watt aus eigenen Proben mit Leistung.
- Einzelprobe senkt LT1 (XC-LAKTAT-3): eine Probe über dem LT1-Laktat (Minute oder Uhrzeit, Puls/Watt aus der Aufzeichnung) senkt Puls und Watt der kommenden lockeren und Grundlageneinheiten für 28 Tage, mit Begründung.
- Analyse › Laktat: Stufentests und „Laktat im Training“ je Sportart (Puls, Leistung) mit Kurve und LT1/LT2.
- Letzte Einheiten (Analyse) öffnen die Einheit im Detail.

## Aktualisierung mit der privaten Mac-Version 0.29.0

- Coach-Chat („Coach fragen“) vollständig entfernt (Menü, Heute, Athletenzustand).
- Eingangsfrage „Kann deine Uhr Skating aufzeichnen?“ (XC-UHR-1): Bei „Nein“ bleiben neue „klassische“ Garmin-Einheiten „Technik offen“, bis sie zugeordnet sind (Tagebuch-Karte mit Einzel- und Sammelzuordnung, Einheit im Detail). Die Zuordnung überlebt erneute Importe. Jan: Forerunner 265, ab 10.8.2026.
- Einheit im Detail (`lib/session_analysis.dart`), aus Tagebuch („Auswertung“) und Trainingsbuch: Kennzahlen, synchronisierte Verläufe (Puls in Zonenfarben, Tempo/Pace bzw. Leistung, Schlagfrequenz, Höhe) mit gemeinsamem Ablesefeld, Runden, Zeit in Zonen, Strecke nach Pulszone, Belastung (TRIMP), Entkopplung, Effizienz, Laktatproben, Plan gegen Durchführung mit Zeit im Zielbereich. Ercolina mit Zugleistung je Schlag und Brustgurtpuls.
- Laktat in allen Sportarten (XC-LAKTAT-1): Proben je Einheit mit Puls und Watt; eigene Puls-Laktat-Beziehung je Sportart setzt die Pulsbereiche; Laktatbereiche und Messhinweis auch für Ski, Ercolina und Sportarten ohne Stufentest.
- Schnee mindestens die eigene Mindestdauer (XC-SKI-MIN, Standard 60 min, aus langer Skihistorie 90 min); harte Einheiten auf Schnee mindestens 90 min: Katalog, Dosis und Machbarkeit; Intensität auf Schnee mit ruhigem Auffüllen.
- Vorschau: Seiten „einheit“, „dunkel-einheit“, „einheit-ercolina“; `XC_PREVIEW_PAGES` wählt Seiten aus.

## Aktualisierung mit der privaten Mac-Version 0.28.0

- Datenfehler behoben: Garmin-Sportarten wie „road_biking“, „virtual_ride“, „skate_skiing_ws“, „hiking“ blieben „unbekannt“ – bei Jan 655 Einheiten, darunter 323 Rennradfahrten (807 h). Beim ersten Start werden gespeicherte Einheiten einmal neu zugeordnet (`xc.sport.classification=v2`). Regression `garmin_sport_types_test.dart`.
- Sollwerte und Umfang aus dem Wochenbudget (XC-UMFANG-1), Wiedereinstieg nach der Saisonpause (XC-DOSIS-SAISON), zwei lange Einheiten pro Woche (XC-WOCHE-2). Jans Woche 30.11.–6.12.: 7,9 h (vorher 6,8 h), Wochenende 2 h Skating + 1,5 h klassisch; die Ski-Dosis steigt mit jedem Skitag.
- Neue Seite „Belastung im Überblick“ (`lib/load_analysis.dart`): Status mit Form, akut : chronisch und Umfang; Umfang und Intensität je Woche; Fitness/Ermüdung/Form; Belastungssprünge; lange Einheiten; Monotonie; Wochentabelle. Erreichbar über „Belastung“ und „Umfang“ (Analyse) sowie die Karten auf Heute.
- Erklärtexte unter Karten und Diagrammen hinter ⓘ (`XcInfo`); die Karten zeigen nur Diagramm und Kennzahl.
- Zyklusangepasstes Training (XC-ZYKLUS-1) mit Garmin-Zyklusdaten (`lib/garmin_cycle.dart`).

## Aktualisierung mit der privaten Mac-Version 0.27.0

- Harte Reize richtig zugeordnet (XC-HIT-2): neue Familien Lauf VO₂max-Bergintervalle, Rad VO₂max, Rad- und Lauf-Schwelle. Jans 14 Tage am 28.11.: Rad VO₂max 5 × 4 min (245–275 W, 172–183 bpm; LT2 232 W / 169 bpm) am 30.11., Rad-Schwelle 3 × 10 min (215–225 W, 160–166 bpm) am 7. und 11.12.; vorher fehlte in Woche 2 jeder harte Reiz.
- Pausen in Intervallbeschreibungen wie „je 3 min aktiver Pause“ werden erkannt (vorher wurde z. B. „10 min lockeres Auslaufen“ als Pause gelesen).

## Aktualisierung mit der privaten Mac-Version 0.26.0

- Neue Seite „Erholung im Überblick“ (`lib/recovery_analysis.dart`): Klick auf „Erholung · 28 Tage“ und „Erholung · letzte Nacht“ (Analyse) sowie auf die Erholungskarte (Heute) öffnet die Gesamtauswertung statt Garmin; Garmin bleibt oben rechts erreichbar und für fehlende Daten.
- Inhalt: Zeitraum 4 W / 12 W / 6 M / 1 J; Erholung heute mit Signalen und Datenlage; 6 Kacheln (Ø 7 Tage gegen Normalbereich); Verläufe HRV, Ruhepuls, Body Battery, Stress, Atemfrequenz mit Tageswert, 7-Tage-Mittel, Normalband und Trend je 4 Wochen; Schlaf und Schlafphasen je Woche; Trainingsumfang gegen HRV-Wochenmittel; HRV und Ruhepuls am Morgen nach Ruhetag, lockerem und langem Tag; Wochentabelle mit Abweichungen farbig.
- Normalbereich wie auf Heute: 60 Tage bis gestern, ab 14 Messungen. Fehlende Nächte bleiben Lücken. Regression `test/recovery_analysis_test.dart`; Vorschauseiten „erholung“ und „dunkel-erholung“.

## Aktualisierung mit der privaten Mac-Version 0.25.0

- Gesamtgestaltung neu: Schrift Inter, Seitenleiste mit Athletenwechsel und Renn-Countdown statt Material-Leiste, einheitliche Flächen mit weichem Schatten, Hero-Verläufe, Symbol-Kacheln, Kapsel-Knöpfe und Umschalter, neue Heute- und Ziel-Karte, gleich hohe Kennzahl-Kacheln, Wochenkarten ohne Trennung mitten im Wort. Geprüft an allen Vorschauseiten (hell, dunkel, Tablet, Handy, große Schrift) mit echten Daten.

## Aktualisierung mit der privaten Mac-Version 0.24.0

- „Wo du stehst und wo du hinmusst“ neu gestaltet: dunkles Zielfeld mit erreichbarer Spanne (Jan: 2:16–2:24 h), Platz 3 AK 2:22 (−9 %) und Ziel 2:15 (−14 %); Rennzeit-Leiste mit den drei Hebeln (VO₂max −5 bis 8 min, Skitechnik −5 bis 8 min, Schwelle/Ausdauer −3 bis 5 min) und Marken; Fähigkeiten als Kacheln mit Ist ÷ Soll-Balken; Schwerpunkte und fehlende Tests als Chips. Geprüft hell, dunkel, Tablet, Handy und große Schrift.
- 0.24.1: Leseanleitung unter der Rennzeit-Leiste (farbig = mindestens, bis 2:24; schraffiert = zusätzlich, wenn alle Hebel voll greifen, bis 2:16; Marken), je Hebel „warum schneller“ und „Training“; Erklärzeile zu Balken und Status der Fähigkeiten.

## Aktualisierung mit der privaten Mac-Version 0.23.0

- „Fähigkeiten: Ist und Soll“ mit Rückstand nach Hebeln (XC-PROFIL-1). Jan am 28.11.: Prognose 2:37:22 → Ziel 2:15:00 = 14 % (22 min); für Platz 3 AK (Median 2:22:38) 9 %. Hebel: VO₂max 53,9 → 56,9 (Vorjahr) 3–5 %, Skitechnik/Skikilometer 3–5 % (0 h Schnee in 28 Tagen), Schwelle/Ausdauer 2–3 % – zusammen 8–13 %: Top 3 AK erreichbar, wenn alle Hebel greifen; 2:15 nur mit zusätzlich guten Bedingungen.
- VO₂max-Soll realistisch (Vorjahr, mindestens +3 %) statt „≈ 62,8“; neue Zeile Skitechnik; Langzeitausdauer zählt nur Skieinheiten ≥ 90 min; Schwelle ohne Skating-Test „offen“ statt „erreicht“.

## Aktualisierung mit der privaten Mac-Version 0.22.0

- Diagramme neu (alle Linien-, Balken- und Laktatdiagramme): runde Achsenwerte statt Minimum/Mitte/Maximum (vorher z. B. 65/473/880 W), mehrere Datumsmarken, Fadenkreuz mit schwebendem Ablesefeld bei Hover und Tippen, Balken-Hover mit Werten je Sportart bzw. Zone. Regression `test/chart_test.dart`.
- Neu: „Fitness, Ermüdung und Form“ (Form in % der Fitness mit Aufbau-Band) und Intensität je Woche (locker/mittel/hart/ohne Puls).
- Laktat-Stufentests: monotone Kurve durch die echten Proben, 2/4-mmol-Referenzlinien, Schwellen mit Wert, Legende auch für Rad.
- Ercolina-Karte: Dauerleistung je Einheit mit Trend (Mittel aus 5 Einheiten) statt der verrauschten Zugspitze; 0-W-Aufzeichnungen ausgeblendet.
- Dunkle Darstellung: Analyse, Garmin-Kacheln, Datenstand und Garmin-Panels hatten feste helle Farben (weiße Karten, unlesbare Texte); jetzt gemeinsame Palette. Vorschau prüft zusätzlich „dunkel-analyse“.
- Vorschau nutzt den Coach der App (mit Garmin-Erholung); „Keine Basis“ in der Analyse war ein Vorschau-Artefakt.

## Aktualisierung mit der privaten Mac-Version 0.21.0

- Heute „Wo du stehst und wo du hinmusst“: Fähigkeiten Ist/Soll mit Lücken, Trainingsschwerpunkten des Coaches, fehlenden Tests und den Minuten im 14-Tage-Plan je Zweck (XC-PROFIL-1). Jan am 27.11.: VO₂max 53,9, für 2:15 h ≈ 62,8 (Lücke); Grundlage 11,3 h/28 Tage (Lücke, Soll 12 h); Langzeitausdauer 0 h lange Skieinheiten in 28 Tagen (Lücke, Saisonbeginn); Schwelle: Radtest von 2021 (Lücke).
- „Kraft und Kurzzeitleistung“ zeigt jetzt die Ercolina-Zyklusleistung je Dauer (≤ 30 s bis > 20 min), letzte 4 Wochen gegen die 4 davor.
- Plan: harter Reiz im Rhythmus (XC-NEED-HIT) und Ercolina-EB als hart (XC-INT-EB). Jans 14 Tage hatten vorher 0 harte Einheiten, jetzt 4 (etwa zwei pro Woche), Mittwoch/Donnerstag weiter frei.
- Viel klassisch laufen (XC-WOCHE-8) als Schalter im Plan; für Jan eingeschaltet.
- Alternatives Training (XC-ALT-1): Knopf auf Heute und an jedem künftigen Plantag, zwei Vorschläge ohne Langlauf, Auswahl plant den Tag neu.
- Behoben: Vorschlagsblatt brach auf schmalen Bildschirmen (Spacer ohne Höhe) und war auf dem Mac nur 640 px breit.

## Aktualisierung mit der privaten Mac-Version 0.20.0

- Plan neu: Kennzahlen (Training, pro Woche, intensiv, Ruhetage), je Woche eine Karte mit Mini-Zeitleiste und Summen, kompakte Tageszeilen mit Sportsymbol und Chips; Änderungen als eine Zeile je Woche, Details, Studien und Verlauf aufklappbar.
- Tagebuch neu: Kennzahlen (geplant, durchgeführt in % des Plans, je Sportart), Balken Plan/Ist je Tag, Tageszeilen „Geplant | Durchgeführt“ mit Ø-Puls und Distanz; leere Tage einzeilig; neuer Zustand „Anders als geplant“ (andere Sportart als geplant).
- Literatur: Walther et al. 2025 steuert den Abstand intensiver Einheiten (mind. zwei lockere Tage); weitere Befunde erscheinen als „Grundlage aus Studien“ im Plan. Übersicht in COACH_RULES.md.

## Aktualisierung mit der privaten Mac-Version 0.19.0

- Daten ab 2019: 48 Garmin-Aktivitäten vor 2019 (2012, 2018) entfernt; der Garmin-Abruf fragt Aktivitäten nur noch ab 1.1.2019 an.
- Heute: Kennzahlenleiste (Prognose, Fitness, HRV, Ruhepuls, Schlaf, Woche) mit persönlichem Normalbereich, „Weg zum Ziel“ (Prognose über 12 Monate gegen Zielzeit und Platz 3 AK), „Saisonvergleich“ seit 2019/20, Erholung mit Normalbereichsband; Liniendiagramm mit Zeitformat, Band, Fläche und echten Strichlinien. Geprüft hell/dunkel, 390/768/1440 px mit echten Daten.

## Aktualisierung mit der privaten Mac-Version 0.18.0

- Nur Garmin: Für Jan ist das Strava-Archiv aus (`xc.history.strava.own-athlete=0`); Trainingsbuch, Coach und Prognose nutzen Garmin (Aktivitäten ab 2012, Tageswerte ab 2019) und Ercolina. Hinweis: 2024/2025 enthielt Strava Einheiten, die nie in Garmin Connect waren (2024: 233 h Strava, 49 h Garmin).
- Garmin-Historie: Der Knopf startet nur noch den Hintergrundabruf (kein zweiter Tokenbezug mit altem Erneuerungstoken); nach unerwarteten Fehlern neuer Versuch nach 2 Minuten (bis zu 5-mal).
- Stand im Vergleich: Heute zeigt die letzten 28 Tage gegen die 28 Tage davor und dieselben 28 Tage vor 52 Wochen (Training, Ski, Einheiten, Ruhepuls, HRV, Schlaf, VO₂max), `lib/form_compare.dart`.
- Ziel Top 3 AK (XC-ZIEL-2) aus den Steiralauf-Ergebnissen 2015–2026; Richtzeit 2:20:00.
- Prognose folgt Garmins VO₂max (XC-PROGNOSE-1).
- Mittwoch kurz, Donnerstag Ruhetag (XC-WOCHE-7); Rad/Rolle höchstens 90 min (XC-LIMIT-1).

## Aktualisierung mit der privaten Mac-Version 0.17.0

- Garmin-Anmeldung: Jans vier Versuche am 27.11. (14:43–14:44) beantwortete Garmin mit HTTP 401 `INVALID_USERNAME_PASSWORD` – Garmin hat E-Mail/Passwort abgelehnt, keine Bot-Sperre (in WebKit nachgeprüft: ein Versuch mit erfundenem Konto ergibt dieselbe Antwort). Die Anmeldeseite meldet Garmins Antwort jetzt in Klartext (falsches Passwort, Bestätigungscode, Sicherheitsprüfung, zu viele Versuche) und übernimmt das Ticket auch direkt aus Garmins Erfolgsantwort; die letzte Antwort steht ohne Zugangsdaten unter `xc.personal.<id>.loginDiagnostic`.
- Garmin-Historie: Jans Anmeldung gelang um 15:05; alle 1.287 Garmin-Aktivitäten seit 22.01.2019 kamen an. Danach brach der Abruf ab, weil 1.287 genau 13 volle Seiten à 99 sind und Garmin die leere 14. Seite mit einer Fehlerantwort beantwortet, die der Code als Liste erwartete. Behoben; außerdem beendet ein einzelner nicht lesbarer Tag einer Datenart den Abruf nicht mehr (fünf Fehltage in Folge → Datenart für diesen Lauf aus), der Fortschritt steht in `xc.personal.<id>.historyStatus`, und die Historie lädt nur die Kernwerte (Tagesübersicht, Schlaf, HRV, VO₂max).
- Rennzeitschätzung (XC-PROGNOSE-1): Jan ≈ 2:34 h für 50 km aus dem 31.01.2026; für 2:15:00 fehlen rund 19 min (12 %). Die bisherige Einordnung „Realistisches Skilanglauf-Ziel“ war eine allgemeine Geschwindigkeitsgrenze ohne persönliche Daten und erscheint nur noch so beschriftet, wenn keine Schätzung möglich ist.
- Ausblick (XC-WOCHE-6): Heutiges echtes Training ersetzt die heutige Planannahme für Belastung und Wochenbudget der Folgetage.
- Begründung zeigt die Datengrundlage des Bedarfs, z. B. „Entwicklungsbedarf aus deinen Daten: Aerobe Grundlage (3,9 h aerober Umfang beobachtet; unsicher, weil Trainingsdaten fehlen)“; unveränderte Plantage übernehmen die neue Begründung ohne Änderungsvermerk.
- Schreibgeschützte Archive berechnen den Plan ohne Speichern (`GiuliaDatabase.isReadOnly`).

## Aktualisierung mit der privaten Mac-Version 0.16.0

Garmin-Anmeldung wie in der Garmin-Connect-App (Garmin › „Mit Garmin anmelden“): echte Garmin-Seite in WebKit, Token im Schlüsselbund, danach lädt ein Hintergrundjob alle Aktivitäten und Tageswerte (Ruhepuls, Stress, Body Battery, Schritte, Schlaf, HRV, VO₂max) ab 1.1.2019, wartet Abruflimits ab und setzt nach Neustart fort. Vorhandene Einheiten werden nicht überschrieben. Details und Nachweise in [CONNECTORS.md](CONNECTORS.md). App-Tests 60, Kern-Tests 286, macOS-Integrationstest der Anmeldeseite bestanden; echter Login mit Jans Konto steht aus.

## Aktualisierung mit der privaten Mac-Version 0.15.0

Priorität 1 „Optik und grafische Gesamtübersicht“: gemeinsames Designsystem ([DESIGN_SYSTEM.md](DESIGN_SYSTEM.md)) mit hellem und dunklem Modus, Navigation Heute · Plan · Tagebuch · Analyse. Heute zeigt die heutige Einheit mit Ablauf und Vorgaben (W / bpm / mmol/L), das Ziel, die nächsten 7 (bzw. 14) Tage und darunter grafisch Umfang je Woche (Plan/Ist), Intensität nach Puls, Belastung, Leistungsprofil, Ercolina, Laktat-Stufentests (echte Proben), Erholung (Schlaf, HRV, Ruhepuls mit Lücken) und Kraft. Datenmatrix in [DASHBOARD_DATA_MAP.md](DASHBOARD_DATA_MAP.md), geprüfte Renderings (390/768/1440 px, 160 % Schrift, dunkel, Jan und Karina) und bekannte Lücken in [UI_REVIEW.md](UI_REVIEW.md). Alle App-Tests (55) und Kern-Tests (286) bestanden.

## Aktualisierung mit der privaten Mac-Version 0.14.0

Jan bestätigte am 27.11.2026, dass die Tests vom 18.02.2021 (Rad) und 12.03.2021, 24.09.2021, 25.02.2022 (Lauf) seine eigenen sind (`xc.test.<id>.confirmed`); die Vorgaben nennen sie als eigene Tests. Garmin-Anbindung geprüft: Die XC-Verbindung arbeitet (Serverprüfung alle 15 min ohne Fehler, keine offenen Lieferungen); Diary, GIULIA und XC nutzen dasselbe Garmin-Programm (Business Starter, OAuth 2 mit PKCE, Push), historische Daten sind dort eine Enterprise-Funktion. Neu: Trainingswoche mit Plan und Durchführung je Tag (`lib/plan_actual.dart`, `lib/week_plan_actual.dart`) mit den Zuständen Durchgeführt, Teilweise, Ausgelassen, Keine Aufzeichnung, Geplanter Ruhetag, Zusätzlich trainiert, Ohne Plan; Aufzeichnungen mit < 20 min Abstand bilden eine Trainingseinheit mit ihren Quellen; Puls als Zeit im Zielbereich des Hauptteils statt als Mittel über alle Abschnitte; Laktat nur als echte Probe. Messkette der Ercolina in [MESSKETTE_ERCOLINA.md](MESSKETTE_ERCOLINA.md); Ercolina-Vorgaben als Zyklusleistung gekennzeichnet.

## Aktualisierung mit der privaten Mac-Version 0.13.0

Persönliche Trainingsvorgaben (XC-ZIEL-1) je Abschnitt auf Heute, Plan, Kalender und Coach-Detail aus dem gespeicherten Plan (`targets_json`). Live-Archiv: „Rad Grundlagenausdauer 60 min“ am 27.11. = Einrollen 10 min (95–120 W, 106–123 bpm), Hauptteil 45 min (125–145 W, 125–138 bpm, 1,1–1,7 mmol/L), Ausrollen 5 min; Grundlage Radtest 18.02.2021 (Zuordnung unbestätigt) und eigene Fahrten mit Leistungsmessung. Skating ohne Laktatziel mit Kalibrierschritt, Ercolina mit Geräteschwelle 84 W. Wochenbudget 600 min als Obergrenze (XC-WOCHE-5). Garmin-Gesundheitsdaten 08.–25.11. am Server nicht gespeichert (nur XC-Verbindung nimmt sie an). Ercolina-Pulsspitzen nur innerhalb der Einheit; Nachnormalisierungsmarker nur nach fehlerfreiem Lauf. 53 App- und 286 Kerntests bestanden.

## Aktualisierung mit der privaten Mac-Version 0.12.0

Antworten auf den Fragenkatalog in [FRAGENKATALOG_ANTWORTEN.md](FRAGENKATALOG_ANTWORTEN.md). Korrigiert: Ercolina-Brustgurtpuls erreicht das Trainingsbuch (32 Einheiten), Ercolina-Technik nach Zugmehrheit, gleichzeitige Kardio-Aufzeichnung wird nicht doppelt gezählt, HFmax-Schätzung erst ab 30 Einheiten (Karina sonst 138 bpm aus 7 kurzen Einheiten), Schneetage am Wochenende (XC-WOCHE-3, XC-WOCHE-4), Herkunft des Wettkampftermins sichtbar. Live-Archiv: Wochenendverfügbarkeit um Skating und Klassisch ergänzt, der gespeicherte Plan erhielt dadurch Version 2 mit Vorher-Hinweis. 49 App- und 286 Kerntests bestanden (Wochentest um Schneewochenende erweitert).

## Aktualisierung mit der privaten Mac-Version 0.11.0

Korrekturauftrag aus der Komplettanweisung v1.4. (1) Ein zusammenhängender, gespeicherter Plan für heute und 13 Folgetage (XC-PLAN-1): Für Jan 14 Tage mit 11 h 5 min Training und 2 ausdrücklichen Ruhetagen, keine ungeplanten Tage; Neustart liefert dieselben Tage und Versionen; eine selbst eingetragene Einheit erzeugt eine neue Version mit Vorher-Hinweis (coach_plan_test). Heute-Ansicht, Vorschau, Plan-Tab, Monatskalender, Wochenauswertung und Coach-Ausblick lesen denselben Plan; die Intensitätsbezeichnung stammt aus einer gemeinsamen Funktion. (2) Datenabgleich Quelle → Anzeige für seit 2019 und für 22.–27.11. in [DATENABGLEICH.md](DATENABGLEICH.md) und in der App unter Datenstatus; Garmin lieferte für 23.–25.11. nichts. (3) Startseite „Heute“ mit genau drei Bereichen (Heute, Die nächsten Tage, Mein Ziel) plus Profil, Datum und Datenstatus; Belastung, Erholung, Historie und alle Detailkarten im Tab „Analyse“. Navigation Heute · Plan · Verlauf · Analyse · Trainingsbuch · Coach. (4) Pulszonen nach Olympiatoppen (XC-HF-2). (5) Tagessummen eines laufenden Tages werden nicht mehr als 0 gezeigt. Gerendert mit einer Kopie des Live-Archivs für beide Profile auf 390 bis 1680 Punkten und 160 % Schrift ohne Layoutüberlauf; 48 App- und 285 Kerntests bestanden. Signiert mit dem Apple-Development-Zertifikat, damit der Schlüsselbundzugriff über Updates erhalten bleibt. Offen: dunkler Modus, Tablet- und Watch-Abnahme, sportfachliche Prüfung der Wochenumfänge.

## Aktualisierung mit der privaten Mac-Version 0.10.0

Auf ausdrücklichen Wunsch fließt Jans eigene, bereits archivierte Trainingshistorie ab Jänner 2019 (1.355 Strava-Einheiten, rund 2.285 h) in Trainingsbuch, Übersicht und Coach ein. Die Freigabe gilt nur für sein Profil und kann unter „Daten“ zurückgenommen werden. Aus der Historie werden HFmax (196 bpm) und aus den Garmin-Nächten der Ruhepuls (43 bpm) als Schätzung abgeleitet (XC-HF-1), damit Banister-TRIMP und Pulszonen rechnen. Die Übersicht zeigt neu die Trainingshistorie seit 2019 (Monate nach Sportart, Jahressummen, Lücken). Mit der Historie plante der Coach viermal dieselbe Ercolina-Einheit in einer Woche; die Abwechslungsregel XC-WOCHE-2 verhindert das. Gesundheitswerte vor dem 22.11. fehlen weiter, bis der Garmin-Datenexport importiert ist. 46 App- und 285 Kerntests bestanden; Vorschau mit einer Kopie des Live-Archivs auf 390 bis 1680 Punkten und 160 % Schrift ohne Layoutüberlauf.

## Aktualisierung mit der privaten Mac-Version 0.9.0

Übersicht als Cockpit (Wochenplan Ist/Plan, Belastung 90 Tage, Umfang 12 Wochen, Erholungstrends 28 Tage, letzte Einheiten, Erholung der letzten Nacht) für 390 bis 1800 Punkte und 160 % Schrift mit einer Kopie des Live-Archivs gerendert. Der Plan-Tab und der Monatskalender enthalten die Coach-Tage der nächsten Woche. Prüfung der Wochensumme „10,7 h in acht Wochen“ am Live-Archiv: Der Wert stimmt für die vorhandenen Aufzeichnungen (Ercolina, Garmin ab 22.11.); Strava endet am 04.10. und ist für Coach und Analyse gesperrt, Garmin lehnt die historische Lieferung mit HTTP 412 ab. Leere Wochen werden jetzt schraffiert und mit Quelle benannt. Neu ist der Import des Garmin-Datenexports (`importGarminExport`): Tageswerte, Schlaf, HRV, VO₂max, Gewicht und FIT-Aktivitäten, synthetisch geprüft (garmin_export_import_test) einschließlich erneutem Import ohne Doppelung. Die Feldnamen sind gegen einen echten Export dieses Kontos noch zu bestätigen.

## Aktualisierung mit der privaten Mac-Version 0.6.0

Ein Feldtest am 26. November bestätigte die erneute Zustellung einer bestehenden Garmin-Aktivitätsdatei über das offizielle Partnerwerkzeug. Die laufende App übernahm die Datei automatisch in das richtige Trainingsbuch. Der Vergleich der Tagesberechnung mit und ohne genau diese Einheit verwendete eine schreibgeschützte Datenbank. Die Anzahl der Einheiten, Bewegungszeit und Strecke unterschieden sich exakt um den verifizierten Beitrag. Eine neu mit der Uhr aufgezeichnete Einheit und ein mehrjähriger Vollabgleich bleiben eigene Abnahmen. Garmin lehnte den historischen Export mit HTTP 412 ab. Der Status ist im Coach sichtbar. Der klassische GIULIA-Import ist weiterhin ausgeschaltet.

## Aktualisierung mit der privaten Mac-Version 0.8.0

GIULIA-Trainings: 22 Einheiten aus dem GIULIA-Archiv `ipaddb_tindeq11` (19.–21.11.) und 20 Trainingspakete vom GIULIA-Server wurden nach einer Sicherung in das Live-Archiv übernommen (Jan 38, Karina 4), 38 davon als Einheit im Trainingsbuch. Integritäts- und Fremdschlüsselprüfung ohne Befund. 16 Pakete aus neu installierten GIULIA-Apps tragen nur technische Profil-IDs ohne Namen und sind bis zur Zuordnung zurückgehalten (`xc.giulia.profile.<id>`). Der Coach rechnet täglich einen Sieben-Tage-Plan (XC-WOCHE-1, XC-PHASE-1) und bezieht HRV, Ruhepuls und Schlaf der letzten Nacht gegen die persönliche Basis ein (XC-ERHOLUNG-2). Mit echten Daten geprüft: Jans Woche enthält Grundlage, eine Ercolina-Kraftausdauereinheit, eine lange Radeinheit für die Wettkampfdauer und einen Ruhetag; die Dosis zählt jetzt Trainingsblöcke statt einzelner Kurzaufzeichnungen. Die sportfachliche Beurteilung der Wochenpläne steht weiterhin aus.

## Aktualisierung mit der privaten Mac-Version 0.7.0

Die Übersicht enthält zehn zusätzliche Karten für Belastung, Intensität, Sportarten, Ercolina, Diagnostik, Bestleistungen, Monate, Plan, Check-in und Datenstand. Sie wurden mit einer Kopie des Live-Archivs für beide Profile auf 1280 und 390 Punkten sowie mit 160 % Schrift gerendert und visuell geprüft, ohne Layoutüberlauf. Dabei fielen zwei Datenprobleme auf: Leerlauf-Aufzeichnungen der Ercolina (68 s, 0,3 W) überschrieben die zuletzt gemessene Doppelstockleistung im Athletenzustand; jetzt gilt die jüngste Aufzeichnung ab 2 Minuten mit mindestens 10 Zügen/min. Wochenzähler nennen Aufzeichnungen statt Einheiten, weil kurze Geräteaufzeichnungen mitzählen. Die Lastreihen TRIMP und Session-RPE fehlen bei beiden Profilen mangels HFmax, Ruhepuls und RPE; die Karte benennt das. 32 App-Tests und 276 Kerntests bestanden, macOS-Release 0.7.0 (Build 7) ad-hoc signiert gebaut und gestartet.

## Durchgeführte Läufe

| Prüfung | Beobachtetes Ergebnis |
|---|---|
| Vollständiger Migrationsvergleich | 66 Tabellen einschließlich Rohframes, Samples und BLOBs. 6.637.391 Zeilen nach dokumentierter Redigierung identisch, keine Fremdschlüsseldifferenz. [Daten und Nachweis](BESTAND.md) |
| Vollständiger Erststart mit echten Daten | Fünf Tests bestanden im Lauf für Archivredigierung, Fremdprofilgrenze und echten v31→v32-Replay. Wiederholte Berechnung für beide lokalen Profile liefert je die zugehörige Empfehlung. |
| Gerenderte Daten | Read-only-Widgetlauf mit beiden realen Profilen. Heute- und Dashboardansicht, Planungsziel, fehlende Werte und 360 × 780 wurden in der Flutter-Testumgebung geprüft. Foto-/Bildschirmprüfung auf mehreren physischen Geräten separat offen. |
| Entscheidung, Monatskalender und Uhr | day_release_test prüft beide Profile und geräteübergreifend gleiche Entscheidung und Revision. month_plan_test prüft Monatswechsel, richtige Person und Planung eines gewählten Tages. test/watch/WatchDeliveryTest.swift prüft verzögerte Zustellung, Widerruf und Neustart im Swift-Hosttest. |
| Modell und Herkunft | 270 Kernprüfungen im Lauf auf dem Mac. Enthalten sind Load-/EWMA-Referenzen, FIT-Nordic-Sport, ungültige CRC, Coach-Fälle und die eingeschränkte Datenherkunft. Zusätzlich lief training_provenance_test gezielt durch. |
| Frontend und Plattformen | Flutter-App, wissenschaftliche Suche, Archiv, Garmin-Adapter und manuelle Proben besitzen eigene Tests. Android-35-Emulator bis ins Dashboard über den regulären Release-Erststart, iPhone mit iOS 27 im Simulator vom leeren Archiv bis zur Übersicht mit zwei Profilen (integration_test/first_start_test.dart). Bei der Android-Prüfung wurde eine unzulässige Übergabe von Flutter-Zustand an den Hintergrundprozess reproduziert, behoben und im Release erneut geprüft. macOS-Release, iOS-Geräte-Bundle (ohne App-Store-Signaturbeleg) und Android-Release-APKs für arm64-v8a, armeabi-v7a und x86_64 gebaut. Die Builddateien stammen vom 26.11. Ein iPhone-Bundle enthält die Watch-App. Windows-Build und physischer Uhrenlauf sind offen. Die separaten Buildläufe haben nicht zwingend denselben Stand wie der spätere Monatskalendertest. |

## Verbindliche Kriterien aus Abschnitt 18

| Nr. | Stand | Nachweis oder noch erforderlicher Versuch |
|---|---|---|
| 01 | Teil | Beide realen Profile getrennt gerendert, Inkonsistenz bei Fremdprofil und falscher Providerbindung abgelehnt. Mandantenübergreifende Suche, Jobrechte und Mehrgeräte-Synchronisierung vollständig testen. |
| 02 | Bestanden für dieses Archiv | Vollvergleich, Gruppenprüfungen, Datumsgrenzen und Referenzen in migration-receipt.json. Unbeschädigte Quelle zum Wiederholen verfügbar. |
| 03 | Bestandener Decoderfall | garmin_fit_decoder_test prüft Langlauf mit Geschwindigkeit ohne Watt und generischen Nordic-Subsport. Der reale Gerätedateitest je Uhrenmodell bleibt separat. |
| 04 | Teil | Identischer Inhalt hat stabilen Hash/Quellschlüssel. Import-Deduplikator und Trainingsberechnung verwenden seit 26.11. dieselbe tolerante Regel (Sportgruppe, Start ±5 min, Dauer ±5 %, gemessene Distanz ±3 %). Zuvor fasste die Berechnung nur exakt gleiche Datensätze zusammen; FIT und Garmin-Zusammenfassung mit 1 s/13 m Abweichung oder fehlender Distanz zählten doppelt (training_sessions_test). Read-only-Vergleich am Live-Archiv: 176 bzw. 14 Datensätze, Einheiten und Minuten unter alter und neuer Regel identisch, keine Fehlzusammenführung. Reale Paarung FIT + Garmin mit abweichenden Fremdkennungen und genau einer Lastbuchung noch nachweisen. |
| 05 | Teil | Ungültige Prüfsumme wird abgewiesen, lückenhafte Gesundheitsserien zeichnen keine geschlossene Linie. Vollständige Invalid-/Timer-/Pausenmatrix für alle Sensoren offen. |
| 06 | Teil | Tagesentscheidung und lokale Datumszuordnung werden über UTC-Grenze geprüft. Reise mit Zeitzonenwechsel, beide DST-Umstellungen und spät gemeldeter Schlaf benötigen eigene Referenzfälle. |
| 07 | Teil | Last- und EWMA-Kerntests, unabhängiges Impulsbeispiel in METRICS.md. Vollständiger Serienvergleich einschließlich aller Rohimporte, RPE-Grenzen und Methodenwechsel offen. |
| 08 | Teil | Zonensätze und Berechnungsläufe gespeichert. Rückwirkungsfreiheit bei Parserupgrade und durchgehend unterscheidbare Plan-/Ist-Szenarien prüfen. |
| 09 | Teil | Unbekannte Tage und fehlende HRV sind modell-/anzeigeseitig gesondert behandelbar. Widersprüchliche Sensorik und Befinden auf echten Fällen fachlich beurteilen. |
| 10 | Teil | Schutzpfade und Coaching-Testfälle im Kern. Der reproduzierte Konflikt aus einem kritischen Schutzsignal und Erholung 10/10 lieferte zunächst Training. Nach Korrektur verlangt die Regression eine Ruheentscheidung. Eine unabhängige sportfachliche Beurteilung steht aus. [Tagesregeln](COACH_RULES.md) |
| 11 | Teil | Planservice unterstützt Auslassen, geschlossener Coach-Loop besitzt Regressionen. Folgewoche auf unerwünschte hochintensive Kompensation prüfen. |
| 12 | Teil | Kalender kann mehrere Einheiten am Tag führen. Übernahme manueller Fixierung bei Neuberechnung und Fortsetzung/Abbruch bereits gelaufener Schritte komplett abnehmen. |
| 13 | Teil | Entscheidung und Revision werden heute an Dashboard, Coach, Kalender und Watch-Nachricht übergeben. Verzögerung und Widerruf im Swift-Hosttest. Echte gepaarte Uhr und Rückkanal offen. |
| 14 | Teil | Lokaler Inbox-Commit geht der Bestätigung voraus. Wiederholung, Konflikte zwischen echten Geräten, Offline-Check-in, Lösch-/Widerrufsereignis und Rückimport-Schleife gemeinsam abnehmen. |
| 15 | Teil / externer Zugang | Jans verbundenes Konto, vier Gesundheitsfelder und der Weg vom echten Aktivitäts-FIT bis zur Coach-Entscheidung sind nachgewiesen. Der Historienabruf erhielt HTTP 412. Tokenablauf, Karinas Kontobindung und Einwilligung sowie das Ausführen eines geplanten Garmin-Workouts bleiben offen. [Felder und Geräte](CONNECTORS.md) |
| 16 | Geprüfte Sperrpfade, private Freigabe | Gesperrte Strava-Herkunft wird von den Datensichten und den Regressionen für direkte und abgeleitete Eingänge geprüft. Seit 0.10.0 kann ein Athlet seine bereits archivierte eigene Strava-Historie für sein privates Profil freigeben (`xc.history.strava.<id>`, Schalter unter Daten); es wird nichts neu von Strava abgerufen, andere Profile bleiben gesperrt (training_provenance_test). Am 27.11.2026 auf ausdrücklichen Wunsch für Jan aktiviert. Eine Produktfreigabe für Dritte bleibt offen. |
| 17 | Teil | Quellen, Claims, Methoden-/Freigabestatus und Regeln getrennt, Suche bedienbar. Fachprüfung und prospektiver Test vor der Freigabe einer konkreten automatischen Regel nötig. [Register](evidence/README.md) |
| 18 | Teil | Einwilligungsgebundener Zykluspfad, getrennte Gesundheitsserien und Kernfälle. Echte Messung, End-to-End-Widerruf und vertrauliche Mehrnutzeransicht offen. |
| 19 | Teil | Kleiner Dashboard-Viewport, Archiv- und Leerzustände getestet. Größtmögliche Schrift, alle Zielgrößen, Interaktionszeiten langer Mehrjahresserien und visuelle Geräteabnahme offen. |
| 20 | Teil | macOS, iOS-Gerätebundle und Android-APKs gebaut, Watch-Bundle eingebettet. Erststart durchgehend in Android-35-Emulator und iPhone-iOS-27-Simulator geprüft. Windows benötigt einen Windows-Host und Visual Studio C++-Toolchain. Signierung, physische Geräte und App-Auslieferung gesondert prüfen. |
| 21 | Teil | Wiederholung des vollständigen Erstimports, unbekannte Schemata und sichere Nichtveröffentlichung geprüft. Backup/Restore des eigenständigen Betriebsarchivs und Löschung sämtlicher Derivate aus allen Repliken offen. |
| 22 | Offen | Modelltests ersetzen keine unabhängige sportwissenschaftliche Fallabnahme mit realen Langläufern, Subgruppen und beobachtetem Verlauf. |
| 23 | Teil | Manuelle Scout-Einzelprobe mit Athlet, Zeit, Einheit, Dezimalkomma, Bereichsgrenze, Rohangabe und Korrekturrevision. Vollständige standardisierte Stufentestführung und reale Messgeräteprüfung offen. |
| 24 | Teil | Profile und ihr Export getrennt. Aufeinanderfolgende manuelle und digitale Übernahme derselben Probe und gemeinsames reales Gerät noch prüfen. |
| 25 | Teil | Manuelle Eingabe und Unsicherheiten verfügbar. Tatsächliche Uhr-/Gerätezeit, Stufenende und zeitnahes HF-Fenster mit gemeinsamer Referenzaufzeichnung prüfen. |
| 26 | Teil | Diagnostikmethoden und Qualitätsangaben im Kern, Einzelproben liefern eine dokumentierte Beobachtung. Blinde Qualitätsprüfung mehrerer Protokolle und Schwellenmethoden offen. |
| 27 | Teil | Korrekturhistorie, zonierte Altbestände und Methodenläufe gespeichert. Zonenvorschlag inklusive wirksamer Zustimmung und rückwirkungsfreier Historie als kompletter UI-Ablauf offen. |
| 28 | Teil | Domain-Typen und Vergleichbarkeitsregeln. Fremdmodalität, Technikwechsel und tatsächlich gemessene MLSS als Negativ-/Positivkontrollen fachlich abnehmen. |
| 29 | Direkte Übertragung offen | Manuelle Erfassung und Desktop-JSON-Export verfügbar. Hersteller/Modell, Umgebungslimits, unterstütztes Protokoll, echte Übertragung und sichere Deduplizierung physisch prüfen. |

## Laufzeitziele und weiterführende Abnahme

Für diesen Mac gelten als vorläufige technische Ziele je Lauf mit rund 2,8 GB Quelldaten maximal 120 s für verifizierten Archivimport, 500 ms für Öffnen der migrierten Datenbank und 500 ms für die erste Tagesberechnung eines Profils. Ein Lauf mit 26,071 s / 6 ms / 78 bzw. 5 ms unterschritt diese Grenzen. Datenbanköffnen im Prozess misst keinen vollständigen App-Kaltstart. Für Interaktion gilt als Ziel das 95. Perzentil unter 150 ms vom Tippen bis zur sichtbaren aktualisierten Monats-/Tagesansicht bei 30 Wiederholungen je Plattform und Datensatz. Dieses Perzentil ist noch ungemessen. Mobile Kaltstarts, Speicherverbrauch und Scrollzeiten bei mehrjährigen Serien benötigen repräsentative Geräte.

Für die nächste durchgehende Geräteabnahme sind ein eigenes Garmin-Ereignis je Profil, dokumentiertes Modell/Datum, Einwilligung und eine gekoppelte Apple Watch relevant. Danach lassen sich dauerhafter Widerruf, Kalenderexport, Offline-Rückmeldung und Reconciliation an denselben Fällen prüfen. Die lokale manuelle Trainings- und Diagnostikarbeit kann unabhängig davon weiterlaufen.
