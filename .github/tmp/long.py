# Temporary: the longest texts a card can hold, for the snapshots of this pull request.
import json, sys
s = json.load(open(sys.argv[1]))
s["question"] = "Soll die Migration jetzt auf Staging laufen, obwohl der nächtliche Import noch nicht beendet ist, oder warten wir bis morgen früh und prüfen vorher die Laufzeit?"
s["state"] = "Die Tests laufen, die Migration ist vorbereitet, und der Import braucht nach der letzten Messung noch ungefähr zwei Stunden, danach sind alle Tabellen wieder frei für Änderungen."
s["recommendation"] = "Erst auf Staging starten und die Laufzeit messen, dann mit dem Ergebnis über den Termin für die Produktion entscheiden, damit der Import nicht gestört wird und niemand warten muss."
s["actions"] = [dict(label="Staging starten", text="Ja, starte die Migration auf Staging und miss die Laufzeit.", prod=False), dict(label="Bis morgen warten", text="Warte bis morgen früh und prüfe vorher die Laufzeit.", prod=False)]
json.dump(s, open(sys.argv[1], "w"))
