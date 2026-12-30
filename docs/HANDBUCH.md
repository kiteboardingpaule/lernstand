# Handbuch

Alles im Detail: bauen, Dateiformate und jede Seite der App. Zum Herunterladen und Loslegen reicht die [Startseite](../README.md).

Mac-App für den Semesterstand: pro Fach Kanäle (VL, ZÜ, TÜ, Abgabe …) als Kette abhakbarer Nodes, mit Fortschritt und Rückstand.

## Bauen

Voraussetzung: Xcode installiert und aktiv (`sudo xcode-select -s /Applications/Xcode.app`).

```bash
scripts/build.sh            # Debug-Build nach build.noindex/
scripts/build.sh --install  # Release nach /Applications
scripts/test-core.sh        # Tests der Logik (geht auch ohne Xcode)
scripts/release.sh "Was neu ist"  # neue Version bauen und auf GitHub zum Herunterladen anbieten
```

Das Xcode-Projekt wird aus `project.yml` erzeugt (`xcodegen generate`) und nicht von Hand bearbeitet.

## Aufbau

- `Packages/SemesterCore`: reine Logik ohne SwiftData: Termine erzeugen, Status/Rückstand, Themen-Erkennung (PDFKit/Vision), JSON-Format. Mit Tests.
- `App/Models`: SwiftData-Modelle (CloudKit-tauglich für späteren iPad-Sync).
- `App/Views`: SwiftUI-Oberfläche.
- `Icon/AppIcon.icon`: App-Symbol für Icon Composer (Fortschrittsring mit Doktorhut).
- Daten: `~/Library/Application Support/SemesterProgress/SemesterProgress.store`.

## Setup-Datei

Über **Ablage → Importieren** lässt sich ein Semester samt Fächern einlesen. Fehlen `nodes`, erzeugt die App die Termine aus der Regel; `done` hakt Indizes ab.

```json
{
  "format": "semester-progress",
  "version": 1,
  "semesters": [{
    "name": "WS 26/27",
    "start": "2026-10-12",
    "end": "2027-02-12",
    "breaks": [{ "start": "2026-12-24", "end": "2027-01-06" }],
    "isActive": true,
    "generalTodos": [{ "text": "Versuchsausschreibung anschauen" }],
    "subjects": [{
      "name": "Grundlagen der Turbomaschinen",
      "shortName": "Turbo",
      "ects": 5,
      "channels": [
        { "name": "VL", "kind": "regular", "done": [1], "rules": [
            { "weekdays": [1], "time": "14:15" },
            { "weekdays": [3], "intervalWeeks": 2, "startDate": "2026-10-21", "endDate": "2026-12-16", "time": "13:00" }
        ] },
        { "name": "ZÜ", "kind": "regular", "weekdays": [4], "intervalWeeks": 2, "startWeek": 2 },
        { "name": "Video", "kind": "unscheduled", "count": 12, "releasePerWeek": 1 },
        { "name": "Abgabe", "kind": "deadlines", "count": 6, "rules": [
            { "weekdays": [5], "intervalWeeks": 2, "startDate": "2026-10-30", "time": "23:59" }
        ] }
      ],
      "todos": [{ "text": "FoSa anschauen und ausdrucken" }],
      "notes": "Klausur am 12.2."
    }]
  }]
}
```

