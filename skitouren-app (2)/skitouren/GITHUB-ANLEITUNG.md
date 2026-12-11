# App mit GitHub bauen lassen (ohne Kabel, ohne Flutter auf dem Computer)

GitHub baut die Android-App automatisch, sobald der Code hochgeladen ist.

1. Auf github.com anmelden (Gratis-Konto).
2. Oben rechts "+" > "New repository". Name: skitouren. "Public" wählen. "Create repository".
3. Auf der neuen Seite auf "uploading an existing file" klicken.
4. Den ganzen INHALT des Ordners "skitouren" (also lib, android, ios, web, .github, pubspec.yaml, ...) ins Fenster ziehen.
   Wichtig: Der Ordner ".github" muss mit dabei sein.
5. Unten auf "Commit changes" klicken.
6. Oben auf "Actions" klicken. Der Bau "Android-App bauen" startet von selbst und dauert ca. 5 bis 10 Minuten.
7. Wenn ein grüner Haken erscheint: auf den Lauf klicken, ganz unten bei "Artifacts" auf "skitouren-android-app" klicken.
   Es wird eine ZIP-Datei mit app-release.apk heruntergeladen.
8. Die APK aufs Handy schicken (Mail, Drive, WhatsApp), öffnen, "Installation aus unbekannten Quellen" erlauben, installieren.

Tipp: Am einfachsten machst du Schritt 7 direkt im Handy-Browser, dann ist die Datei gleich auf dem Handy.
Fehler beim Bau (rotes X)? Auf den Lauf klicken, den roten Schritt öffnen und einen Screenshot an Claude schicken.
