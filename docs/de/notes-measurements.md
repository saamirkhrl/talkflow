# Besprechungsnotizen: Messergebnisse und getroffene Entscheidungen

_Gekürzte Übersetzung. Maßgeblich ist die [englische Fassung](../notes-measurements.md)._

Gemessen am 23. November 2026 auf einem Apple M4 mit 16 GB RAM unter macOS 27.2.1, bevor die Notizfunktion entwickelt wurde. Die Konstanten im Notes-Code verweisen auf diese Seite. Wo ein Messwert einem früheren Plan widersprach, hat der Messwert gewonnen.

Alle Fixtures sind synthetische Sprache, die mit macOS `say` in Dateien gerendert wurde (es wurde kein echtes Gespräch aufgenommen und keine Fixtures liegen im Repository). Das ist die wichtigste Einschränkung aller folgenden Werte: echte Stimmen, Codecs und Räume schneiden schlechter ab. Sackgassen werden ebenfalls dokumentiert, damit niemand sie wiederholt.

## 1. Aufnahme

Aufbau: Das Mikrofon über einen `AVAudioEngine`-Tap (zuerst gestartet), nach 16 kHz mono 16-Bit konvertiert und auf die Festplatte gestreamt. System-Audio über einen Core-Audio-Prozess-Tap (macOS 14.2 oder neuer): ein globaler Tap, der den eigenen talkflow-Prozess ausschließt, verpackt in ein privates Aggregate Device und von einer IOProc ausgelesen. Die IOProc mischt nur herunter und kopiert in einen lock-freien Ringpuffer; ein Writer-Thread konvertiert und schreibt. Beide Spuren werden niemals gemischt.

| Messgröße | Wert |
|---|---|
| Format des System-Taps | 48 kHz, Stereo, Float32 interleaved, 512 Frames pro Callback (10,667 ms) |
| Zeitstempel-Verzögerung des Taps hinter dem Callback | 11,4 ms |
| Tap-Drift gegenüber der Host-Uhr | -2,8 bis -8,3 ppm |
| Mikrofon, 361-s-Aufnahme | 52 Samples (3,25 ms) kürzer als Host-Uhr, +2,1 ppm |
| Diktat bei parallel laufendem zweitem Recorder | `--rectest 3` bestanden (2,99 s von 3,00 s), zweimal |
| Prozess während der Aufnahme beendet (Kill) | Header 0,2 s veraltet; Reparatur stellte gesamtes Audio wieder her |
| Neuaufbau des Taps nach Routenwechsel | 87,7 ms |

Daraus abgeleitete Entscheidungen:

- Der WAV-Header wird manuell geschrieben und jede Sekunde aktualisiert, sodass ein abgestürzter Prozess eine reparierbare Datei hinterlässt.
- Beide Spuren nutzen die Host-Uhr und führen eine kleine Zeitachsen-Datei. Lücken von 50 ms bis 5 s werden mit Stille aufgefüllt, längere als Pause markiert.
- Nach Stopp (vor der Echo-Stufe) legt `TrackAlign` beide Spuren auf eine gemeinsame Zeitachse in Sekunden seit Aufnahmestart. Ein verspäteter Start (Systemspur startet erst nach Beantwortung der Berechtigungsabfrage, 5–30 s später) wird zu führender Stille.
- Nur Offsets, kein Drift-Stretching: Der gemessene reale Drift (-8,3 bis +2,1 ppm) beträgt über zwei Stunden höchstens 60 ms und liegt damit innerhalb der Echo-Suchspanne (0,5 s) und des Zeitpuffers der Transkriptregel (1,0 s).
- Die Spuren werden in 1-MB-Blöcken direkt an ihre ausgerichtete Position gelesen, sodass der Speicher jeweils nur eine Kopie hält (eine Zweistundenspur ist 230 MB groß).
- Geprüft durch `--notestest` (TA1 bis TA12) und `--fakemeeting --dry-run --misaligned`.
- Jeder Core-Audio-Aufruf (`create`, `start`, `stop`) läuft auf einer eigenen Queue mit Timeout. Eine offene Berechtigungsabfrage blockierte `AudioDeviceStop` in einem Testlauf über 60 Sekunden lang.

