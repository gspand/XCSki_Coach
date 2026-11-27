# Messkette Ercolina (Stand 27.11.2026)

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

## Nicht geprüft (physische Validierung offen)

- **Richtigkeit:** kein Abgleich der Geräteleistung mit einer Referenz (z. B. kalibrierter Kraftaufnehmer am Seil) über den genutzten Arbeitsbereich.
- **Wiederholbarkeit:** keine Wiederholmessungen unter definierten Bedingungen; Gerätestreuung und Tagesform sind nicht getrennt.
- **Leistungsmodell:** Ab Firmware 0.22.29 (Trägheitsmoment und Rückholseil gemessen) sind die Werte rund 2,7-mal niedriger als vorher; Leistungen sind erst ab 30.09.2026 untereinander vergleichbar (`comparablePowerSinceUtcUs`).
- **Handbuch:** Das ältere Ercolina-Handbuch beschreibt Leistung je Zug und Arm und warnt vor falscher Maschinenkonfiguration. Ob es zu Sensorik und Firmware dieses Geräts passt, ist nicht geprüft; die Konfiguration ist pro Einheit nicht gespeichert.
- **Bezug zum Schnee:** keine Untersuchung, wie Ercolina-Werte mit Doppelstock- oder Skatingleistung auf Schnee zusammenhängen.

## Wann ein Vergleich zulässig ist

Für die Frage „Hat sich meine Leistung im gleichen Doppelstockprotokoll verändert?“ gelten: gleiches Protokoll (Abschnittslängen, Pausen), Doppelstock-Mehrheit in beiden Einheiten, beide nach dem 30.09.2026, gleiche Kennzahl (Zyklus- oder Zugleistung, nicht gemischt), Abschnitte statt Einheitsmittel. Das Protokoll einer Einheit wird derzeit nicht gespeichert; bis dahin ist ein Vergleich nur eingeschränkt möglich, und die App macht daraus keine Fortschrittsaussage.
