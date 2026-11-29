# Neuplanung und Budget

Stand 26.11.2026, nach der privaten Mac-Version 0.6.0. Grundlage sind Abschnitt 17 bis 20 des [Pflichtenhefts](PRODUCT_SPEC.txt), der [Abnahmebericht](ACCEPTANCE.md) und die [Funktionsmatrix](FEATURE_MATRIX.md). Die Etappenreihenfolge A–G bleibt verbindlich. Diese Neuplanung legt die Reihenfolge innerhalb der Etappen, den Aufwand und die externen Kosten fest. Sie kürzt das Zielprodukt nicht.

Aufwände sind **Schätzungen in Personentagen (PT)** für eine Entwicklerperson, einschließlich Tests und Dokumentation. Wartezeiten auf externe Freigaben sind nicht enthalten. Kosten sind Richtwerte und müssen vor einer Ausgabe beim Anbieter geprüft werden. Nach Abschnitt 16 erfolgt keine kostenpflichtige Beauftragung, Store-Veröffentlichung oder Beantragung ohne ausdrücklichen Auftrag.

## Ausgangslage

| Etappe | Stand | Wichtigste Lücke |
|---|---|---|
| A – Bestand und Extraktion | Abgenommen | – |
| B – Kernpfad | Weitgehend vorhanden, Kriterien überwiegend „Teil“ | Kriterien 01, 04–08, 11, 12 und 14 vollständig nachweisen |
| C – Planung und Analyse | Teilweise | Kalenderaktionen, Workout-Editor, Aktivitätsdetail, Laktatkurven, Bestleistungen, Exporte |
| D – Wissenschaft, Kraft, Technik | Register und Suche vorhanden | P19–P22, P26, fachliche Regelfreigabe (Kriterien 17, 22) |
| E – Garmin-Gesundheit, persönliche Anpassung | Teilweise, Garmin-Historie extern blockiert | P23–P25, Kriterien 15 und 18 |
| F – Geräte und Watch | Builds vorhanden, Geräteprüfung offen | Signierung, physische Uhr, Windows, echte Mehrgerätesynchronisierung |
| G – Produktanbindung | Offen | Bewusst zuletzt, der Kern bleibt ohne sie nutzbar |

## Phasen

Zuerst wird der Kernpfad abnahmefähig, weil Analysen, Planung und Coach auf korrekter und doppelfreier Last beruhen. Danach folgen die Etappen in der vorgegebenen Reihenfolge. Externe Blocker werden parallel geführt und halten keine andere Phase auf.

### Phase 1 – Kernpfad abschließen (Etappe B), 24 PT

| Arbeitspaket | Kriterien | PT |
|---|---|---|
| Mandantenübergreifende Suche, Jobrechte und Profilgrenzen | 01 | 2 |
| Genau eine Lastbuchung bei FIT + Garmin mit abweichenden Kennungen | 04 | 3 |
| Invalid-/Timer-/Pausenmatrix für alle Sensoren | 05 | 4 |
| Referenzfälle Reise, beide DST-Umstellungen, spät gemeldeter Schlaf | 06 | 3 |
| Serienvergleich der Last mit RPE-Grenzen, Methodenwechsel und Rückwirkungsfreiheit | 07, 08 | 4 |
| Auslassen ohne Hochintensitätskompensation, Fixierung bei Neuberechnung, laufende Workouts | 11, 12 | 4 |
| Offline-Check-in, verspätete Ereignisse, Widerruf und Rückimport-Schleife | 14 | 4 |

### Phase 2 – Planungs- und Analyseplattform (Etappe C), 62 PT