Wochentage: 1 = Montag … 7 = Sonntag. `rules` sind Regeltermine (Rhythmus, optional `startDate`/`endDate` und `time`); `weekdays`/`intervalWeeks`/`startWeek` direkt am Kanal sind die Kurzform für eine Regel. `count` weglassen = bis zum Ende der Regeln. Fristen ohne `rules` lassen sich als einzelne Daten in `deadlines` angeben. Offene Fristen erscheinen rot und zählen sofort zu „offen“ (auch die Zahl am Menüleisten-Symbol), zur Rückstand-Zahl der Übersicht aber erst nach Ablauf. `extraDates` sind Zusatztermine außerhalb der Regeln (in der App: + am Ende der Kette); sie bleiben auf ihrem Tag, auch wenn bei fester Anzahl davor noch Regeltermine frei wären. `cancelledDates` sind ausgefallene Tage, bei `shiftOnCancel` (Standard) rücken die Nummern dahinter nach. Ein von Hand nach hinten verschobener Termin (`dateOverridden`) schiebt die folgenden mit: Kein nicht verschobener Termin landet am selben Tag oder davor. Nach vorn verschoben zieht er nichts mit, und ein verschobener Termin, der ohnehin auf diesem Tag läge, gilt nicht mehr als verschoben. „Fällt aus“ an einem verschobenen Termin streicht den Tag, an dem er steht, dazu die Regeltage seit dem vorigen Termin; er rückt dann auf den nächsten Termin danach. Reichen die Termine bei fester Anzahl nicht mehr bis zum Semesterende, bleiben die letzten Nodes ohne Datum stehen, statt zu verschwinden. `releasePerWeek` gibt Kanälen ohne Termin einen Freigabe-Rhythmus: Sonntags werden so viele Nodes freigeschaltet (ab `releaseStartWeek`, mit `releaseIntervalWeeks: 2` nur jeden zweiten Sonntag). Nicht Erledigtes zählt nach `releaseGraceDays` Tagen Puffer zum Rückstand (Standard 7, `0` = schon ab Montag). `hidden: true` am Fach (in `subjects`) oder am Kanal blendet es aus: Er zählt dann nirgends mit (Fortschritt, offen, Rückstand, Übersicht, Erinnerungen); in der App über das Kanal-Menü „Ausblenden“ bzw. per Rechtsklick auf das Fach in der Seitenleiste (ausgeblendete Fächer stehen dort unter „Ausgeblendet“). Der Export (Ablage → Exportieren) schreibt dasselbe Format mit vollständigen `nodes` und dient als Backup.

Ergänzungen (`"format": "semester-progress-patch"`) ändern ein vorhandenes Semester, statt ein neues anzulegen. Neue Fächer stehen unter `courses`, im selben Format wie `subjects` im Backup (Kanäle, Nodes mit Themen, Todos, Notizen). Sie kommen ans Ende der Seitenleiste und bekommen ohne `color` eine Farbe, die noch kein Fach hat. Gibt es ein Fach mit dem Namen oder Kurznamen schon, bleibt es unverändert. Je Eintrag in `channels` werden Fach (`course`, Name oder Kurzname) und Kanal (`channel`) gesucht. Gesetzt werden `cancelledDates` (zusätzliche Ausfälle, Nummern rücken nach) und `count` (feste Anzahl, nur bei Kanälen mit Regeln), die Freigabe-Felder von oben (nur bei Kanälen ohne Termin) und `topics` (Nummern nach den Ausfällen) (`{"3": "Regression"}`, nur wo noch kein Thema steht). Dazu `exams` (`[{"course": "Thermodynamik 2", "date": "2027-03-03"}, {"name": "IT3", "date": "2027-02-10", "tentative": true}]`): neue Klausuren, schon vorhandene am selben Tag bleiben unverändert. `channels` darf fehlen. Neue Fächer werden zuerst angelegt, `channels` und `exams` derselben Datei finden sie also schon. Import wie ein Backup, rückgängig mit ⌘Z.

