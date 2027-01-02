# SplashBar

**Sprache: [English](README.md) | Deutsch**

Eine kleine macOS-Menüleisten-App, um einen lokalen
[Splash](https://github.com/incoai/splash)-Inferenzserver zu steuern:
den `launchctl`-Dienst starten/stoppen/neu starten, den
Arbeitsspeicher-Beleg des Modells im Blick behalten, das tatsächlich
geladene Modell sehen, zwischen veröffentlichten Splash-Releases wechseln
und direkt zur eingebauten Chat-Seite springen.

Der Status-Punkt in der Menüleiste spricht für sich:

| Punkt | Zustand | Bedeutung |
|-------|---------|-----------|
| 🟢 grün | serving | Modell geladen, beantwortet Anfragen |
| 🔵 blau | idle | geladen, aber zum Sparen von Arbeitsspeicher entladen (lädt in ~5 s wieder) |
| 🟠 orange | loading | Server läuft, lädt das Modell |
| ⚪ grau | gestoppt | Dienst gestoppt, Speicher freigegeben |

Das Menü unten ist auf Deutsch gezeigt, weil Deutsch die
Entwicklungssprache von SplashBar ist; alle Menüs folgen der
Systemsprache und sind in sieben Sprachen lokalisiert (de, en, fr, es, ja, zh, ru).

![Das SplashBar-Menü](docs/menu.png)

## Warum es SplashBar überhaupt gibt

SplashBar ist aus der täglichen Arbeit mit dem **Hermes-Agenten** entstanden —
gebaut, um mit **Splash** als lokalem Inferenzserver ein stabiles Gespann zu
bilden. Der Grund: Hermes' eigene Backup-Funktion hat mich nicht überzeugt,
und wenn mal eine Python-venv-Umgebung zerschossen war oder der Agent in
einer LLM-Schleife festhing, war die manuelle Wiederherstellung schlicht zu
langsam. Im Notfall zählt jede Minute — SplashBar drückt die Wiederherstellung
auf Sekunden, damit aus einem Vorfall kaum Produktionsausfall wird.

Falls der Hermes-Agent mal *komplett* hinüber sein sollte: Splash läuft
weiter und der **Notfall-Chat im Browser** übernimmt — damit lässt sich
sogar der Agent mit seiner eigenen Hilfe reparieren. Zusammen ergibt das
einen soliden lokalen Agenten, der mit Qwen4-35B-A3B tägliche Aufgaben nicht
mehr dümmer erledigt als nötig. :-)

## Was sie leistet

- Ist der Sicherheitsgurt für den **Hermes-Agenten**: stündliche
  APFS-Snapshots, Wiederherstellung per Klick in Sekunden — genau das, was
  mir bei Hermes' eigener Backup-Funktion gefehlt hat (kaputte
  Python-venvs, ewige manuelle Fummelei im Notfall)
- Notfall-Doppelboden: läuft Hermes gar nicht mehr, bleibt Splash stehen
  und der Browser-Notfall-Chat hilft beim Wiederaufsetzen
- Zeigt den Zustand des Splash-Servers in der Menüleiste
  (● grün = serving, blau = idle, orange = Modell wird geladen, grau = gestoppt)
- Liest den echten Speicherbezug über `footprint(1)` — das Modell liegt in
  GPU/phys_footprint, nicht in der RSS
- Starten / Stoppen (freit RAM + VRAM) / Neu starten, ohne das Terminal zu öffnen
- **Crash-Watchdog** startet den Server bei unerwartem Absturz selbst neu
  (Backoff gegen Crash-Schleifen); zwei LaunchAgent-Modi: SplashBar verwaltet
  den Agenten (Standard) oder **„Eigener Agent — nur lesen"**, wenn du ihn
  selbst pflegst und sie nie in deine plist schreiben soll. Beenden stoppt
  auch in diesem Modus den externen Server — ein `KeepAlive`-Agent startet
  ihn sofort neu und lädt das Modell neu — deshalb fragt SplashBar vorher
  nach