## 2. Echo

Über Lautsprecher hört das Mikrofon auch die Gegenseite. Zielwerte: höchstens 2 % der fernen Wörter landen in „You“, mindestens 98 % der eigenen Wörter überstehen gleichzeitiges Sprechen (Double Talk), keine Änderung bei Kopfhörern.

29 synthetische Fixtures (Verzögerung 20–120 ms, simulierter Raum mit RT60 0,2–0,6 s, Echo 6–30 dB unter der Stimme), transkribiert mit `small.en`.

| Kandidat | Leak, Nutzer still | Leak, Double Talk | Leak, harte Fälle | Keep | Kopfhörer |
|---|---|---|---|---|---|
| Nichts (nur Routenprüfung) | 88,6 % | 28,0 % | 58,9 % | 98,1 % | unverändert |
| Nur Transkriptregel | 1,1 % | 2,3 % | 0,8 % | 98,1 % | unverändert |
| NLMS-Adaptive-Filter | 26,9 % | 25,7 % | 31,6 % | 72,8 % | verändert (divergiert) |
| Frequenzbereichs-Adaptive-Filter | 19,5 % | 28,0 % | 17,3 % | 94,4 % | unverändert |
| Offline-Wiener-Canceller | 0,0 % | 0,0 % | 25,7 % | 98,4 % | 0,028 Änderung |
| Speex DSP | 8,7 % | 0,0 % | 29,1 % | 98,6 % | 0,021 Änderung |
| Speex DSP + Transkriptregel | 1,2 % | 0,0 % | 1,7 % | 98,6 % | 0,021 Änderung |
| **Gewählt: Delay Gate + Wiener + Regel** | **0,0 %** | **0,0 %** | **2,5 %** | **98,8 %** | **bitgenau** |

Schwächen und Sackgassen:

- Bei +100 ppm Taktdrift und stillem Nutzer gelangen noch 8,7 % der fernen Wörter durch (Ziel: 2 %). Das betrifft vor allem Mikrofone und Lautsprecher mit getrennten Taktgebern, etwa USB-Lautsprecher.
- „Keep“ ist durch die Schwankung der Spracherkennung zwischen einzelnen Läufen auf etwa 98,4 % begrenzt.
- Nicht an echtem Echo validiert: Die einzige akustische Aufnahme verlor 21 % ihrer Samples im Aufnahmewerkzeug und konnte nur die Transkriptregel prüfen (0,0 bis 0,8 % Leak).
- Eine Suchspanne von 32 Samples für die Verzögerung rastete auf einer Raumreflexion ein; 320 Samples behoben das (Echo-Dämpfung 19 dB statt 10 dB).
- Zusätzliche Restecho-Unterdrücker senkten „Keep“ und brachten neben der Transkriptregel keinen Vorteil.
- WebRTC AEC3 wurde nicht gebaut (hoher Aufwand, laut Tabelle nicht nötig, Patentlizenz nicht bestätigt). Apples Sprachverarbeitung wurde nicht untersucht.

### Echo-Rückstände bei Laptop-Lautsprechern (25. November 2026)

Die erste echte Besprechung über MacBook-Lautsprecher (13 Minuten, Nutzer still) schrieb 59 Beiträge und 275 Wörter in „You“: Standardfloskeln auf Fast-Stille („Thank you.“ ca. 30-mal), das wiederholte Vokabular-Label und verzerrte Sprache der Gegenseite.

- Neues Fixture: `tools/build_silent.py` erzeugt `mic_speakers_silent.wav` (Echo -30 dBFS, nichtlineare Verzerrung, wechselnde Raumantworten).
- Gewählte Regel (`EchoResidue`): Pro Aufnahme ist die Leakage `L` der Median von bereinigtem Signal minus Echo-Schätzung (dB). Eine Sprachregion des Mikrofons wird verworfen, wenn ihr energiegewichtetes Verhältnis weniger als 10 dB über `L` liegt.
- `you`-Teilstücke unter -60 dBFS werden nicht gesendet; Teilstücke bis 1,5 s unter -45 dBFS, deren gesamte Antwort eine Standardfloskel ist, werden verworfen.
- `no_speech_prob` von `whisper-server` ist hier unbrauchbar (1e-11 bis 1e-5 sowohl bei Phantomen als auch bei echter Sprache).