**Fenster am Menüleisten-Symbol**: Klausuren, Fristen, Tagesplan, Heute und Freigeschaltetes. Der **Rückstand** erscheint nur, wenn im Tagesplan nichts offen ist (nichts geplant oder alles erledigt); die Zahl am Symbol zählt ihn weiter mit. Oben lässt sich nach Fächern filtern, mehrere zusammen; „Allgemein“ steht für Todos und eigene Aufgaben ohne Fach. Diese Auswahl ist unabhängig vom Hauptfenster und gilt bis zum Beenden. Ein Klick irgendwo auf eine Zeile hakt ab. Abgehaktes bleibt durchgestrichen stehen, bis das Fenster zugeht, ein zweiter Klick nimmt es zurück. Unter dem Mauszeiger erscheinen rechts „Für heute planen“ bzw. „Aus dem Tagesplan nehmen“ und „In Lernstand zeigen“. Wer aus dem Rückstand plant, behält ihn bis zum Schließen im Blick. Ein Klick auf eine Überschrift klappt den Abschnitt zu (bleibt gemerkt), „… weitere zeigen“ klappt lange auf. Logik: `MenuBar+Logic.swift`, Ansicht: `MenuBarView.swift`.

**Tagesplan** (Seitenleiste, Kachel in der Übersicht, Fenster am Menüleisten-Symbol): Termine, Fristen, Todos oder eigene Aufgaben für heute, egal ob fällig oder nicht. Rein kommt etwas über die Vorschläge auf der Seite (Fristen, Rückstand, heute dran, freigeschaltet, das nächste Offene je Kanal ohne Termin, Todos), per Rechtsklick „Für heute planen“ an Nodes und Todos oder als eigene Aufgabe. Die Reihenfolge lässt sich per Ziehen oder Rechtsklick ändern. Geplantes trägt einen orangen Punkt. Gemessen wird erledigt von geplant, und zwar am geplanten Tag oder früher: Wird etwas erst später abgehakt, bleibt der alte Tag unerledigt. Offenes von früheren Tagen steht unter „Liegen geblieben“ und lässt sich auf heute übernehmen oder verwerfen; der alte Tag bleibt im Verlauf (7 Säulen: Höhe geplant, gefüllt erledigt). „Abgehakt“ zählt alles, was an einem Tag abgehakt wurde, geplant oder nicht. Im Backup stehen die Pläne unter `plan` je Semester (`day`, Node über `course`/`channel`/`index`, Todo über `todo`/`course`, eigene Aufgabe über `text`/`done`, dazu `closed`), der Tag des Abhakens als `doneAt` an Nodes und Todos.

**Kalender** (Seitenleiste): Monatsraster mit dem Verlauf über alle Tage. Die grüne Fläche zeigt, wie viel an einem Tag abgehakt wurde (Stufen 1, 3, 6, 10+), Punkte markieren Klausuren, offene Fristen und Vorgenommenes. Darunter Zahlen zum Monat und seit Beginn (abgehakt, an wie vielen Tagen, Quote des Vorgenommenen, bester Tag, Serie). Ein Klick auf einen Tag zeigt rechts dessen Termine aus den Kanälen (mit „Vornehmen“), das Vorgenommene (sortierbar, eigene Aufgaben, Vorschläge; auch für künftige Tage) und was an dem Tag geschafft wurde, mit Uhrzeit. Rechtsklick „Für morgen vornehmen“ gibt es an Nodes und Todos. Häkchen aus dem Einrichten zählen im Verlauf nicht (die App entfernt ihren Zeitpunkt, wenn er in derselben Sekunde wie das Anlegen des Semesters liegt; beim Import ohne `doneAt` bleibt er leer).