| Arbeitspaket | Bezug | PT |
|---|---|---|
| Kalender: Kopieren, Verschieben, Wiederholen, Drag-and-drop, Notizen, Wochenzusammenfassung, Suche/Filter | §9, P05, P27 | 6 |
| Saisonansicht, Phasen, editierbarer Taper, versionierte Planänderungen, Varianten nach Zeit/Ausrüstung/Schnee | §9, P05, P06 | 6 |
| Workout-Editor mit verschachtelten Schritten, getrennten Zielen und Grenzen sowie Vorlagen getrennt von Instanzen | §9, P07, P08 | 9 |
| Aktivitätsdetail mit Karte, Höhenprofil, Runden, Abschnitten und reversibler Ausreißerbereinigung | §10, P11, P12 | 8 |
| Mehrkanalansicht, Intervall- und Anstiegserkennung | P13, P14 | 7 |
| Langfristige Analysen und interaktive Lastszenarien | P15, P16 | 5 |
| Bestleistungen und Leistungs-Dauer-Kurven | P17 | 3 |
| Laktat-Stufenprotokolle, Kurven und Testvergleich | P18, Kriterien 23–28 | 6 |
| TCX-, GPX- und CSV-Import, formatweise abgenommen | P10 | 4 |
| Datenexport, Bericht und Kalenderexport | P28, P30 | 4 |
| Visuelle Abnahme, Performance-Ziele und Messung auf Zielgeräten | Kriterium 19, §18 | 4 |

### Phase 3 – Wissenschaft, Kraft und Technik (Etappe D), 33 PT

| Arbeitspaket | Bezug | PT |
|---|---|---|
| Krafteditor mit Übungen, Blöcken, Sätzen, RPE/RIR und Medien | P20, §11.1 | 8 |
| Kraftprogression, Ausführungsverlauf, Abstimmung mit Ausdauerwoche | P21 | 6 |
| Technik-Lernpfade Klassisch/Skating, manuelles Video-/Trainerfeedback | P22, §11.2 | 9 |
| Geprüfte Schwellenmethoden und versionierte Zonenvorschläge mit Akzeptanzpflicht | P19, Kriterium 27 | 5 |
| Geschlossener Rückmeldekreis der Wissensbasis, Vorbereitung der Regelfreigabe | P26, Kriterien 17, 22 | 5 |

### Phase 4 – Persönliche Anpassung ohne neuen Garmin-Zugang (Etappe E), 11 PT

| Arbeitspaket | Bezug | PT |
|---|---|---|
| Check-in und Erholungskontext vollständig | P23, Kriterium 9 | 3 |
| Trainings- und Rennverpflegung | P25, §12 | 5 |
| Frauengesundheit mit durchgängigem Widerruf | P24, Kriterium 18 | 3 |

### Phase 5 – Alle Geräte und Watch (Etappe F), 22 PT

| Arbeitspaket | Bezug | PT |
|---|---|---|
| Signierte Installation auf iPhone und gepaarter Apple Watch | Kriterien 13, 20 | 4 |
| Offline-Workouts und Rückkanal der Watch | P36 | 6 |
| Konflikte zwischen echten Geräten | Kriterium 14 | 4 |
| Windows-Build auf Windows-Host | Kriterium 20 | 2 |
| Backup, Wiederherstellung und Löschung über alle Repliken | P37, Kriterium 21 | 6 |

### Extern blockiert, 14 PT nach Freigabe

| Arbeitspaket | Blocker | PT |
|---|---|---|
| Garmin-Historie, Tokenablauf, Karinas Kontobindung, geplantes Garmin-Workout ausführen | Historienabruf HTTP 412, laut [Connector-Matrix](CONNECTORS.md) vermutlich Enterprise-Zugang nötig. Karinas Einwilligung | 10 |
| Lactate-Scout-Geräteadapter | Modell und digitale Schnittstelle ungeklärt. Manuelle Diagnostik bleibt nutzbar | 4 |

### Etappe G – nach Phase 5 schätzen

Mehrnutzerbetrieb, Coachbeziehungen, Bezahlberechtigungen, GIULIA-/TrainingPeaks-Schnittstellen und verbleibende Paritätsfunktionen (P09, P29, P31–P35) bleiben im Zielumfang. Sie werden nach Phase 5 auf Basis des dann vorhandenen Kerns geschätzt.

## Aufwandsbudget