## 3. Stimmunterscheidung

Läuft ausschließlich auf der Systemspur in einem eigenen Helper, damit die Haupt-App macOS 13 als Minimum behält. Der Fehler ist die Diarisierungs-Fehlerrate (DER) mit 0,25 s Collar inklusive überlappender Sprache.

| | FluidAudio 0.18.4 | sherpa-onnx, WeSpeaker | sherpa-onnx, 3D-Speaker |
|---|---|---|---|
| 2 / 3 / 5 Stimmen | 0,14 % / 0,80 % / 1,91 % | 0,34 % / 1,22 % / 1,24 % | 0,34 % / 1,22 % / 0,81 % |
| Künstliches Meeting (5 Stimmen, 8,9 min, 27 Überlappungen) | **6,08 %** | 16,65 % | 8,57 % |
| Erkannte Stimmen | 5 von 5 | 5 von 5 (eine Stimme geteilt) | 9 von 5 |
| Laufzeit für 8,9 min | 2,7 bis 4,2 s | 44 s | 34 s |
| Spitzenspeicher | 720 bis 850 MB | 187 bis 275 MB | 395 bis 460 MB |
| Modell-Download | 21 MB | 32,5 MB | 32,5 MB |
| Läuft auf Intel-Macs / Windows | nein / nein | ja / ja | ja / ja |

Gewählt: Offline-Pipeline von FluidAudio (Schwellwert `0.6`, keine feste Sprecheranzahl). Wo der Helper nicht laufen kann (Intel, macOS < 14), wird die Systemspur als „Everyone else“ markiert. Bekannte Schwäche: isolierte Einwürfe von 0,4–0,8 s („Okay.“, „No.“) werden verworfen, weil Segmente unter 1,0 s nicht eingebettet werden.

## 4. Transkription

Eine Stunde synthetische Sprache (3604 s, 9557 Wörter), an Pausen in 167 Teilstücke geschnitten und einzeln an einen dedizierten `whisper-server` (whisper.cpp v1.9.4) auf Port 8192 gesendet.

| | `small.en-q5_1` | `large-v3-turbo-q5_0` |
|---|---|---|
| Laufzeit für eine Stunde | 85,8 s | 238,2 s |
| Echtzeitfaktor | 0,024 | 0,066 |
| Spitzenspeicher des Servers | 417 MB | 798 MB |
| Wortfehlerrate | 0,99 % | 0,81 % |
| Auf Stille erfundene Wörter | 0 | 0 |
| Kaltstart | 0,18 s | 0,35 s |

Gewählt: `turbo`, sobald auf der Festplatte vorhanden, sonst das Live-Modell; Start mit `-nt`; ein Teilstück nach dem anderen; `response_format=json` mit Sprache und Vokabular-Prompt bei jeder Anfrage.

- Energiebasierter Pausenschneider: Sprache liegt 10 dB über dem Grundrauschen, maximale Teilstücklänge 28 s, Pausen über 2 s werden entfernt.
- Wiederholungsregel: Ein Teilstück mit weniger als 1,0 Wort pro Sekunde Sprache wird erneut mit `temperature=0.4` gesendet.
- `no_language_probabilities` ist wichtig: ohne diesen Parameter führt der Server den Encoder ein zweites Mal pro Anfrage aus (2,1 s pro Anfrage gemessen).

## 5. Zusammenfassung und Ask

Keine eigene Messung; die Entscheidungen basieren auf der Anbieterdokumentation vom 23. November 2026: Anthropic Messages API (Version `2026-10-21`, strukturierte Ausgabe über `output_config.format`, Prompt-Caching ab 512 Tokens) und OpenAI Responses API (`text.format` mit striktem JSON-Schema, `store: false`, automatisches Caching). Standardmäßig wird jeweils das günstigste geeignete Modell gewählt. Es wird nichts gesendet, solange kein Schlüssel unter `Settings > API keys` gespeichert und die erste Anfrage einmalig bestätigt wurde.