Umschalten auf **Woche** zeigt die Uhrzeiten: die Termine aus allen Kalendern des Macs (über „Kalender“ rechts oben auswählbar) und dazwischen das Geplante. Bedient wird sie wie der Kalender von Apple: auf freier Fläche aufziehen oder doppelklicken legt etwas an (tippen und ↩ für eine eigene Aufgabe, oder etwas Offenes anklicken), ziehen verschiebt, auch auf andere Tage, am oberen oder unteren Rand ziehen ändert die Dauer. Ein Klick wählt einen Termin nur aus, mit ⇧ oder ⌘ kommen weitere dazu; sie lassen sich zusammen ziehen, abhaken, verschieben und entfernen. Doppelklick oder ↩ öffnet einen, ⌫ entfernt die ausgewählten einzelnen Sachen, esc oder ein Klick ins Leere hebt die Auswahl auf. **Zoomen** mit zwei Fingern, mit ⌘ und Scrollen, mit ⌘+ und ⌘− (⌘0 = normal) oder den Lupen; Doppeltippen mit zwei Fingern springt heran und zurück. Das Ziehen rastet alle 15 Minuten ein, herangezoomt alle 5, angezeigt zwischen den Lupen (`GridZoom` im Kern, `WeekZoom.swift`). Aus der Leiste „Einplanen“ rechts lässt sich alles Offene auf eine Uhrzeit ziehen, oder auf den Tag oben, dann ohne feste Uhrzeit. Was schon für einen Tag ab heute vorgenommen ist, zieht dabei um, statt doppelt dazustehen, und gehört danach nicht mehr dem Aufholplan. Mit eigener Uhrzeit wird eine Sache ein eigener Termin; alles ohne steht zusammen in der **Lernzeit** des Tags (orange), die sich als Ganzes ziehen lässt. Grob ist der Standard: ein Block mit einer Liste. Im Popover des Blocks (Doppelklick) auf **Fein** gestellt, bekommt jede Sache einen Abschnitt; die Linien dazwischen (dort und direkt in der Woche) ändern die Längen in 5-Minuten-Schritten, im Popover lassen sich die Sachen auch umsortieren. Im Kalender bleibt es ein Termin, die Zeiten stehen in der Notiz. Die Einteilung zieht mit dem Block um; wird er kürzer, schrumpfen die Abschnitte im Verhältnis (`BlockPlan.swift` im Kern, `StudyBlock` in `Calendar+Logic.swift`, im Backup `minutes` am Planeintrag). Aus der Leiste auf den Block gezogen, kommt etwas an diese Stelle im Block. Ein Klick auf den Tag oben zeigt die Lernzeit, ob der Aufholplan den Tag füllt und ob er im Kalender erscheint. **Leeren** daneben nimmt alles Offene des Tags aus dem Raster: Es bleibt im Tagesplan und steht rechts unter „Aus dem Tagesplan“, von wo du es einzeln auf eine Uhrzeit ziehst. Der Tag gilt dann als von Hand eingeteilt (`manualDates`), Sachen ohne Uhrzeit füllen die Lernzeit nicht mehr von selbst; „Automatisch einteilen“ stellt das wieder um. Erledigtes bleibt stehen. Beides gibt es auch in der Tagesansicht bei „Vorgenommen“; bei Überschneidungen schlägt die App die nächste freie Zeit vor. Im Monat lassen sich Vorschläge auf einen Tag ziehen. Die eigene Uhrzeit steht im Backup als `time` am Planeintrag. Logik: `GridSlot` und `CalendarPlanner` (Kern), `place` und `moveStudyBlock` in `Calendar+Logic.swift`; `WeekViewTests` spielt die Mausbewegungen in einem unsichtbaren Fenster durch (mit `TEST_RUNNER_SNAPSHOT_FOLDER=<Ordner>` auch mit Bildern).

**Wochenbeginn:** Montag oder Sonntag, unter Einstellungen → Kalender (oder dem Zahnrad auf der Kalenderseite). Gilt für Woche, Monat und die Listen der Wochentage. Vorlesungswochen und 14-tägige Rhythmen zählen immer ab Montag.

