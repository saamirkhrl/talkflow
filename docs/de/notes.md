# Besprechungsnotizen – Hinweise für Mitwirkende

_Gekürzte Übersetzung. Maßgeblich ist die [englische Fassung](../notes.md)._

„Notes“ ist ein Bereich im Fenster der Mac-App. Du klickst auf **Start recording**, sprichst und klickst anschließend auf **Stop and write notes**; talkflow erstellt daraufhin ein Transkript auf dem Mac und unterscheidet dabei die Stimmen. Zusammenfassung, Aufgaben und „Ask“ sind optional und verwenden deinen eigenen API-Schlüssel. „Notes“ ist derzeit nur auf dem Mac verfügbar; die Windows-App hat keine Notizfunktion. Die Messwerte hinter den Konstanten stehen in [notes-measurements.md](notes-measurements.md).

## Ablauf in der richtigen Reihenfolge

1. **Aufnahme** (`MeetingRecorder.swift`, `SystemAudioTap.swift`). Zwei Spuren, niemals gemischt: das Mikrofon und der Ton, den der Mac über einen Core-Audio-Prozess-Tap wiedergibt (`CATapDescription`, ein globaler Tap, der talkflow selbst ausschließt). Der Tap erfordert macOS 14.2 oder neuer sowie die Berechtigung „System Audio Recording“; auf älterem macOS zeigt die Notes-Seite an, was fehlt, und die Aufnahme bleibt deaktiviert. Es wird niemals „Screen Recording“ oder `ScreenCaptureKit` verwendet, und es erfolgt keine Verbindung zur Meeting-App. Die Besprechungsaufnahme berührt den Recorder des Diktats nicht, sodass das Diktat während einer Besprechung und während der Erstellung der Notizen weiter funktioniert.
2. **Echo-Unterdrückung** (`EchoStage`): entfernt den Ton der Gegenseite aus der Mikrofonspur, damit Stimmen aus den Lautsprechern nicht doppelt gezählt werden. Sie wird übersprungen, wenn die Ausgabe durchgehend über Kopfhörer lief.
3. **Stimmunterscheidung**, ausschließlich auf der Systemspur, durch den Sprecher-Helper `Contents/Helpers/talkflow-diarize` (ein separates Swift-Paket auf Basis von FluidAudio unter `Helpers/talkflow-diarize`). Er läuft nur auf Apple Silicon mit macOS 14 oder neuer und benötigt die heruntergeladenen Sprechermodelle; andernfalls wird die Gegenseite als „Everyone else“ beschriftet. Die Mikrofonseite ist „You“; andere Stimmen sind „Speaker 1“, „Speaker 2“ usw.; ein im Gespräch genannter Name kann ein Label ersetzen. Der Helper schreibt ausschließlich Sprecherwechsel. Es werden keine Stimmdaten gespeichert und keine Stimmen über Besprechungen hinweg wiedererkannt.
4. **Transkription** durch whisper.cpp auf einem privaten `whisper-server`, der für Notizen gestartet wird und nur auf `127.0.0.1` lauscht. Er nutzt `large-v3-turbo`, sofern dieses Modell auf der Festplatte liegt, andernfalls das Diktatmodell.
5. **Speichern**: zuerst wird das Transkript geschrieben, danach wird das Audio gelöscht. Das Audio bleibt nur erhalten, wenn das Schreiben der Notizen oder das Löschen des Audios fehlschlägt; die Notiz wird dann als fehlgeschlagen (niemals als fertig) angezeigt und bietet **Delete audio** und **Delete** an.

## Speicherort der Daten

```
~/Library/Application Support/talkflow/notes/<id>/
  note.json        Details zur Notiz (Titel, Start, Länge, Status, Sprechernamen)
  transcript.json  sobald erstellt
  summary.json     nur wenn eine Zusammenfassung erstellt wurde
  document.json    die bearbeiteten Notizen des Tabs „Summary“, sobald bearbeitet
  questions.json   nur wenn „Ask“ genutzt wurde
  audio/           die beiden aufgenommenen Spuren, nur bis das Transkript gespeichert ist
```