| Block | PT | Wochen bei 3 PT/Woche |
|---|---|---|
| Phase 1 – Kernpfad | 24 | 8 |
| Phase 2 – Planung und Analyse | 62 | 21 |
| Phase 3 – Wissenschaft, Kraft, Technik | 33 | 11 |
| Phase 4 – Persönliche Anpassung | 11 | 4 |
| Phase 5 – Geräte und Watch | 22 | 7 |
| Extern blockiert (nach Freigabe) | 14 | 5 |
| **Summe Etappen B–F** | **166** | **56** |
| Reserve 20 % | 33 | 11 |
| **Budget gesamt** | **199** | **67** |

3 PT pro Woche sind eine Annahme für ein Nebenprojekt. Bei 5 PT pro Woche ergeben sich etwa 40 Wochen einschließlich Reserve.

Meilensteine bei 3 PT/Woche ab KW 49/2026, ohne Reserve:

| Meilenstein | Etwa |
|---|---|
| Etappe B abgenommen | Ende Januar 2027 |
| Etappe C abgenommen | Ende Juni 2027 |
| Etappe D abgenommen | Anfang September 2027 |
| Etappe E (ohne Garmin-Blocker) abgenommen | Anfang Oktober 2027 |
| Etappe F abgenommen | Ende November 2027 |

Urlaub und Saisonbetrieb sind nicht eingerechnet. Dafür ist die Reserve vorgesehen.

Die Phasen 4 und 5 können einzelne Pakete vorziehen, etwa die signierte Watch-Installation vor Saisonbeginn. Dann verschieben sich die anderen Meilensteine entsprechend.

## Externes Kostenbudget

| Posten | Bedarf ab | Richtwert | Hinweis |
|---|---|---|---|
| Apple Developer Program | Phase 5 | 99 USD/Jahr | Dauerhafte Signierung von iPhone- und Watch-App. Mit kostenloser Provisionierung läuft die Installation nach 7 Tagen ab. |
| Windows-Host oder VM | Phase 5 | 0–150 € | Vorhandenen PC nutzen oder Windows-Lizenz für eine VM kaufen. Visual Studio Community ist für Einzelpersonen kostenlos. |
| Garmin Business Starter | läuft | keine Zusatzkosten bekannt | Bestehender Zugang über das GIULIA-Gateway. |
| Garmin Enterprise/Backfill | Garmin-Blocker | nach Vereinbarung | Konditionen bei Garmin erfragen. Wird erst nach Auftrag beantragt. |
| Server für Garmin-Push | läuft | 0 € zusätzlich | Das bestehende GIULIA-Gateway mit der Erweiterung aus [server/garmin](../server/garmin/README.md) wird mitgenutzt. Ein getrennter Betrieb würde Kosten verursachen. |
| Lactate-Scout-Schnittstelle | Laktat-Blocker | nach Modellklärung | Eventuell Kabel, Software oder Herstellerzugang. |
| Sportwissenschaftliche Fallabnahme | Phase 3 | nach Angebot | Kriterium 22 verlangt eine unabhängige Beurteilung. Umfang und Fallzahl vorher festlegen. |
| Google Play Console | Etappe G | 25 USD einmalig | Nur für die Store-Veröffentlichung. Privat genügt die Release-APK. |

Ohne Garmin Enterprise, Fachabnahme, Laktat-Schnittstelle und Etappe G liegt das externe Budget im ersten Jahr bei etwa **100–250 €**.

## Steuerung

- Nach jeder Phase werden [ACCEPTANCE.md](ACCEPTANCE.md) und [FEATURE_MATRIX.md](FEATURE_MATRIX.md) aktualisiert und der Rest neu geschätzt. Jeder Bericht beantwortet die Fragen aus Abschnitt 19.
- Liegt eine Phase mehr als 25 % über Budget, wird der Umfang vor der Weiterarbeit neu entschieden. Das Zielprodukt wird dabei nicht still gekürzt.
- Externe Blocker werden mit Datum und letztem Ergebnis geführt. Ihr Aufwand zählt erst nach Freigabe.
- Ausgaben aus dem Kostenbudget werden einzeln freigegeben.