**Offenes auswählen:** Überall, wo sich etwas Offenes vornehmen lässt (Tag im Kalender, Leiste „Einplanen“, Tagesplan), stehen oben die Fächer zum Anklicken: eins oder mehrere zeigen nur diese, „Alle“ zeigt wieder alles. Daneben die Reihenfolge: nach Dringlichkeit (in Gruppen), Älteste oder Neueste zuerst (nach Termin, ohne Datum am Ende) oder nach Fach. Der Filter gilt für alle diese Listen und bis zum Beenden der App, die Reihenfolge dauerhaft (`PlanFilter.swift`). ⌘-Klick nimmt einzelne dazu, ⇧-Klick alles dazwischen; unten erscheint dann eine Leiste, die alles zusammen vornimmt. Zusammen auf eine Uhrzeit gezogen, liegen sie nacheinander, jede so lang wie geschätzt. Unter „Vorgenommen“ geht dieselbe Auswahl zum Abhaken, Verschieben auf einen anderen Tag und Entfernen (`MultiSelection.swift` im Kern).

**Abgleich mit dem Kalender** (Zahnrad auf der Kalenderseite oder Einstellungen → Kalender, anfangs aus): schreibt die Lernzeiten in einen eigenen Kalender mit dem Namen der App, möglichst in iCloud, damit er auch auf dem iPhone steht. Jede Änderung am Plan zieht den Termin mit oder entfernt ihn; Vergangenes bleibt stehen. Eigene Termine erkennt sie an der Adresse `semesterprogress://…`, alles andere wird nur gelesen. **Umgekehrt** übernimmt der Plan, was sich in der Kalender-App (auch auf dem iPhone) an diesen Terminen ändert: Tag, Uhrzeit und Dauer; Löschen nimmt die Sache aus dem Tagesplan, der Node bleibt offen; Umbenennen gilt für eigene Aufgaben. Ein neuer Termin mit Uhrzeit in diesem Kalender wird nach etwa 20 Sekunden eine eigene Aufgabe (Serien, Einladungen und Ganztägiges nicht). Klausuren und Fristen ziehen mit auf den neuen Tag, gelöscht werden sie dort nie. Bei „Jede Sache einzeln“ bleiben die übrigen Termine des Tags liegen, wenn einer umzieht. Eigene Notizen und Erinnerungen bleiben stehen, bis die App dort etwas Neues einträgt; die Liste im Lernblock schreibt immer die App. Nicht übernommen und wieder zurückgestellt wird, was in die Vergangenheit gezogen wird; fehlt auf einmal ein großer Teil der Termine (mindestens vier und die Hälfte), trägt die App sie neu ein, statt den Plan zu leeren. ⌘Z nimmt auch Übernommenes zurück. Wer sich geändert hat, zeigt der Vergleich mit dem zuletzt eingetragenen Stand (`CalendarSnapshot`, in den Einstellungen dieses Macs); haben sich beide geändert, gilt der Kalender. Als ein Termin am Tag, jede Sache einzeln oder ganztägig, auf Wunsch mit Erinnerung, Klausuren und offenen Fristen. Ein Klick auf diese Adresse im Termin öffnet auf dem Mac die App an dem Tag (`CalendarLink.swift`; auf dem iPhone gibt es die App nicht, dort passiert nichts). Ausschalten entfernt die Termine ab heute, und den Kalender, wenn sonst nichts darin steht. Abgeglichen wird, solange die App läuft (das Menüleisten-Symbol reicht). Die Einstellungen stehen im Backup unter `calendarSync`. Logik: `CalendarPlan.swift` und `CalendarEdits.swift` (Kern, mit Tests), `Calendar+Logic.swift`, `CalendarImport.swift` (Rückweg) und `CalendarSync.swift` (EventKit). Damit die Freigabe Updates übersteht, signiert `scripts/build.sh --install` mit dem Zertifikat „Semester Progress lokal“ aus dem Anmelde-Schlüsselbund; fehlt es, wird ad hoc signiert, und macOS fragt nach jedem neuen Build erneut.

**Fokus** (Tagesplan, Übersicht, Kalender): arbeitet die Sachen eines Tags nacheinander ab, erst das Vorgenommene in eigener Reihenfolge, dann die übrigen Termine des Tags. Rückstand und alles andere bleiben ausgeblendet. ↩ hakt ab, → schiebt auf später, esc beendet.