- Öffnet die Chat-Oberfläche unter `http://127.0.0.1:8080` sowie das Server-Protokoll
- Lädt Modelle aus Hugging Face mit Live-Fortschritt und SHA-256-Prüfung —
  jeder Download holt das komplette Paket (das GGUF, seinen Vision-Projector
  und den DFlash2-Draft der Familie — für Qwen4 liegt der bei incoai) und
  legt es im Standard-Hub-Cache ab, wo Splash es auch offline findet.
  Der Katalog führt Qwen4-35B-A3B (1M-Kontext) mit Ordner-Split-Paketen
  inklusive — dafür leitet der Modell-Picker die `:VARIANT`-IDs auch aus
  Snapshot-Unterordnern ab. Jenseits des TSV-Spiegels listet er außerdem
  Qwen4-35B-A3B-Uncensored (AtomicChat-Edit von Qwen4) mit Root-Level-
  Split-Shards; der Picker schneidet deren Split-Suffix aus dem
  Dateinamen. Download-Sitzungen ignorieren den URL-Cache: eine abgebrochene
  Übertragung vergiftet nicht mehr die Wiederholungen.
- Wählt die Modell-ID für `splash serve --model`
- Wählt die Kontextgröße für `splash serve --max-context` (Auto = das native Fenster des Modells)
- Übergibt optional API-Schlüssel und erlaubten Host an den Server
- Zeigt die **tatsächlich laufende** Splash-Version (die Zeile aktualisiert
  sich bei jedem Menü-Öffnen und meldet einen veralteten Server nach z. B.
  `brew upgrade`) und kann zwischen dem global installierten Splash und
  veröffentlichten stabilen GitHub-Releases wechseln; Release-Versionen
  werden nach `~/.splashbar/splash-versions` heruntergeladen und nur von
  SplashBar verwendet, ohne deinen PATH anzufassen. Mit der App gebündelte
  Versionen laufen direkt aus dem App-Bundle — die Standard-Version ist immer
  verfügbar, ohne Download und ohne Netzwerk; zusätzliche Versionen (neuere
  Releases oder ältere zum Testen) lädst du bei Bedarf nach, sie liegen dann
  in `~/.splashbar/splash-versions`
- **Hält Splash automatisch aktuell:** ein täglicher Check vergleicht deine
  Version mit dem neuesten veröffentlichten Splash-Release; neuere laden im
  Hintergrund herunter (SHA-256-geprüft) und warten als Ein-Klick-Eintrag im
  Menü — der Wechsel selbst fragt immer erst nach, damit du laufende Anfragen
  beenden kannst, bevor der Server neu startet. Das Aufräumen der ersetzten
  Version ist eine Opt-in-Checkbox, nie automatisch. Über die Einstellungen
  abschaltbar
- Zeigt das aktuell geladene Modell (live, aus dem `/v1/models` des Servers)
- Zeigt die SplashBar-Version oben im Menü
- Sichert den Modell-Cache nach `~/SplashBar-Backups` und stellt ihn aus
  einem Backup wieder her — der aktuelle Cache wird dabei beiseitegeschoben
  und bei Fehlern zurückgeschoben, eine Wiederherstellung kann also nie ein
  funktionierendes Modell zerstören
- Legt in den Einstellungen fest, wo der Modell-Cache liegt (der
  Hugging-Face-Ordner, den Splash liest, übergeben als `HF_HUB_CACHE`)

Keine Abhängigkeiten, kein Installer, kein eigener Daemon — eine Handvoll
Swift-Dateien, gebaut mit dem Swift-Toolkit, das macOS mitliefert.

### Verhältnis zu Splashs eigener Menüleisten-App