Vor der Notizfunktion hat talkflow abgesehen von gelernten Wörtern keinen gesprochenen Text gespeichert. Die Sprechermodelle liegen neben den Sprachmodellen unter `~/Library/Application Support/TalkFlow/models/diarization/`. Die Deinstallation entfernt die Modelle und behält den Datenordner einschließlich der Notizen.

Protokolle (`~/Library/Logs/talkflow/talkflow.log`) enthalten nur Anzahlen und Dauern: niemals Transkripttext, Sprechernamen, Zusammenfassungen oder Fragen. Das muss bei jeder neuen Log-Zeile so bleiben.

## Netzwerk

Kein Netzwerkzugriff für Notizen, abgesehen von:

- zwei optionalen Downloads, die du in der Notes-Liste startest: das Sprachmodell `large-v3-turbo` (ca. 574 MB, gemeinsam genutzt mit „Accurate final pass“) und die Sprechermodelle (ca. 21 MB, von Hugging Face, `FluidInference/speaker-diarization-coreml`);
- Zusammenfassung, Aufgaben und „Ask“, sobald ein Anthropic- oder OpenAI-Schlüssel unter `Settings > API keys` gespeichert ist (talkflow fragt vor der ersten Anfrage an einen Anbieter einmalig nach; ohne Schlüssel wird nichts gesendet). Es wird ausschließlich der Transkripttext mit den Sprechernamen – niemals Audio – mit deinem Schlüssel und auf deine Rechnung an Anthropic (falls ein Anthropic-Schlüssel gespeichert ist) oder OpenAI gesendet.

## Notizen im Dokumentstil

Die Zusammenfassungsanfrage liefert eine einzelne JSON-Antwort, die eine Seite im Dokumentstil füllt. Alles Folgende stammt aus dieser einzigen Anfrage, niemals aus einer zweiten.

