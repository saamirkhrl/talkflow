# Releases und Updates

_Gekürzte Übersetzung. Maßgeblich ist die [englische Fassung](../releases.md)._

Jedes talkflow-Release auf GitHub enthält eine kleine JSON-Datei, `talkflow-release.json`, die alle angehängten Builds mitsamt SHA-256-Prüfsumme und Dateigröße auflistet. Jede App (heute macOS und Windows, später Linux) prüft über eine einzige URL auf Updates:

```
https://github.com/saamirkhrl/talkflow/releases/latest/download/talkflow-release.json
```

GitHub liefert `releases/latest/download/<name>` vom neuesten veröffentlichten Release (keine Vorabversion), sodass die URL unverändert bleibt.

## Das Manifest

```json
{
  "schema": 1,
  "version": "0.1.4",
  "tag": "v0.1.4",
  "published": "2026-10-05T12:00:00Z",
  "notesUrl": "https://github.com/saamirkhrl/talkflow/releases/tag/v0.1.4",
  "notes": "short plain-text release notes (may be empty)",
  "platforms": {
    "macos": {
      "universal": {
        "update":    { "name": "talkflow-macos.zip", "url": "...", "sha256": "<hex>", "size": 123 },
        "installer": { "name": "talkflow-macos.dmg", "url": "...", "sha256": "<hex>", "size": 456 }
      }
    },
    "windows": {
      "x64":   { "update": { "name": "talkflow-windows-x64-setup.exe", "...": "..." },
                 "installer": { "name": "talkflow-windows-x64-setup.exe", "...": "..." } }
    },
    "linux": {}
  }
}
```

- `schema` ist `1`. Sie ändert sich nur bei Anpassungen, die ältere Apps nicht lesen können; eine App mit unbekanntem Schema behandelt das Manifest als fehlend.
- `version` ist das Tag ohne führendes `v`. Apps vergleichen es numerisch (`0.10.0` ist neuer als `0.9.2`).
- `notes` enthält den Release-Text als Klartext (ohne Markdown-Hervorhebungen und Link-Syntax), maximal 2000 Zeichen.
- Jeder Asset-Eintrag enthält `name`, `url` (GitHub-Download-URL), `sha256` (Hex in Kleinbuchstaben) und `size` (Bytes).
- `update` wird von einer installierten App zur Aktualisierung geladen; `installer` laden neue Nutzer herunter. Unter Windows und Linux ist beides dieselbe Datei.
- `macos`, `windows` und `linux` sind immer vorhanden, ggf. leer. Eine Architektur erscheint nur, wenn ihr Asset am Release hängt.
- Apps ignorieren Plattformen, Architekturen und Schlüssel, die sie nicht kennen.

### Asset-Namen

Die Namen sind fest vorgegeben. Die Website verlinkt auf `releases/latest/download/<name>`, und der Generator erkennt nur diese Dateien:

| Asset | Plattform / Architektur | Rollen |
|---|---|---|
| `talkflow-macos.zip` | macos / universal | update |
| `talkflow-macos.dmg` | macos / universal | installer |
| `talkflow-windows-x64-setup.exe` | windows / x64 | update, installer |
| `talkflow-linux-x64.AppImage` | linux / x64 | update, installer (reserviert) |
| `talkflow-linux-arm64.AppImage` | linux / arm64 | update, installer (reserviert) |

Jedes andere Asset an einem Release (sowie das Manifest selbst) wird übersprungen.

## Wie jede App ihren Build findet

- **macOS** (`Sources/talkflowd/Updater.swift`) liest `platforms.macos.universal.update`. Der Eintrag zählt nur mit einer `https`-URL und einem 64-stelligen SHA-256-Hash. Fehlt das Manifest (ältere Releases), ist es kein gültiges JSON oder hat es ein unbekanntes Schema, fällt die App auf die GitHub-API (`api.github.com/repos/saamirkhrl/talkflow/releases/latest`) zurück und nimmt das erste `.zip`-Asset (inkl. GitHub-`digest`, falls vorhanden). Vor der Installation wird die SHA-256-Prüfsumme der heruntergeladenen ZIP-Datei geprüft; bei Abweichung wird die Installation verweigert.
- **Windows** liest `platforms.windows.x64.update`. Windows liefert einen einzigen Build (`x64`) für jeden PC; Windows on Arm führt ihn über Emulation aus. Es gibt keinen `arm64`-Build.
- **Linux** liest (sobald vorhanden) `platforms.linux.<arch>.update`.

### Wann die Mac-App prüft

- Etwa 10 Sekunden nachdem das Netzwerk erreichbar ist (bei Offline-Betrieb erfolgt kein Versuch), danach alle 6 Stunden im laufenden Betrieb. Diese Hintergrundprüfungen schlagen still fehl (nächster Versuch frühestens nach 15 Minuten).
- Beim Öffnen des App-Fensters, sofern die letzte Prüfung mehr als 6 Stunden zurückliegt. Über **Check for updates** im Footer kann jederzeit manuell geprüft werden.

Wird eine neuere Version gefunden, zeigt das Rechtsklick-Menü des Menüleisten-Symbols oben **Update to X.Y.Z...** und macOS sendet einmalig eine Benachrichtigung. Erst ein Klick auf **Update to X.Y.Z** lädt, verifiziert, installiert und startet die App neu.

