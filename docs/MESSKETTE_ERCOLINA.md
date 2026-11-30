# Messkette Ercolina (Stand 30.11.2026)

Was erfasst, was berechnet, was geprüft ist und was physisch noch fehlt. Grundlage sind der Code (`packages/xc_coach/lib/app/session_recap.dart`, `training_profiles.dart`, `ercolina_normalization.dart`) und das Live-Archiv.

## Erfasst (Rohdaten, unverändert gespeichert)

| Kanal | Tabelle | Einheit / Zeitbasis |
|---|---|---|
| Sensorproben je Seite: Kraft, Seilgeschwindigkeit, Leistung, Position, Hall-/Optikzähler, Batterie, Fehlerzähler | `raw_sensor_sample`, `raw_device_frame` | N, m/s, W, m; Gerätezeit µs + Empfangszeit monoton |
| Zug je Seite (Beginn, Ende, Arbeit, Seilarbeit, Qualität) | `side_stroke_record` | mJ, µs |
| Brustgurtpuls (BLE) | `heart_rate_sample` | bpm, RR-Intervalle ms, Hautkontakt; Epoch-µs, ≈ 2 Werte/s |

## Berechnet

| Kennzahl | Definition | Verwendet in |
|---|---|---|
| Arbeit je Zug | Summe der Seitenarbeit eines Zuges (J) | `stroke.work_j` |
| Zugleistung | Arbeit ÷ aktive Zugdauer, Rückholphase ausgeschlossen | Trainingsbuch, Anzeige während der Einheit (`shownPowerWatt`) |
| Zyklusleistung einer Einheit | Arbeit ÷ Zeit vom ersten Zugbeginn bis zum letzten Zugende, Rückholphasen eingeschlossen | `averagePowerWatt`, Dichte einer Einheit |
| Ercolina-Schwelle | max(95 % der besten 20 min, 90 % der besten 8 min) als Zyklusleistung aus den Zügen der letzten 6 Wochen | Wattvorgaben der Ercolina-Einheiten (`targetsFor`) |
| Technik | je Zug Doppelstock oder Einzelarm links/rechts; Einheitstitel nach Zugmehrheit, Anteile bleiben in `classicLeft/RightStrokeCount` | Trainingsbuch |
| Puls einer Einheit | Sekundenhistogramm der Brustgurtwerte innerhalb der Einheit, Lücken > 5 × Median-Abstand ausgelassen | Zonen, TRIMP, Puls im Zielbereich |

Zugleistung und Zyklusleistung derselben Einheit unterscheiden sich stark (21.11.2026: 213 W gegenüber 73 W). Vorgaben und Vergleiche nennen deshalb immer, welche gemeint ist; die Wattvorgaben der Ercolina-Einheiten sind Zyklusleistung.

## Geprüft

- Softwareweg Rohdaten → Zug → Einheit → Trainingsbuch: Kerntests (`session_recap`, Ercolina-Normalisierung, Import aus GIULIA-Paketen mit Puls, `giulia_import_test`).
- Zusammenfassung mehrerer kurzer Aufzeichnungen zu einer Trainingseinheit (< 20 min Abstand) und keine Doppelzählung mit einer gleichzeitigen Uhr-Aufzeichnung (`plan_actual_test`, `training_sessions_test`).

- **Richtigkeit gegen Referenz (XC-ERCOLINA-KALIB-1):** Ab Sensor-Firmware 0.23.41 (Trägheitsmoment 0,0025 kg·m², gemessenes Gummi-Modell) ist die Arbeit je Zug gegen eine Kraftmessdose am Seil (Tindeq Progressor) abgeglichen, linke Seite, Normalbetrieb bis etwa 450 rad/s. Ergebnis: Median der Abweichung je Zug +0,4 % (n = 192) bzw. +0,2 % (n = 65 nach Pausen), Summe der Einheit +0,3 %, 95 % der Einzelzüge zwischen −5,5 % und +6,0 %; Gegenprobe mit 0.23.42 (n = 26) Median −0,8 %. Nachbarzüge gleichen sich aus (Energieverschiebung an der Zuggrenze).

## Was die App daraus macht

- Ob eine Einheit kalibrierte Watt hat, entscheidet die Firmware-Version aus ihrem Sensor-Snapshot (`ercolinaPowerCalibrated`), für jede Ercolina gleich, ohne Datum.
- Ercolina-Schwelle, Leistungs-Bestwerte und Vergleiche zählen nur Einheiten mit kalibrierter Firmware. Ältere Einheiten bleiben mit ihren Werten im Trainingsbuch, zählen aber nicht für Schwelle und Bestwerte: Bis 0.23.35 lagen sie rund 15–20 % zu hoch, 0.23.36–0.23.40 rund 4 % zu tief.
- Die Schwelle wird beim Start und nach jedem Import neu bestimmt; eine gespeicherte Schwelle aus unkalibrierter Firmware gilt nicht. Ohne kalibrierte Einheit in 6 Wochen gibt es keine Wattvorgabe.
- Kalibrierte Watt gelten als richtig und gehen ohne Abschlag in Schwelle, Zonen und Plan.

## Nicht geprüft (physische Validierung offen)

- **Rechte Seite:** nur über das Bremskennfeld abgeglichen (gemessen/Kennfeld 0,99–1,01), nicht gegen die Kraftmessdose.
- **Sprints:** über 500 rad/s kaum Daten, Unsicherheit dort etwa ±3 %.
- **Fallversuche 30.09.2026:** widersprechen der Kraftmessdose um 7–17 %; die Kraftmessdose gilt als Referenz, die Ursache ist offen.
- **Neuere Firmware:** 0.23.45 (29.11.2026) ändert Zuggrenzen bei Anläufen; nicht erneut gegen die Kraftmessdose bestätigt.
- **Andere Ercolina-Typen:** nutzen dieselbe Kennlinie ungeprüft.

- **Wiederholbarkeit:** keine Wiederholmessungen unter definierten Bedingungen; Gerätestreuung und Tagesform sind nicht getrennt.
- **Leistungsmodell:** Ab Firmware 0.22.29 (Trägheitsmoment und Rückholseil gemessen) sind die Werte rund 2,7-mal niedriger als vorher; absolut vergleichbar sind Leistungen erst ab Firmware 0.23.41 (siehe oben).
- **Handbuch:** Das ältere Ercolina-Handbuch beschreibt Leistung je Zug und Arm und warnt vor falscher Maschinenkonfiguration. Ob es zu Sensorik und Firmware dieses Geräts passt, ist nicht geprüft; die Konfiguration ist pro Einheit nicht gespeichert.
- **Bezug zum Schnee:** keine Untersuchung, wie Ercolina-Werte mit Doppelstock- oder Skatingleistung auf Schnee zusammenhängen.

## Wann ein Vergleich zulässig ist

Für die Frage „Hat sich meine Leistung im gleichen Doppelstockprotokoll verändert?“ gelten: gleiches Protokoll (Abschnittslängen, Pausen), Doppelstock-Mehrheit in beiden Einheiten, beide nach dem 30.09.2026, gleiche Kennzahl (Zyklus- oder Zugleistung, nicht gemischt), Abschnitte statt Einheitsmittel. Das Protokoll einer Einheit wird derzeit nicht gespeichert; bis dahin ist ein Vergleich nur eingeschränkt möglich, und die App macht daraus keine Fortschrittsaussage.
