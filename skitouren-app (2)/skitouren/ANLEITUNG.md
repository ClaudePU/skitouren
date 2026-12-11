# Skitouren App: so bringst du sie auf dein Handy

Die App ist mit Flutter geschrieben und läuft auf Android und iPhone.

## Was die App kann
- Echtes GPS: Touren im Umkreis (Regler 2 bis 30 km) um deinen Standort, nach Entfernung sortiert
- Echtes Lawinenbulletin vom SLF für deinen Ort und für jede Tour (Stufe, Höhen, Expositionen)
- Echtes Wetter aus den MeteoSchweiz-Modellen: Temperatur, Wind, Böen, Neuschnee, Nullgradgrenze
- Alles wird alle 10 Minuten neu geladen, mit Uhrzeit und Quelle
- swisstopo-Karte oder Luftbild, mit den offiziellen Skirouten (rot) und Hangneigung ab 30°
- Navigation mit deinem GPS-Punkt, Richtung und Distanz zum Gipfel
- Glückwunsch und Abzeichen, wenn du weniger als 80 m vom Gipfel entfernt bist
- 12 Touren aus dem SAC-Tourenportal, Hell- und Dunkel-Design, Notruf Rega 1414

## Einmal einrichten (Computer, ca. 1 Stunde)
1. Flutter installieren: https://docs.flutter.dev/get-started/install
2. Für Android: Android Studio installieren. Für iPhone: einen Mac mit Xcode.
3. Ordner entpacken, im Terminal hineinwechseln und ausführen:
   flutter pub get
4. Handy per USB anschliessen (Android: Entwickleroptionen und USB-Debugging einschalten).
5. Starten:
   flutter run
   Oder eine Android-Datei bauen:
   flutter build apk --release
   Die Datei liegt dann in build/app/outputs/flutter-apk/app-release.apk

## Wichtig
- Die App ersetzt nie das eigene Lesen des Lawinenbulletins und die Beurteilung vor Ort.
- Abseits vom Weg erkennt die App noch nicht automatisch, weil die Skirouten nur als Kartenbild vorliegen. Folge der roten Linie.
- Wetterdaten kommen über Open-Meteo, gratis für nicht-kommerzielle Nutzung. Für eine Veröffentlichung im App Store: MeteoSchweiz-Daten direkt nutzen und beim SAC um Erlaubnis für die Tourdaten fragen.
- Quellen in der App nennen: SLF (CC BY 4.0), MeteoSchweiz, swisstopo, SAC.