## Wie ein Release sein Manifest erhält

`scripts/release-manifest.py` (Python 3, nur Standardbibliothek, benötigt ein authentifiziertes `gh`) erzeugt das Manifest für ein Tag:

```bash
scripts/release-manifest.py v0.1.4                 # schreibt ./talkflow-release.json
scripts/release-manifest.py v0.1.4 --out /tmp/m.json
scripts/release-manifest.py v0.1.4 --upload        # hängt es zusätzlich ans Release an
```

Es wird von drei Stellen ausgeführt:

1. `release.sh` ruft es direkt nach `gh release create` mit `--upload` auf.
2. `.github/workflows/release-manifest.yml` führt es mit `--upload` aus:
   - bei `release: published`;
   - bei `workflow_run`, wenn der Workflow `Windows` erfolgreich abschließt;
   - manuell über `Actions > Release manifest > Run workflow` mit einem `tag`.
3. Manuell mit den obigen Befehlen.

## Was in ein Release einfließt

Ein Release wird aus dem ausgecheckten Commit gebaut, und die Release Notes werden aus den seit dem vorherigen Tag gemergten PRs erzeugt. `release.sh` holt `origin/main` und verweigert die Veröffentlichung, wenn Commits fehlen (`--dry-run` überspringt diese Prüfung).

### Was ein Release für Windows auslöst

`release.sh` veröffentlicht das Release mit den beiden Mac-Dateien. Das `published`-Ereignis startet zwei Workflows:

1. `Windows` (`.github/workflows/windows.yml`) baut den x64-Installer aus dem getaggten Commit und hängt `talkflow-windows-x64-setup.exe` im Job `publish` an das Release an.
2. `Release manifest` läuft sofort und schreibt ein Manifest mit den Mac-Dateien. Nach erfolgreichem Abschluss von `Windows` aktualisiert der `workflow_run`-Trigger das Manifest um `platforms.windows.x64`.

## Der Installationszähler

Release-Builds enthalten die URL des anonymen Installationszählers ([telemetry.md](telemetry.md)); kein anderer Build enthält sie. Sie wird niemals committet.

- **macOS:** `TALKFLOW_TELEMETRY_URL=https://<site>/api/install ./release.sh 0.2.0`. Muss eine einzelne `https://`-URL sein. Das Skript schreibt sie nur in die `Info.plist` der gebauten App (`TalkflowTelemetryURL`), niemals in `Packaging/Info.plist`.
- **Windows:** Der `Windows`-Workflow übergibt das Repository-Secret `TALKFLOW_TELEMETRY_URL` ausschließlich bei veröffentlichten Releases als `-p:TalkflowTelemetryUrl`.
- Ist die Variable nicht gesetzt, wird das Release genauso gebaut und sendet nichts. Die Datenschutzerklärung muss den Zähler (mit Angabe dieser Version) beschreiben, bevor das erste Release mit der URL erscheint.

## Der Sprecher-Helper

Ab der Notizfunktion enthält die Mac-App einen zweiten Helper neben der Sprach-Engine: `Contents/Helpers/talkflow-diarize` ([notes.md](notes.md)). `release.sh` baut ihn mit `scripts/build-diarize-macos.sh` (nur `arm64`, Swift 6.2+) und signiert ihn mit dem Release-Zertifikat unter der Kennung `com.samir.talkflow.diarize`.

Auf einem Intel-Mac oder mit Swift älter als 6.2 beendet sich das Build-Skript ohne Fehler und ohne Binary, und das Release erscheint ohne den Helper: Notizen funktionieren weiterhin, aber alle anderen Stimmen heißen dann „Everyone else“. Baue Releases daher auf Apple Silicon mit Swift 6.2 oder neuer und prüfe vor dem Veröffentlichen:

```bash
ls .build/release-artifacts/talkflow.app/Contents/Helpers/   # whisper-server and talkflow-diarize
scripts/build-diarize-macos.sh --check .build/release-artifacts/talkflow.app/Contents/Helpers/talkflow-diarize
```

## Linux hinzufügen

1. `talkflow-linux-x64.AppImage` und/oder `talkflow-linux-arm64.AppImage` bauen und ans Release anhängen.
2. Das Manifest neu erzeugen (ggf. den Linux-Workflow in `workflow_run.workflows` in `release-manifest.yml` eintragen).
3. In der Linux-App `platforms.linux.<arch>.update` lesen und vor dem Ersetzen den SHA-256-Hash prüfen.

## Ein Release überprüfen

```bash
# Was die Apps sehen:
curl -sL https://github.com/saamirkhrl/talkflow/releases/latest/download/talkflow-release.json

# Lokal neu erzeugen und vergleichen (lädt nichts hoch):
scripts/release-manifest.py v0.1.4 --out /tmp/m.json && cat /tmp/m.json

# Ein einzelnes Asset manuell prüfen:
curl -sLO https://github.com/saamirkhrl/talkflow/releases/download/v0.1.4/talkflow-macos.zip
shasum -a 256 talkflow-macos.zip

# Parsing- und Versionsregeln der Mac-App:
swift build && "$(swift build --show-bin-path)/talkflowd" --streamtest   # ends in ALL PASS
```