- **Titel und Beschreibung.** Die Antwort schlägt einen Titel (3 bis 7 Wörter) und eine einzeilige Beschreibung (höchstens 10 Wörter) vor. `NotesDoc.cleanTitle` und `cleanDescription` bereinigen sie (Anführungszeichen, abschließende Punkte und generische Wörter wie „Meeting“ werden abgelehnt). Eine neue Zusammenfassung aktualisiert die Beschreibung und ersetzt den Titel nur, solange er ein Platzhalter oder ein früherer automatischer Titel ist. Ein manuell eingegebener Titel wird niemals geändert. Das Leeren des Titels im Editor setzt ihn auf den Platzhalter zurück.
- **Sprechernamen.** Die Anfrage wird mit sortierten Schlüsseln serialisiert, sodass das Modell die Felder in alphabetischer Reihenfolge schreibt. Die Antwortfelder sind so benannt, dass dies der gewünschten Reihenfolge entspricht: `attendees` kommt zuerst (das Modell sucht zuerst nach Namen), danach `decisions`, `description`, `details`, `next_steps`, `summary`, `summary_times`, `title`; innerhalb von `attendees`: `label`, `quote`, `quote_time`, `relation`, `speaker_name`, `strength`. Ältere Feldnamen (`speakers`, `action_items`, `name`, `kind`, `evidence`, `time`, `confidence`) werden weiterhin dekodiert. Der Prompt gibt ein positives Verfahren pro Label vor: Prüfe die Zeile vor und nach einem Sprecher auf eine Anrede (Relation `"addressed"`, Richtung explizit: wer „Thanks, Marcus“ sagt, ist nicht Marcus), andernfalls eine Selbstvorstellung (`"introduced"`). `strength` ist `high`, `medium` oder `low`. `NotesAI.nameReview` prüft jeden Eintrag und gibt bei Ablehnung einen festen Grund zurück (`"no name"`, `"not a speaker label"`, `"speaker already named"`, `"generic name"`, `"too long"`, `"low confidence"`, `"unknown kind"`, `"quote not found"`, `"name not in quote"`, `"introduced by someone else"`, `"named speaker said it"`, `"not next to the named speaker"`, `"two names for one speaker"`, `"name on two speakers"`, `"name already used"`). `high` und `medium` bestehen, `low` wird abgelehnt. Ungültige Namen werden verworfen und lassen die Antwort niemals fehlschlagen. Ein manuell gesetzter Name wird niemals ersetzt. `NotesModel.clearSuggestedName` setzt einen Sprecher auf „Speaker N“ zurück und markiert ihn als manuell gesetzt. Eine lange Besprechung führt die Namen ihrer Teile zusammen (`NotesAI.mergedNames`).
- **Lokaler Vokativ-Durchgang.** Ganz ohne Modell durchsucht `NotesAI.localVotes` das Transkript nach direkt angesprochenen Namen: Ein Satz, der mit „Name,“ beginnt oder „over to Name“ enthält, benennt die nächste sprechende Person; „Thanks, Name“, „Hi Name“ oder ein angehängtes „, Name“ benennt die vorherige. Ein Name umfasst höchstens zwei großgeschriebene Wörter und darf kein Stoppwort sein (okay, sorry, everyone, Wochentage, Monate u. ä.). `NotesAI.localNames` vergibt einen Namen nur, wenn genau ein Name mindestens zwei gezählte Stimmen hat, keine andere Person eine Stimme für diesen Namen besitzt und kein anderer Sprecher ihn bereits trägt. `NotesAI.combinedNames` führt diese mit den akzeptierten Modellnamen zusammen; bei Widersprüchen wird kein Name vergeben.
- **Gespeicherte Referenzen folgen Umbenennungen.** Im gespeicherten Zusammenfassungstext wird das Label oder der Name eines Sprechers als `{{s2}}`-Token gespeichert (`NotesDoc.tokenizing`) und bei Anzeige, Kopieren oder Weiterversand in den aktuellen Anzeigenamen aufgelöst (`NotesDoc.resolving`). Alte Zusammenfassungen ohne Tokens bleiben unverändert.
- **Diagnose.** `--notesasktest` schreibt zusätzlich die Rohtexte der Antworten, die Prüfung jedes vorgeschlagenen Namens und die Anzahl der Umbenennungen in die Ergebnisdatei (Besprechungstext, nur lokal) und gibt eine Zählzeile aus: `names: proposed N, applied M, rejected K (reason xC, ...)`, danach `local names: N vote(s) counted, M name(s)`.
- **Layout.** Der Header einer Besprechung (Zurück, Kopieren- und Löschen-Symbole, Titel, Datumszeile sowie die Tabs `Summary`, `Ask` und `Transcript`) bleibt fixiert; nur der Tab darunter scrollt. Der Tab `Summary` ist ein bearbeitbares Dokument: `/` in einem leeren Block öffnet ein Menü (Text, Heading, Bullet list, To-do); `[] `, `- ` und `# ` am Blockanfang erzeugen ein To-do, eine Aufzählung oder eine Überschrift. Änderungen werden automatisch in `document.json` gespeichert; `summary.json` bleibt unverändert.
- **Ask** ist ein eigener Tab: Das Gespräch füllt die Seite unter dem Header, Antworten lesen sich ohne Sprechblase wie die Zusammenfassung, das Eingabefeld bleibt unten angeheftet. Vor der ersten Frage weist eine Zeile darauf hin, dass jede Frage das Transkript mit dem eigenen Schlüssel an den Anbieter sendet.
- **Abwärtskompatibel.** Jedes neue Feld ist optional, sodass früher gespeicherte Notizen weiterhin geöffnet werden können: `titleSource` und `subtitle` in `note.json`, `nameSource` pro Sprecher sowie `details`, `title`, `subtitle`, `suggestedNames` und der `status` einer Entscheidung in `summary.json`.
- Protokolle enthalten nur Anzahlen (Details, vorgeschlagene Namen, ob ein Titel gesetzt wurde), niemals den Text.

## In dieser Version nicht enthalten

Kein Live-Transkript, keine Windows-Notizfunktion, keine Kalenderanbindung und keine automatische Meeting-Erkennung, kein Wiedererkennen von Stimmen über Meetings hinweg und kein lokales Modell für Zusammenfassungen. Es gibt keine eingebaute Einwilligungserinnerung für Aufnahmen: Die Information der anderen Teilnehmenden liegt in der Verantwortung des Nutzers und unterliegt den jeweiligen lokalen Gesetzen.

