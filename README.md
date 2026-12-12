# HintergrundBildWechsler

Ein kleines Windows-Programm, das die Hintergrundbilder aus dem Ordner
`Hintergrundbilder` in einem frei einstellbaren Zeitintervall automatisch als
Windows-Hintergrundbild setzt. Es läuft im Hintergrund und ist über ein
Tray-Symbol in der Taskleiste erreichbar.

Geschrieben in Windows PowerShell mit WinForms – es muss nichts installiert
werden, Windows 10 und Windows 11 bringen alles Nötige mit.

## Schnellstart

1. Den kompletten Ordner auf den Windows-PC kopieren.
2. `HintergrundBildWechsler.vbs` doppelklicken. Das Programm startet ohne
   sichtbares Konsolenfenster.
3. Das Tray-Symbol erscheint bei den ausgeblendeten Symbolen der Taskleiste.
   **Doppelklick** darauf öffnet die Einstellungen.
4. Bilder (JPG, PNG oder BMP) in den Ordner `Hintergrundbilder` legen.
   Der Ordner wird beim ersten Start automatisch neben dem Skript angelegt.
5. Intervall einstellen, **Speichern** – fertig.

Beim ersten Start wird sofort ein Bild gesetzt, danach in dem gewählten
Intervall.

## Einstellungen

| Einstellung | Bedeutung |
| --- | --- |
| **Bildordner** | Ordner mit den Hintergrundbildern. Über *Durchsuchen…* auswählbar. |
| **Wechselintervall** | Zeit zwischen zwei Wechseln, in Minuten (1–1440). |
| **Darstellung** | Wie das Bild auf den Bildschirm passt: Füllen, Anpassen, Strecken, Zentriert, Kacheln oder über alle Monitore. |
| **Zufällige Reihenfolge** | Ist die Option aus, werden die Bilder alphabetisch der Reihe nach angezeigt. Ist sie an, kommt jedes Bild in zufälliger Reihenfolge genau einmal pro Durchlauf; erst danach beginnt ein neuer Durchlauf. Das zuletzt gezeigte Bild wird am Anfang eines Durchlaufs nicht direkt wiederholt. Neue Bilder werden noch in den laufenden Durchlauf aufgenommen, gelöschte Dateien übersprungen. |
| **Unterordner einbeziehen** | Durchsucht auch Unterordner des Bildordners. |
| **Sperrbildschirm ebenfalls ändern (Modus Bild)** | Setzt beim Wechsel zusätzlich den Sperrbildschirm des angemeldeten Benutzers. Dafür wird der Sperrbildschirm auf den Modus *Bild* gestellt; Windows Spotlight und die Sperrbildschirm-Diashow werden für diesen Benutzer deaktiviert. Benötigt keine Adminrechte und gilt nur für das aktuelle Benutzerkonto. |
| **Benachrichtigung** | Zeigt beim Wechsel einen kurzen Hinweis am Tray-Symbol. Standardmäßig aus. |
| **Automatisch mit Windows starten** | Legt eine Verknüpfung im Windows-Autostartordner an. |

Die Einstellungen werden in `config.json` neben dem Skript gespeichert.

## Tray-Menü

Rechtsklick auf das Symbol (oder Doppelklick für die Einstellungen):

- **Einstellungen…** – Einstellungsfenster öffnen
- **Nächstes Bild** – sofort zum nächsten Bild wechseln
- **Bildordner öffnen** – den Bilderordner im Explorer öffnen
- **Beenden** – Programm beenden (der Autostart bleibt bestehen)

## Autostart

Die Option *Automatisch mit Windows starten* erstellt eine Verknüpfung
`HintergrundBildWechsler.lnk` im Ordner
`%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup`.
Zum Entfernen einfach die Option im Programm abwählen. Alternativ kann die
Verknüpfung über `shell:startup` gelöscht werden.

## Dateien

