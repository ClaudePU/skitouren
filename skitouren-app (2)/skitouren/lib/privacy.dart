import 'package:material_ui/material_ui.dart';

/// HIER Namen und E-Mail der verantwortlichen Person eintragen (Pflicht für den Play Store).
const privacyContact = '[Vorname Nachname], [E-Mail-Adresse]';
const privacyDate = '25. Dezember 2026';

/// Datenschutzerklärung. Gleicher Inhalt wie DATENSCHUTZ.md im Repo.
const privacySections = <(String, String)>[
  (
    'Kurz gesagt',
    'Die App hat kein Benutzerkonto, keine Werbung und keine Statistik-Dienste. Wir (die Entwickler) haben keinen eigenen Server und bekommen keine Daten von dir. '
        'Alles, was du in der App speicherst, bleibt auf deinem Handy.',
  ),
  (
    'Standort (GPS)',
    'Die App braucht deinen Standort nur, wenn sie offen ist (keine Ortung im Hintergrund). Er wird verwendet, um:\n'
        '• Touren in deinem Umkreis zu finden,\n'
        '• das Lawinenbulletin und das Wetter für deinen Ort zu zeigen,\n'
        '• dich während der Navigation auf der Karte zu zeigen und zu warnen, wenn du vom Weg abkommst,\n'
        '• auf der Notfall-Seite deine Koordinaten anzuzeigen.\n'
        'Du kannst den Zugriff jederzeit in den Android-Einstellungen entziehen. Die App funktioniert dann mit einem gewählten Ort weiter, ohne Navigation.',
  ),
  (
    'Welche Daten an wen gehen',
    '• Wetter: Die Koordinaten deines Standorts oder der Tour gehen an Open-Meteo (open-meteo.com), damit das Wetter für diesen Ort berechnet werden kann.\n'
        '• Lawinenbulletin: Die App lädt das ganze Bulletin vom SLF (slf.ch). Dein Standort wird dabei nicht übermittelt, der Vergleich passiert auf dem Handy.\n'
        '• Karten: Die Kartenbilder kommen von swisstopo (geo.admin.ch). Dabei sieht swisstopo, welchen Kartenausschnitt du lädst.\n'
        '• Bei allen diesen Diensten wird technisch bedingt deine IP-Adresse übermittelt. Sie bearbeiten die Daten nach ihren eigenen Datenschutzbestimmungen.\n'
        '• Notfall-SMS: Deine Koordinaten und die Namen deiner Gruppe gehen nur dann an deinen Notfallkontakt, wenn du die SMS selbst absendest. Die SMS läuft über deine normale SMS-App.\n'
        '• Telefon: Die Anrufe an Rega 1414 und 112 laufen über deine Telefon-App.',
  ),
  (
    'Was auf deinem Handy gespeichert wird',
    'Einstellungen (Design, Umkreis, Ort), gemerkte Touren, Tourenbuch und Abzeichen, aufgezeichnete Wege, geladene Routen, Gruppennamen, Notfallnummer, Offline-Karten und das zuletzt geladene Lawinenbulletin. '
        'Diese Daten verlassen dein Handy nicht. Du kannst sie im Profil mit «Alle Daten löschen» oder durch Deinstallieren der App löschen.',
  ),
  (
    'Deine Rechte',
    'Nach dem Schweizer Datenschutzgesetz (DSG) hast du das Recht auf Auskunft, Berichtigung und Löschung. Da wir keine Daten von dir haben, kannst du alles direkt in der App löschen. Bei Fragen melde dich bei der unten genannten Kontaktperson.',
  ),
  (
    'Verantwortlich und Kontakt',
    privacyContact,
  ),
];

class PrivacyPage extends StatelessWidget {
  const PrivacyPage({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Datenschutz')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          for (final (t, b) in privacySections) ...[
            Text(t, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
            const SizedBox(height: 4),
            Text(b),
            const SizedBox(height: 16),
          ],
          Text('Stand: $privacyDate', style: Theme.of(context).textTheme.bodySmall),
        ]),
      );
}