## Selbsttests

Aus einem Build ausführen (`swift build`, dann `"$(swift build --show-bin-path)/talkflowd" <flag>`). Test-Fixtures liegen niemals im Repository, sondern unter `~/Library/Application Support/talkflow/test-fixtures/`.

| Flag | Was geprüft wird | Ausgabe |
|---|---|---|
| `--notestest` | reine Logik und Notizspeicher in einem temporären Ordner (Merge-, Sprecher-, Label- und Kopierregeln). Keine Fixtures nötig; läuft in CI | `$TMPDIR/talkflow-notestest.log` |
| `--capturetest [seconds]` | echte Aufnahme für wenige Sekunden (Standard 10): Dauern, Sample-Zähler gegen Systemuhr, Pegel, System-Audio-Status; löscht Audio danach | `$TMPDIR/talkflow-capturetest.log` |
| `--echotest [folder]` | Echo-Unterdrückung auf den digitalen Echo-Fixtures (Standard `test-fixtures/echo/digital`) | `$TMPDIR/talkflow-echotest.log` |
| `--diarizetest [--helper PATH] [--models DIR]` | Sprecher-Helper auf den Diarisierungs-Fixtures (`test-fixtures/spikes/diarization/fixtures`): Fehlerrate, erkannte Stimmen, Laufzeit | `$TMPDIR/talkflow-diarizetest.log` |
| `--notespipeline <mic.wav> <system.wav> [options]` | gesamte Nach-Stopp-Pipeline auf zwei WAV-Dateien mit Transkript-JSON-Ausgabe (`--out`) | Zahlen auf stdout |
| `--fakemeeting [folder] [--dry-run [--misaligned \| --headphones \| --silent-user]] [--dictionary] [--keep-debug DIR] [--fake-pipeline]` | End-to-End-Test auf einer künstlichen Besprechung (`test-fixtures/fakemeeting`). **Spielt Ton ab**, sofern nicht `--dry-run` | Terminal und `$TMPDIR/talkflow-fakemeeting.log` |
| `--notesprobe <mic.wav> <system.wav> [--dump DIR] [--no-residue]` | nur die Audiostufen ohne Sprach-Engine: Leakage, verworfene Bereiche, Teilstücke | `$TMPDIR/talkflow-notesprobe.log` |
| `--notesasktest <transcript.json> [summary \| ask "<question>"] [anthropic \| openai]` | eine echte Summary- oder Ask-Anfrage mit gespeichertem Schlüssel. **Kostenpflichtig** über diesen Schlüssel | `$TMPDIR/talkflow-notesasktest.json` |

## Debug-Daten (nur lokale Test-Builds)

Eine versteckte Einstellung (standardmäßig aus, ohne Schalter in der App) behält vor dem Löschen eine Kopie des Audios und der Pipeline-Zahlen:
`defaults write com.samir.talkflow notesKeepDebugData -bool true` (App beenden und neu öffnen), zum Beenden `defaults delete com.samir.talkflow notesKeepDebugData`. Jede Notiz legt dann `~/Library/Application Support/talkflow/debug-runs/<note id>/` mit beiden Audiospuren und den Pipeline-Daten an (kein Transkripttext). Der normale Notizordner löscht sein Audio weiterhin wie gewohnt; **diese Kopien bleiben erhalten, bis du sie von Hand löschst.**

## Lizenzen

Der Sprecher-Helper enthält FluidAudio (Apache-2.0) und nutzt dessen Core-ML-Sprechermodelle (CC-BY-4.0: Namensnennung für pyannote, WeSpeaker, BUT Speech@FIT und Fluid Inference; die Dateien sind modifizierte Konvertierungen). Die Hinweise liegen in `Helpers/talkflow-diarize/THIRD-PARTY-NOTICES.txt` und werden als `Contents/Resources/talkflow-diarize-NOTICES.txt` neben der Lizenz von whisper.cpp ausgeliefert.