**Widerrufen:** ⌘Z nimmt Abhaken, Anlegen, Verschieben, Entfernen und ganze Importe zurück, auch nachdem gesichert wurde. Das Undo von SwiftData ist dafür nicht brauchbar (es verliert nach dem Sichern Relationen und lässt die App abstürzen), deshalb merkt sich `UndoRecorder` einfache Werte. Entferntes wird nur markiert (`removedAt`) und erst beim nächsten Start gelöscht. Neue Eigenschaften, die sich widerrufen lassen sollen, gehören in `undoFields`. Gesichert wird eine Sekunde nach jeder Änderung.

**Aufholplan** (Seitenleiste): verteilt alles Offene auf die Tage bis zu den Klausuren, in ganzen **Paketen** und nach **Lernzeit**.
- *Pakete:* Die Vorlesung kommt am selben Tag dran wie ihre Übung und ihre Abgabe. Was zusammengehört, erkennt die App daran, was du am selben Tag abhakst, sonst an den Terminen derselben Woche, sonst an der Nummer. Beginnt die Übung zwei Wochen später, gehört also ZÜ 1 zu VL 3. Geteilt wird ein Paket nur, wenn der Tag sonst zu einem guten Teil leer bliebe.
- *Dauer:* Gerechnet wird in Minuten statt in Stückzahlen. Anfangs gelten 75 Minuten für Vorlesungen, Videos und Kapitel und 45 für alles andere, danach zählt, wie lang du die Sachen selbst einteilst (im Kalender oder in der Woche). Die Schätzung steht im aufgeklappten Fach und ist auch die Länge im Kalender. Eigene Vorschläge des Plans zählen dabei nicht mit.
- *Auswahl:* Das nächste Paket bekommt das Fach mit dem höchsten Produkt aus Bedarf (offene Arbeit geteilt durch die freie Lernzeit bis zu seinem Ziel) und Abstand (Tage, seit es zuletzt dran war, höchstens 8). So wechseln sich die Fächer ab, meist zwei am Tag. Nähme ein Paket einem früheren Ziel die nötige Zeit, geht das frühere Ziel vor. Dabei gilt knapp die Hälfte der kommenden Lernzeit als unsicher, denn Tage fallen aus.
- *Fristen:* Eine Abgabe zieht ihr ganzes Paket und alles davor nach vorn, fertig spätestens am Tag vorher.
- *Neu verteilen:* einmal am Tag, was liegen blieb. Was schon auf einem Tag liegt, bleibt dort, wenn nichts dagegen spricht; selbst Geplantes bleibt immer.

Einstellbar sind Lerntage und Lernzeit je Wochentag, Tage zum Wiederholen vor jeder Klausur (geplant wird mit 5 weiteren Tagen Reserve, wo es geht) und freie Zeiten; einzelne Tage in der Wochenansicht des Kalenders. Reicht die Lernzeit nicht, nennt die App, um wie viel jeder Lerntag länger sein müsste. Bis Version 32 galt eine Menge an Sachen je Tag; sie wird einmalig in Lernzeit umgerechnet, wo noch keine eigene eingestellt war. „Aufholplan eintragen“ legt Einträge im Tagesplan an (kleine Zielflagge), „Herausnehmen“ entfernt nur die automatischen Einträge. **Weglassen** (dort oder per Rechtsklick auf einen Node) nimmt eine Sache bewusst aus Fortschritt, Rückstand und Plan; „Doch machen“ holt sie zurück. Logik: `CatchUp.swift` und `StudyHabits.swift` (Kern, mit Tests), `CatchUp+Logic.swift`.

**Automatische Sicherung:** einmal am Tag als JSON nach `~/Library/Application Support/SemesterProgress/Automatische Sicherungen`, die letzten 14 Tage bleiben. Zurück geht es unter Einstellungen → Sicherung; direkt davor legt die App den aktuellen Stand als „Vor dem Wiederherstellen …“ dazu. Die Dateien lassen sich auch normal importieren.

