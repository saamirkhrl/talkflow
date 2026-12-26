<div align="center">

<img src="client/app/icon.svg" alt="talkflow" width="96" height="96">

# talkflow

**Kostenloses Open-Source-Diktat, das lokal auf deinem eigenen Computer läuft!**<br>
Halte <kbd>fn</kbd> gedrückt, sprich und lass los. Deine Wörter werden direkt in die gerade aktive App getippt.

[![Latest release](https://img.shields.io/github/v/release/saamirkhrl/talkflow?label=release&color=1f1e22)](https://github.com/saamirkhrl/talkflow/releases/latest)
[![License: MIT](https://img.shields.io/github/license/saamirkhrl/talkflow?color=1f1e22)](LICENSE)
[![Platforms](https://img.shields.io/badge/platform-macOS%20%7C%20Windows-1f1e22)](#download)
[![GitHub stars](https://img.shields.io/github/stars/saamirkhrl/talkflow?style=flat&color=1f1e22)](https://github.com/saamirkhrl/talkflow/stargazers)
![Visits](https://visitor-badge.laobi.icu/badge?page_id=saamirkhrl.talkflow&left_text=visits&left_color=%231f1e22)

[Website](https://talkflow.live) · [Download](#download) · [Fehler melden](https://github.com/saamirkhrl/talkflow/issues/new) · [Sicherheit](SECURITY.md) · [English](README.md) · [Español](README.es.md)

</div>

<p align="center">
<a href="https://www.star-history.com/#saamirkhrl/talkflow&Date">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/svg?repos=saamirkhrl/talkflow&type=Date&theme=dark">
    <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/svg?repos=saamirkhrl/talkflow&type=Date">
    <img alt="Star history chart for saamirkhrl/talkflow" src="https://api.star-history.com/svg?repos=saamirkhrl/talkflow&type=Date">
  </picture>
</a>
</p>

<br>

<p align="center">
<img src="docs/how-it-works.svg" alt="So funktioniert talkflow: fn gedrückt halten, Whisper transkribiert auf deinem Mac, einfache Regeln bereinigen den Text, die Wörter werden in deine App getippt">
</p>

## Inhalt

- [Funktionen](#funktionen)
- [Download](#download)
- [So funktioniert es](#so-funktioniert-es)
- [Erster Start](#erster-start)
- [Datenschutz](#datenschutz)
- [Deinstallieren](#deinstallieren)
- [Fehlerbehebung](#fehlerbehebung)
- [Mitwirken](#mitwirken)
- [Lizenz](#lizenz)

## Funktionen

- **Funktioniert in jeder App.** Der Text landet im fokussierten Eingabefeld – egal ob Chat, E-Mail, Terminal oder Dokument.
- **Privat von Grund auf.** Sprache wird von Whisper ([whisper.cpp](https://github.com/ggml-org/whisper.cpp)) direkt auf deinem eigenen Prozessor erkannt. Es funktioniert auch ohne WLAN.
- **Kostenlos und ohne Konto.** Keine Registrierung, kein Abo und kein Wortlimit.
- **Sauberer Text.** Gesprochene Satzzeichen, Listen und das Entfernen von Füllwörtern werden automatisch erledigt.
- **Lernt deine Begriffe.** Namen und Fachwörter, die du korrigierst, werden gespeichert.
- **Dein eigenes Tastenkürzel.** Standardmäßig <kbd>fn</kbd>, oder jede andere Modifikatortaste bzw. Kombination, die du aufzeichnest.
- **Ein Startbildschirm.** Diktierte Wörter, Sprechgeschwindigkeit, deine tägliche Serie und die gesparte Tippzeit.
- **Besprechungsnotizen (Mac).** Im Bereich „Notes“ des App-Fensters kannst du ein Gespräch aufzeichnen und erhältst ein lokal auf deinem Mac erstelltes Transkript mit getrennten Stimmen. Eine Zusammenfassung, Aufgaben und Fragen zur Besprechung sind optional und nutzen deinen eigenen API-Schlüssel. Derzeit nur für Mac.
- **Freihändig.** Tippe zweimal auf <kbd>fn</kbd>, um weiterzudiktieren, ohne die Taste gedrückt zu halten; tippe erneut zum Beenden oder drücke <kbd>esc</kbd> zum Abbrechen.
- **Über die Menüleiste.** Starte das Diktat, erstelle Besprechungsnotizen und öffne deine letzten Notizen über das Symbol in der Menüleiste.
- **Eine Aufnahmeleiste.** Während eine Besprechung aufgenommen wird, zeigt eine kleine Leiste am unteren Bildschirmrand die Zeit, die Pegel beider Stimmen und Stopp an. Du kannst sie beliebig verschieben.
- **Optionale Verbindungen, alle standardmäßig deaktiviert** (Settings > Connections):
  - **Besprechungserinnerungen.** Eine Minute vor einem Termin in deinem Kalender bietet talkflow an, dem Anruf beizutreten und Notizen zu machen, und Home listet die nächsten Termine auf. Es liest die bereits in der Kalender-App (Google, iCloud, Exchange) auf deinem Mac eingerichteten Kalender – eine Google-Anmeldung ist nicht nötig.
  - **Claude kann deine Notizen lesen.** Ein lokaler MCP-Server (`talkflowd --mcp`) erlaubt es Claude Code, Claude Desktop und anderen MCP-Apps, deine Besprechungsnotizen aufzulisten, zu durchsuchen und zu lesen. Nur Lesezugriff, kein Konto, kein Netzwerk.
  - **Verschlüsselte Synchronisierung.** Hält Notizen über einen von dir gewählten Ordner (z. B. in iCloud Drive) zwischen deinen Macs synchron. Notizen werden auf deinem Mac mit einem Schlüssel versiegelt, den nur deine Macs besitzen; Audio wird niemals synchronisiert.
  - **Azure AI Foundry.** Nutze ein Claude- oder OpenAI-Modell, das in deiner eigenen Foundry-Ressource bereitgestellt ist, statt eines direkten API-Schlüssels (Settings > API keys).
  - **OpenRouter.** Nutze jedes Modell auf OpenRouter mit deinem eigenen Schlüssel für Besprechungsnotizen; ein Claude-Modell übernimmt zusätzlich Zeichensetzung und Korrekturen (Settings > API keys).

## Download

| Plattform | Download |
|---|---|
| macOS (Apple Silicon) | [Download](https://talkflow.live/download/mac-apple-silicon) |
| macOS (Intel) | [Download](https://talkflow.live/download/mac-intel) |
| Windows (x64, läuft auch auf Arm) | [Download](https://talkflow.live/download/windows-x64) |

**Voraussetzungen:** macOS 13 oder neuer bzw. Windows 10 (1809) oder neuer. Das Sprachmodell benötigt etwa 200 MB Speicherplatz, zuzüglich etwa 574 MB für das optionale, genauere Final-Pass-Modell, das nur heruntergeladen wird, wenn du in den Einstellungen „Accurate final pass“ aktivierst. Besprechungsnotizen erfordern macOS 14.2 oder neuer; sie können dasselbe größere Modell und – zur Stimmunterscheidung (nur Apple Silicon) – etwa 21 MB an Sprechermodellen verwenden, die beide erst auf Klick heruntergeladen werden.

### Aus dem Quellcode kompilieren

Du benötigst die Swift-Toolchain (`xcode-select --install`) und `cmake`, um die Spracherkennungs-Engine zu bauen ([cmake.org](https://cmake.org/download/), `brew install cmake` oder `pip3 install cmake`).

```bash
git clone https://github.com/saamirkhrl/talkflow.git
cd talkflow
./install.sh
```

## So funktioniert es

1. Halte <kbd>fn</kbd> gedrückt und sprich.
2. Lass <kbd>fn</kbd> los.
3. Deine Wörter werden einmalig beim Loslassen in das fokussierte Textfeld getippt.

Während du sprichst, wird nichts getippt – es wird also niemals etwas gelöscht und neu geschrieben. Das sorgt für ein flüssiges Gefühl. Derzeit nur auf Englisch.

Um ein anderes Tastenkürzel zu verwenden, öffne **Settings > Shortcut** und wähle Right Option, Right Command, Control + Option oder zeichne dein eigenes auf.

## Erster Start

Die Einrichtung führt dich Schritt für Schritt durch den Prozess:

1. **Berechtigungen:** Mikrofon (Microphone) und Bedienungshilfen (Accessibility). Über Accessibility erkennt talkflow auch die <kbd>fn</kbd>-Taste, sodass keine Eingabeüberwachung (Input Monitoring) angefragt wird (und talkflow dort auch nicht erscheint). Besprechungsnotizen fragen bei der ersten Aufnahme zusätzlich nach der Berechtigung „System Audio Recording“.
2. **Sprach-Engine:** Lädt das englische Modell (ca. 190 MB) herunter und startet die Engine im Hintergrund. Die Engine (`whisper-server` von whisper.cpp) wird direkt in der App unter `talkflow.app/Contents/Helpers/whisper-server` mitgeliefert – Homebrew ist nicht erforderlich.

<details>
<summary>Upgrade von einer Homebrew-basierten Installation</summary>

Wenn eine frühere talkflow-Version die Engine über `whisper-cpp` aus Homebrew eingerichtet hat, stellt talkflow seinen Hintergrunddienst beim nächsten Start automatisch auf die mitgelieferte Engine um und behält dabei dein Modell und deine Einstellungen. `whisper-cpp` von Homebrew bleibt installiert; mit `brew uninstall whisper-cpp` kannst du es entfernen, falls es sonst nicht benötigt wird.

</details>

## Datenschutz

- **Sprache bleibt auf deinem Computer.** Sie wird lokal von Whisper auf deinem Mac oder PC transkribiert. Diktat-Audio wird ausschließlich im Arbeitsspeicher gehalten und niemals auf die Festplatte geschrieben.
- **Besprechungsnotizen (Mac).** Wenn du in „Notes“ auf **Start recording** klickst, zeichnet talkflow dein Mikrofon und getrennt davon den Ton deines Macs über einen Core-Audio-Prozess-Tap auf (macOS 14.2 oder neuer, mit der Berechtigung „System Audio Recording“). Es verwendet niemals die Bildschirmaufnahme (Screen Recording) und verbindet sich nie mit deiner Meeting-App. Die Aufnahme wird auf der Festplatte gespeichert, bis die Notizen erstellt sind: Echo-Unterdrückung, Stimmunterscheidung und Whisper-Transkription laufen komplett auf deinem Mac, und das Audio wird sofort nach dem Speichern des Transkripts gelöscht. Es bleibt nur erhalten, wenn das Schreiben der Notizen oder das Löschen des Audios fehlschlägt – dann weist die Notiz darauf hin und bietet **Delete** an. Notizen nutzen kein Netzwerk, abgesehen von zwei Downloads auf Klick (ein größeres Sprachmodell mit ca. 574 MB und Sprechermodelle mit ca. 21 MB von Hugging Face) sowie der unten beschriebenen Option für API-Schlüssel. Protokolle enthalten nur Anzahlen und Dauern, niemals Gesprochenes. **Es liegt in deiner Verantwortung, die anderen Teilnehmenden darüber zu informieren, dass aufgenommen wird; die rechtlichen Vorschriften unterscheiden sich je nach Land und Region.**
- **Optionale Cloud-Schlüssel.** Unter `Settings > API keys` kannst du deinen eigenen OpenAI-Schlüssel (Transkription) oder Anthropic-Schlüssel (Zeichensetzung) hinterlegen. Dieser Schritt geht dann an den jeweiligen Anbieter und wird über dein Konto abgerechnet. Ohne Schlüssel ist diese Funktion deaktiviert. Ohne Apple Intelligence nutzen die (standardmäßig deaktivierten) KI-Korrekturen bei aktiver Claude-Zeichensetzung ebenfalls den Anthropic-Schlüssel, sodass der diktierte Text in einer zweiten, kostenpflichtigen Anfrage an Anthropic gesendet wird. Zusammenfassung, Aufgaben und „Ask“ in Besprechungsnotizen verwenden deinen Schlüssel, sobald einer gespeichert ist (talkflow fragt vor der ersten Anfrage einmalig nach): Nur der Transkripttext einer Besprechung (niemals Audio) wird an Anthropic – oder, falls nur ein OpenAI-Schlüssel vorhanden ist, an OpenAI – gesendet und über dein Konto abgerechnet.
- **Optionale Verbindungen.** Jede Verbindung ist ausgeschaltet, bis du sie aktivierst, und erklärt vorher genau, was sie tut.
  - *Besprechungserinnerungen* fragt macOS bei der ersten Aktivierung nach Kalenderzugriff und liest Termine ausschließlich lokal auf deinem Mac. Titel und Links bleiben im Arbeitsspeicher und werden weder auf die Festplatte geschrieben noch irgendwohin gesendet.
  - *Der MCP-Server* läuft nur, wenn eine von dir eingerichtete MCP-App ihn startet, kommuniziert über eine lokale Pipe (kein Netzwerkport) und bietet ausschließlich Lesezugriff. Solange der Schalter aus ist, beantwortet er jede Anfrage leer. Was die verbundene App mit den gelesenen Inhalten macht, liegt bei dieser App.
  - *Verschlüsselte Synchronisierung* versiegelt jede Notiz mit AES-GCM und einem 256-Bit-Schlüssel, der neben deinen API-Schlüsseln unter `~/Library/Application Support/com.samir.talkflow/sync-key` liegt (nur für dich lesbar), und schreibt ausschließlich versiegelte Dateien in den von dir gewählten Ordner. Datei- und Ordnernamen sind verschlüsselte Hashes, sodass der Ordner nicht verrät, welche Notiz welche ist. Der Schlüssel gelangt nur auf einen anderen Mac, wenn du seinen Wiederherstellungscode selbst dorthin überträgst. Es gibt keinen talkflow-Server.
  - *Azure AI Foundry* sendet denselben Transkripttext wie die oben beschriebene Schlüsseloption stattdessen an deine eigene Foundry-Ressource und rechnet über dein Azure-Konto ab.
  - *OpenRouter* sendet denselben Transkripttext erst nach dem Speichern eines Schlüssels an OpenRouter und weiter an das von dir gewählte Modell; die Abrechnung erfolgt über dein OpenRouter-Konto. Audio verlässt deinen Mac niemals.
- **Update-Prüfungen.** Die App prüft kurz nach dem Start (wenn du online bist), alle paar Stunden im laufenden Betrieb sowie beim Öffnen des App-Fensters auf GitHub nach Updates. Dabei wird nur die kleine Manifest-Datei des Releases heruntergeladen. Updates werden erst installiert, wenn du klickst und die heruntergeladene Datei mit der SHA-256-Prüfsumme des Releases übereinstimmt. Siehe [docs/de/releases.md](docs/de/releases.md).
- **Installationszähler.** Beim ersten Start eines offiziellen Releases mit Internetverbindung sendet die App eine einzelne leere Anfrage, damit Installationen gezählt werden können. Es werden keine ID und keine Angaben über dich, deinen Computer oder deine Nutzung übertragen; nach erfolgreichem Versand wird nie wieder etwas gesendet. Builds aus dem Quellcode senden nichts. Siehe [docs/de/telemetry.md](docs/de/telemetry.md).
- **Deine Daten** liegen in einem einzigen Ordner: `~/Library/Application Support/talkflow/` auf dem Mac, `%APPDATA%\talkflow\` unter Windows. `stats.json` speichert deine Statistiken und `settings.json` deine Einstellungen und gelernten Wörter. Auf dem Mac liegen Besprechungsnotizen dort unter `notes/<id>/` (Transkript, Notizdetails sowie ggf. Zusammenfassung oder Fragen); abgesehen von gelernten Wörtern ist dies der einzige gesprochene Text, den talkflow speichert. Unter Windows befinden sich Modelle und Logs in `%LOCALAPPDATA%\talkflow\`.
- **Alle Details** findest du in der [Datenschutzerklärung](https://talkflow.live/privacy).

## Deinstallieren

Scrolle in den **Settings** von talkflow zu **Uninstall talkflow** und klicke auf **Uninstall...**. Dabei werden die App (inklusive eingebetteter Sprach-Engine), der Hintergrunddienst der Engine, die Sprachmodelle, gespeicherte API-Schlüssel, Logs, Caches, der Anmeldeobjekt-Eintrag und die Berechtigungen der App entfernt. Homebrew und darüber installierte Pakete werden nicht angefasst.

Dein Datenordner – einschließlich der Besprechungsnotizen – bleibt erhalten, sodass du nach einer Neuinstallation genau dort weitermachen kannst. Lösche `~/Library/Application Support/talkflow/` für einen komplett sauberen Neustart.

## Fehlerbehebung

| Symptom | Lösung |
|---|---|
| Das Halten von `fn` bewirkt nichts | Klicke mit der rechten Maustaste auf das talkflow-Symbol in der Menüleiste, wähle **Finish setup...** (erscheint, solange etwas fehlt; Home hat denselben Link) und folge den Anweisungen. Wenn Accessibility gerade erst erteilt wurde, klicke auf **Restart talkflow**. |
| Die Emoji-Auswahl oder das Diktat öffnet sich beim Drücken von `fn` | System Settings > Keyboard > „Press the globe key to“ > **Do Nothing**. |
| Es erscheinen keine Wörter | Möglicherweise läuft die Sprach-Engine nicht. `curl http://127.0.0.1:8178/` sollte antworten. Log: `~/Library/Logs/TalkFlow/whisper-server.log`. Neustart mit `launchctl kickstart -k gui/$(id -u)/com.samir.talkflow.whisperserver`. |
| Das Setup meldet, dass die Sprach-Engine fehlt | Die App ist beschädigt oder unvollständig. Lade talkflow erneut herunter und ersetze die Kopie in Applications. |
| Eine Berechtigung ist aktiviert, funktioniert aber trotzdem nicht (oft direkt nach einem Update) | macOS hält die Berechtigung noch für die vorherige Kopie. Klicke mit der rechten Maustaste auf das talkflow-Symbol in der Menüleiste, wähle **Finish setup...** und drücke **Reset and allow again**, oder entferne talkflow in den System Settings mit **-** aus der Liste, füge es mit **+** wieder hinzu und aktiviere es. Hintergrund: [docs/de/signing.md](docs/de/signing.md). |

Immer noch Probleme? [Eröffne ein Issue](https://github.com/saamirkhrl/talkflow/issues/new) mit deiner macOS-Version und dem, was du bereits versucht hast.

## Mitwirken

Fehlerberichte, Ideen und Pull Requests sind herzlich willkommen.

- **Fehler und Ideen:** [Eröffne ein Issue](https://github.com/saamirkhrl/talkflow/issues). Gib deine Betriebssystemversion und Schritte zum Reproduzieren an.
- **Pull Requests:** Halte jeden PR auf eine einzelne Änderung fokussiert und beschreibe, wie du sie getestet hast.
- **Dokumentation:** Tippfehlerkorrekturen und Klarstellungen im README oder unter `docs/` sind als kleine PRs willkommen.
- **Sicherheitslücken:** Bitte eröffne kein öffentliches Issue. Siehe [SECURITY.md](SECURITY.md) für die private Meldung.

## Lizenz

talkflow wird unter der [MIT-Lizenz](LICENSE) veröffentlicht.