Die Splash-App selbst [bekommt ein natives Menüleisten-Menü](https://github.com/incoai/splash/pull/699):
Ein offener Pull-Request ersetzt ihr fensterbasiertes Panel durch Appkits
`NSStatusItem` + `NSMenu` — das Standard-macOS-Menü, mit Drag-Auswahl und
Tastaturnavigation — und ergänzt ein Start-Element für das zuletzt gewählte
(oder einzige) Modell. SplashBar ist eine eigenständige App, die dafür nichts von der
Splash-Oberfläche braucht — sie steuert nur die `splash`-Ausführbare und öffnet
die Chat-Seite im Browser. Nutze beides, oder nur SplashBar, wenn du ein
kompaktes natives Menü mit dem vierstufigen Status-Punkt, dem echten
Speicherbezug, dem Versionswechsel und der Modell-Sicherung bevorzugst.

## Voraussetzungen

- macOS 26.4+ (entspricht der Splash-Engine)
- [Splash](https://github.com/incoai/splash) — **SplashBar bringt Splash 1.9.2
  gebündelt mit**: die gebündelte Version ist die Standard-Version und läuft
  direkt aus dem App-Bundle — weder Vor-Installation noch Download noch
  Netzwerk nötig. Alternativ zeige sie auf ein bereits installiertes und als
  launchd-Dienst `local.llm.splash` laufendes Splash, oder wähle stabile
  GitHub-Releases im Versionsmenü — SplashBar verwaltet diese Kopien in
  `~/.splashbar/splash-versions`, ohne deinen PATH anzufassen
- Jedes Release erscheint in **zwei DMG-Varianten**: `SplashBar.dmg` bündelt
  Splash 1.9.2 (empfohlen — offline sofort launchfähig) und `SplashBar-Lite.dmg`
  bringt nur die App (~1 MB, ohne gebündelte Runtime) für alle, die Splash über
  Homebrew oder einen eigenen Agenten betreiben; die Lite-App lädt Versionen
  bei Bedarf über das Versions-Menü und bietet von sich aus das neueste
  Release an, wenn kein Splash installiert ist
- Das `footprint`-Werkzeug aus Apples `dev-tools`-Paket (für die
  Speicheranzeige; ohne es funktioniert die App, zeigt nur keine Zahl)

## Bauen & starten

```sh
bash build.sh            # baut /Applications/SplashBar.app + LaunchAgent und startet sie
```

Das Build-Skript registriert zusätzlich den `local.splashbar`-LaunchAgent,
damit SplashBar beim Login automatisch startet.

### Konfiguration

Öffne **Einstellungen …** im SplashBar-Menü, um deine Splash-Installation
einzurichten. Einstellungen werden für den aktuellen macOS-Benutzer
gespeichert und gelten, ohne die App neu zu bauen. [Die vollständige
Referenz aller Einstellungen](docs/SETTINGS.de.md) erklärt, wo jeweils was
angewendet wird und wie „Speichern" auf den LaunchAgent durchwirkt.

| Einstellung | Standard |
|-------------|----------|
| Bei der Anmeldung starten | Entspricht dem Zustand auf der Platte — steuert auch den Auto-Start des Splash-Executables bei der Anmeldung |
| Splash automatisch aktualisieren | An — täglicher Check, Hintergrund-Download, Wechsel nur nach Rückfrage |
| Server-URL (Chat und API-Health-Check) | `http://127.0.0.1:8080` |
| Splash-LaunchAgent-Label | `local.llm.splash` |
| Splash-LaunchAgent-Plist | `~/Library/LaunchAgents/local.llm.splash.plist` |
| Splash-Protokoll | `~/Library/Logs/Splash/splash.log` |
| Status-Aktualisierungsintervall | 5 Sekunden |
| API-Request-Timeout | 2 Sekunden |
| Idle-Speicher-Grenze | 3 GB |
| Splash-Modell-ID | Aus dem LaunchAgent gelesen; leer, bis konfiguriert |
| Kontextgröße (--max-context) | Auto — das Argument wird weggelassen |
| API-Schlüssel | Keiner — reist als `SPLASH_API_KEY` (Splash 1.8.0+) oder `--api-key`, gespeichert im Schlüsselbund |
| Erlaubter Host (--allowed-host) | Keiner — das Argument wird weggelassen |
| Zusätzlicher Modell-Suchordner | Keiner |
| Modell-Cache-Ordner | `~/.cache/huggingface/hub` (Hugging-Face-Standard) |

Die Server-URL teilen sich der Chat-Kurzbefehl und der `/v1/models`-Health-Check.
Pfade dürfen mit `~` beginnen, um das Home-Verzeichnis zu meinen. Wähle ein
vorgeschlagenes Modell oder gib eine eigene Repository-ID wie
`mlx-community/Qwen3.8-27B-4bit` im editierbaren Modellfeld ein.
Speicherst du ein neues Modell oder eine andere Kontextgröße, wird der
konfigurierte Splash-LaunchAgent aktualisiert. Läuft der Server bereits,
fragt SplashBar: neu starten, um die Änderungen sofort anzuwenden, oder die
Änderungen speichern und beim nächsten Server-Start anwenden, ohne die
laufende Instanz zu unterbrechen. Ist der Server gestoppt, wird der
LaunchAgent vorbereitet und die nächste **Starten**-Aktion startet ihn.

Die Kontextgröße begrenzt das Fenster pro Konversation; `Auto` lässt Splash
das native Fenster des Modells beibehalten, soweit der Speicher reicht, und
wird gar nicht in den LaunchAgent geschrieben.

API-Schlüssel und erlaubter Host sind optional. Sind sie gesetzt, werden sie
in den Splash-LaunchAgent geschrieben — bei Splash **ab 1.8.0** reist der
Schlüssel als Umgebungsvariable `SPLASH_API_KEY` (für `ps` unsichtbar), bei
älteren Versionen als `--api-key`-Flag; leer wird nichts geschrieben. Der
Schlüssel selbst liegt verschlüsselt im macOS-Schlüsselbund (nicht in der
Klartext-Einstellungsdatei) und wird app-intern als HTTP-Header gesetzt —
er erscheint nie in einer Kommandozeile, wo andere Prozesse ihn per `ps`
lesen könnten.

Ein Speichern der Einstellungen überschreibt externe Pflege nicht (ab 1.4.11):
`--host`, `--allowed-host` und der Key-Träger werden nur bei echter Änderung
neu geschrieben. Ist der Key dagegen nur in der LaunchAgent-plist gepflegt und
das App-Feld leer, probe'd die App zunächst ohne Key — der Statuspunkt wird
orange, obwohl der Server läuft; einmalig Key ins App-Feld eintragen, dann
sendet der Health-Check ihn als `x-api-key`-Header mit.

Die Modell-Liste durchsucht den von Splash genutzten Hugging-Face-Cache
(`HF_HUB_CACHE`, `HF_HOME/hub` oder `~/.cache/huggingface/hub`) sowie
LM-Studios Modell-Ordner `~/.lmstudio/models`. Einen zusätzlichen Ordner kannst du
in den Einstellungen eingeben oder im Ordner-Picker mit **Durchsuchen …**
wählen; die Modell-Listen werden danach sofort neu gescannt. Der Ordner wird
neben den Standardorten durchsucht. Gefundene Modelle werden nach
Repository-ID aufgelistet. Die Auswahl ist eine Liste mit Überschrift
der installierten Splash-Version: jedes auf diesem Mac gefundene Modell
erscheint darin, und die Kompatibilitäts-Aussage steht am jeweiligen
Eintrag — ältere `*-Splash`-Pakete gelten z. B. ab Splash 1.3.1 als
inkompatibel, weitere gefundene Repositories als ungeprüft (außer sie sind
eine der eingebauten Modell-Vorschläge). Ein gefundener lokaler Ordner
garantiert nicht von allein, dass das Splash der installierten Version das
Modellformat unterstützt. Ein separates editierbares Feld akzeptiert eine
eigene Repository-ID.

Die Einstellung **Modell-Cache-Ordner** steuert, wo die Modell-Dateien
tatsächlich liegen: Sie wird als `HF_HUB_CACHE` in den Splash-LaunchAgent
geschrieben, sodass Splash seine Modelle dort herunterlädt und liest, statt
im Hugging-Face-Standardort. Ein leeres Feld nutzt den Standard. Das
Umziehen des Ordners ist ein Einmal-Schritt — bestehende Modell-Dateien
müssen vorher dorthin kopiert oder verschoben werden (oder aus einem Backup
wiederhergestellt), bevor das nächste Modell geladen wird.

**Splash-Version auswählen …** lädt die stabilen Releases aus der
offiziellen GitHub-Releases-API. Der erste Eintrag ist die auf deinem System
installierte Splash (zum Beispiel über Homebrew), abgeglichen gegen die
`splash`-Ausführbare in deinem PATH; die übrigen Einträge sind stabile
Releases, die das macOS-ARM64-Runtime-Archiv und seine SHA-256-Prüfsumme
enthalten. Kann die Releaseliste nicht geladen werden (kein Netzwerk, oder
GitHub ist down), listet SplashBar stattdessen die bereits in
`~/.splashbar/splash-versions` installierten Versionen; lokal installierte
Versionen sind mit `(installiert)` markiert. Wählst du eine Release-Version,
wird das Archiv (mit Fortschrittsbalken) heruntergeladen und nach
`~/.splashbar/splash-versions/<version>` entpackt — nvm-artig, jede Version
liegt nebeneinander für spätere Wechsel bereit. SplashBar nutzt diese lokalen
Kopien nur intern; nichts anderes auf deinem System, auch nicht dein PATH,
wird verändert. SplashBar fragt vor dem Wechsel und startet einen geladenen
Server danach neu; ein gestoppter Server bleibt gestoppt. Prüfe vor dem
Wechsel die Modell-Kompatibilität; Splash 1.3.1 lädt zum Beispiel die
älteren `*-Splash`-Pakete nicht mehr. Nach einer bestätigten
Versionsänderung zeigt SplashBar ein Fortschrittsfenster. Während des
Downloads bietet das Fenster einen **Abbrechen**-Button an; bestätigst du den
Abbruch, wird der Download abgebrochen, das angelegte
`~/.splashbar/splash-versions/<version>`-Verzeichnis gelöscht und die bisher
aktive Splash-Version bleibt ausgewählt. Schlägt der Vorgang fehl, verweist
das Fenster auf ein detailreiches Protokoll mit Kommandoausgabe und
Stacktrace der App in `~/Library/Logs/SplashBar/`.

### Hermes-Backup & Wiederherstellung

SplashBar hält einen funktionierenden Zustand von Hermes, Splash und den
Modellen auf der Platte — per APFS-Snapshot (Copy-on-Write: schnell,
kostet keinen zusätzlichen Speicherplatz) und per TAR-Archiv für den
toten-Fall.

**Automatische Snapshots (opt-in):** Standardmäßig ist die automatische
Sicherung **aus**. Über den Menüpunkt **Autosnapshots** im Untermenü
**Backup** (Häkchen = an) schaltest du sie ein; die App legt dann jede
Stunde einen lokalen Snapshot des Datenvolumens an, zusätzlich täglich
einen Anker. Gespeichert werden die letzten 24 stündlichen und 7 täglichen
Snapshots. Beim ersten Einschalten führt die App einen Selbsttest durch
(Snapshot anlegen, mounten, prüfen, löschen); schlägt er fehl, nennt der
Hinweis den konkreten Grund: verweigert macOS das Mounten, fehlt der
Festplattenvollzugriff — der Dialog erklärt die Schritte zum Neuerteilen;
sonst (z. B. in einer VM ohne echtes APFS) weist er auf die Ursache hin.
Details stehen im **Backup-Log**; ein Aus-/Wieder-Einschalten des
Schalters wiederholt den Selbsttest. Ausgeschaltet stoppt sie nur
zukünftige Snapshots — bestehende bleiben wiederherstellbar.

**Was geschützt ist:** `~/.hermes`, `~/.splashbar`,
`~/Library/Application Support/splash` und der Modell-Cache
(`~/.cache/huggingface`, standardmäßig). Zusammen das komplette Setup von
Hermes und Splash inklusive der heruntergeladenen Modelle.

**Menü:** Alle Backup-Aktionen liegen gesammelt im Untermenü **Backup**
(eigener Block mit Trennlinien im Hauptmenü, öffnet wie „Protokoll
anzeigen"):

- **Autosnapshots** — schaltet die automatische Snapshot-Sicherung ein
  oder aus (Häkchen = an; zeigt das Alter des letzten Auto-Snapshots).
  Standardmäßig aus.
- **Zuletzt bekannt gut** (letzter Eintrag im Untermenü) — stellt den
  letzten Snapshot wieder her, bei dem die Health-Checks (Gateway +
  Splash-Server) bestanden haben. Ein Klick, bestätigt, fertig: Der Restore
  läuft zweiphasig — Phase 1 kopiert aus dem gemounteten Snapshot in ein
  Staging-Verzeichnis, während das System weiterläuft (kein Race mit
  Live-Schreibern), Phase 2 stoppt die Services, schiebt den aktuellen
  Zustand in eine Quarantäne (`~/.splashbar-quarantine/restore-<zeitstempel>`,
  als Rückweg behalten — nur die jüngste bleibt erhalten) und schiebt das
  Staging per Rename ein, dann
  Start und Health-Check. Downtime: Sekunden statt Minuten.
- **Ordner oder App zurücksetzen …** — stellt einen einzelnen Ordner,
  eine App oder eine Datei aus einem Snapshot wieder her. Snapshot
  wählen, dann blätterst du im Datei-Dialog direkt durch den Snapshot —
  Time-Machine-artig siehst du, was zu diesem Zeitpunkt drin war; auch
  schon gelöschte Ordner sind noch sichtbar und wählbar. Ausgewähltes
  wird an Ort und Stelle zurückgesetzt: Der Ordner selbst wird nie
  verschoben. Der aktuelle Inhalt wird vorher in eine temporäre
  Quarantäne gesichert, dann der Snapshot-Stand darübergespielt — ein
  exakter Rollback: Auch neuere Dateien werden entfernt (sie liegen bis
  zum Lauf-Ende in der Quarantäne). Scheitert der Reset, rollt die App
  automatisch aus der Quarantäne zurück; bei Erfolg wird sie wieder
  entfernt, damit nichts übrig bleibt. Hermes und Splash laufen weiter,
  außer der Ordner gehört zu ihrem Zustand. Ausgeschlossen sind der
  Home-Ordner und alle übergeordneten Ordner (sie enthalten die
  Quarantäne — ein Reset würde in sich selbst laufen) sowie
  Systempfade und externe Volumes.
- **Snapshots …** — listet alle verfügbaren Snapshots mit Zeitangabe;
  du kannst jeden beliebigen davon wiederherstellen.
- **Jetzt sichern** — legt sofort einen Snapshot an (und setzt den
  „zuletzt bekannt gut“-Anker, wenn alles gesund ist).
- **Zustand sichern …** — TAR-Archiv des kompletten Zustands nach
  `~/SplashBar-Backups/` (für Transport oder den Fall, dass APFS selbst
  den Schaden verursacht hat). Standardmäßig ohne die ~20 GB Modelle,
  optional dazu.
- **Zustand wiederherstellen …** — Tar-Archiv über Datei-Dialog wählen und
  wiederherstellen (der Gegenpart zu „Zustand sichern …"): gleicher
  zweiphasiger Ablauf mit Quarantäne-Sicherheit wie der Snapshot-Restore.
  Der Weg für den schlimmsten Fall — neue Platte, neuer Mac, keine
  Snapshots mehr — und zum Rüberspielen einer Sicherung von einer
  externen Platte.
- **Backup-Log** — Protokoll aller Snapshot-, Restore- und Export-Aktionen
  (`~/.splashbar/backup.log`), mit „Log löschen“-Button.

**Berechtigung:** Das Mounten eines Snapshots für die Wiederherstellung
benötigt **Festplattenvollzugriff** für SplashBar (Systemeinstellungen →
Datenschutz & Sicherheit → Festplattenvollzugriff). Nach jedem App-Update
muss macOS die Berechtigung neu bestätigen — das ist kein
Sicherheitsrisiko, sondern nur ein Lesezugriff auf das eigene Datenvolumen.
Ist die Berechtigung nicht gesetzt, zeigt die Wiederherstellung einen
Dialog mit Schritt-für-Schritt-Anleitung; es gibt bewusst keinen Umweg
darum (ein launchd-Job läuft als derselbe Benutzer und stößt auf dieselbe
macOS-Kontrolle).

**Headless-CLI** (z. B. wenn die App selbst mal nicht geht):

```sh
/Applications/SplashBar.app/Contents/MacOS/SplashBar --status
/Applications/SplashBar.app/Contents/MacOS/SplashBar --self-test
/Applications/SplashBar.app/Contents/MacOS/SplashBar --snapshot
/Applications/SplashBar.app/Contents/MacOS/SplashBar --restore-dry
/Applications/SplashBar.app/Contents/MacOS/SplashBar --check-update
```

`--restore-dry` durchspielt die komplette Restore-Kette (Snapshot mounten,
alle Pfade nach Temp kopieren) ohne etwas zu ändern — ideal, um vor dem
echten Notfall zu prüfen, dass die Kette funktioniert.

Ein Time-Machine-Backup auf eine externe Platte bleibt sinnvoll als
dritte, vom Mac unabhängige Ebene — die Snapshots hier leben auf dem
Datenvolumen und helfen bei einem Plattentod nicht.

## Deinstallieren

```sh
launchctl bootout gui/$(id -u)/local.splashbar
rm ~/Library/LaunchAgents/local.splashbar.plist /Applications/SplashBar.app
```

## Mitwirken

Siehe [CONTRIBUTING.md](CONTRIBUTING.md). Bug-Reports und Feature-Wünsche
sind willkommen — öffne ein Issue, besonders wenn deine Splash-Installation
an einem anderen Port oder Label liegt.

## Lizenz

MIT — siehe [LICENSE](LICENSE).