| Datei | Zweck |
| --- | --- |
| `HintergrundBildWechsler.ps1` | Das eigentliche Programm. |
| `HintergrundBildWechsler.vbs` | Startet das Programm ohne Konsolenfenster (empfohlen). |
| `HintergrundBildWechsler.cmd` | Alternativer Start; das Konsolenfenster blitzt kurz auf. |
| `Diagnose.cmd` | Startet das Programm mit sichtbarem Fenster – hilfreich bei Problemen. |
| `config.json` | Wird automatisch erzeugt und enthält die Einstellungen. |
| `wechsler.log` | Wird automatisch erzeugt; enthält Start, Wechsel und Fehler. |
| `Hintergrundbilder\` | Wird beim ersten Start angelegt und enthält die Bilder. |

## Hinweise

- Unterstützte Bildformate: `.jpg`, `.jpeg`, `.png`, `.bmp`.
- Der Programmordner muss beschreibbar sein, weil dort `config.json`,
  `wechsler.log` und der Bilderordner angelegt werden. Nicht in
  `C:\Program Files` kopieren, sondern z. B. nach Dokumente oder auf den
  Desktop.
- Administratorrechte sind nicht nötig; alle Änderungen betreffen nur das
  Benutzerprofil.
- Falls ein Virenscanner das ausgeblendete PowerShell-Fenster beanstandet,
  hilft es, den Programmordner als Ausnahme hinzuzufügen.
- Beim Start mit leerem Bilderordner erscheint ein kurzer Hinweis am
  Tray-Symbol.
- Das Programm ändert standardmäßig nur das **Desktop-Hintergrundbild**. Mit
  der Option *Sperrbildschirm ebenfalls ändern* wird zusätzlich der
  Sperrbildschirm des angemeldeten Benutzers gesetzt. Die Änderung ist erst
  beim nächsten Sperren sichtbar; auf verwalteten Geräten können Richtlinien
  sie überschreiben. Für den Sperrbildschirm sind JPG und PNG am
  zuverlässigsten. Beim Deaktivieren bleibt das zuletzt gesetzte
  Sperrbildschirmbild stehen.
- Damit ein eigenes Bild angezeigt wird, schaltet die Option den
  Sperrbildschirm auf *Bild* um. Eine zuvor eingestellte Windows-Show
  (Spotlight) oder Diashow wird dabei für das aktuelle Benutzerkonto
  deaktiviert. Im `wechsler.log` steht, wenn diese Umstellung erfolgt ist.
- Wird im Log eine `Sperrbildschirm-Richtlinie` genannt, ist der
  Sperrbildschirm geräteweit vorgegeben. Das Log nennt die genaue Quelle
  (meist `PersonalizationCSP` oder die Richtlinie `LockScreenImage`). Eine
  solche Vorgabe lässt sich ohne Administratorrechte nicht überschreiben;
  das Entfernen der Richtlinie ist einmalig mit Adminrechten möglich. Das
  Programm selbst benötigt weiterhin keine Adminrechte.
- Auf Geräten mit einer solchen Vorgabe zeigt das Einstellungsfenster die
  Option als *durch Richtlinie gesperrt* an und führt sie nicht aus. Das
  Desktop-Hintergrundbild wird weiterhin normal gewechselt. Bei zentral
  verwalteten Geräten (z. B. per SCCM) kann die Vorgabe nur die IT ändern.
- Die Sperrbildschirm-Funktion benötigt die 64-Bit-PowerShell. Die
  Startdateien wählen automatisch die native PowerShell-Version. Wird das
  Skript dennoch in einer 32-Bit-PowerShell gestartet, startet es sich
  einmalig in der 64-Bit-Version neu. Schlägt das Setzen des Sperrbildschirms
  fehl, bleibt der Desktop-Wechsel davon unberührt; Details stehen in
  `wechsler.log`.
- Es darf nur eine Instanz gleichzeitig laufen. Ein zweiter Start wird
  stillschweigend beendet; die Einstellungen erreicht man über das Tray-Symbol.
- Bei sehr großen Bildordnern wird nur beim Wechsel neu eingelesen, nicht
  dauerhaft überwacht. Neue Bilder werden also beim nächsten Intervall
  berücksichtigt.
- Die Darstellung *Über alle Monitore* funktioniert am besten, wenn die Bilder
  dieselbe Seitenverhältnis-Aufteilung wie die Monitoranordnung haben.
- Falls das Skript durch eine Sicherheitsrichtlinie blockiert wird: Die
  Startdateien rufen PowerShell bereits mit `-ExecutionPolicy Bypass` auf.
  Details stehen in `wechsler.log`, die Diagnose über `Diagnose.cmd` zeigt
  Fehlermeldungen sichtbar an.

## Deinstallation

1. Im Tray-Menü **Beenden** wählen.
2. Falls aktiv, vorher den Autostart im Einstellungsfenster abwählen.
3. Den Programmordner löschen.

## Probleme

- **Es passiert nichts:** `Diagnose.cmd` starten. Das Fenster bleibt offen und
  zeigt Fehlermeldungen an. Details stehen außerdem in `wechsler.log`.
- **Windows blockiert die Dateien nach dem Download:** Die ZIP-Datei vor dem
  Entpacken entsperren (Rechtsklick → *Eigenschaften* → *Zulassen*) oder die
  entpackten Dateien im Explorer entsperren.
- **Keine Bilder gefunden:** Prüfen, ob im eingestellten Ordner Dateien mit
  `.jpg`, `.jpeg`, `.png` oder `.bmp` liegen und ob die Endung stimmt.
- **Falsche Darstellung:** Im Einstellungsfenster eine andere Darstellung
  wählen, z. B. *Füllen* oder *Anpassen*.

## Entwicklung

Getestet werden kann das Programm nur unter Windows. Die PowerShell-Datei ist
bewusst mit Windows PowerShell 5.1 kompatibel (keine Module nötig). Nach
Änderungen an `HintergrundBildWechsler.ps1` genügt ein Neustart über
`HintergrundBildWechsler.vbs`.