**Name:** Bis Version 34 hieß die App „Semester Progress“. Kennung (`local.paul.SemesterProgress`), Datenordner, Adressen (`semesterprogress://`), Dateiformat und Zertifikat heißen weiter so, denn daran hängen Daten, Einstellungen und die Kalender-Freigabe. Ein Kalender mit dem alten Namen wird beim nächsten Abgleich umbenannt.

**Installieren und Aktualisieren:** Es soll genau eine Kopie geben, `/Applications/Lernstand.app`. Wird eine andere geöffnet (z. B. aus „Downloads“), ersetzt sie die installierte, wenn sie neuer ist, sonst öffnet sie die installierte; die alte landet im Papierkorb. Kopien aus dem Bau-Ordner ersetzen nie etwas (`Installation.swift`). Einmal am Tag fragt die App GitHub nach dem neuesten Release (`Updater.swift`, abschaltbar in den Einstellungen, von Hand über das App-Menü). Ein Klick lädt `Lernstand.zip`, prüft Kennung, Version und ob die Signatur vom selben Zertifikat stammt, ersetzt die App und startet neu. Selbst gebaute Kopien ohne dieses Zertifikat lassen sich deshalb so nicht aktualisieren.

**Versionen:** Muster 1.2.3 seit 1.0.0 (davor einfache Nummern bis 37). Die erste Zahl steigt bei einem großen Umbau, die zweite bei neuen Funktionen, die dritte bei Fehlerbehebungen; dahinter geht es wieder bei 0 los. In `project.yml` steht die Version zweimal: `MARKETING_VERSION: "1.2.3"` und als Zahl `CURRENT_PROJECT_VERSION: "10203"` (zweite und dritte Stelle höchstens 99). An der Zahl erkennen Installationen, was neuer ist, auch die alten. Auf GitHub heißt eine Veröffentlichung `v1.2.3`; nur die erste nach dem neuen Muster trägt dort noch `v38`, weil Version 35 und 36 nur einfache Nummern als neuer erkennen. `release.sh` regelt das von selbst.

**Beta:** `scripts/beta.sh` installiert „Lernstand Beta“ mit eigener Kennung und eigenen Daten (`~/Library/Application Support/SemesterProgress-Beta`), beim ersten Mal eine Kopie der echten. `--frische-daten` kopiert neu und hebt die alten Beta-Daten daneben auf.

**Ausprobieren ohne Risiko:** `scripts/probe.sh <Ordner>` startet „Semester Probe“, eine Kopie der App mit eigener Kennung und einer Kopie der echten Daten.

**Todos** (Seitenleiste und Kachel in der Übersicht, früher „Allgemein“): alle Todos auf einen Blick, erst die allgemeinen, dann die der Fächer in der Reihenfolge der Seitenleiste. Ausgeblendete Fächer fehlen, Erledigtes steht gesammelt darunter, ein Klick auf den Namen öffnet das Fach. Neues landet hier unter „Allgemein“, für ein Fach legt man es auf dessen Seite an. Daneben stehen die allgemeinen Notizen, als Markdown und direkt bearbeitbar.

Klausuren und Fristen stehen überall ganz oben: als Kacheln in der Übersicht, als eigene Seiten in der Seitenleiste, im Fenster am Menüleisten-Symbol und auf der Fachseite (Fristen-Kanäle vor den anderen). Im Backup stehen Klausuren unter `exams` je Semester.

Notizen (Fach und Allgemein) werden als Markdown angezeigt: Überschriften (`#`), **fett**, *kursiv*, `Code`, Listen, Aufgaben (`- [ ]`, direkt abhakbar), Zitate (`>`), Trennlinien und Links (auch nackte URLs). „Bearbeiten“ oder Doppelklick öffnet den Text.
