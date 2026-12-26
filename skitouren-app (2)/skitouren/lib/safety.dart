import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import 'services.dart';
import 'tours.dart';

// ---------------------------------------------------------------- Lawinen-Ampel

enum Ampel { gruen, gelb, rot, grau }

const ampelColor = {Ampel.gruen: Color(0xFF2E9E44), Ampel.gelb: Color(0xFFF2B300), Ampel.rot: Color(0xFFD52B1E), Ampel.grau: Color(0xFF8A8A8A)};
const ampelTitle = {Ampel.gruen: 'Günstig', Ampel.gelb: 'Vorsicht', Ampel.rot: 'Kritisch', Ampel.grau: 'Keine Daten'};

class AmpelResult {
  final Ampel ampel;
  final List<String> reasons;
  AmpelResult(this.ampel, this.reasons);
}

/// Hangrichtungen einer Tour, z.B. "N, SO" -> {N, SO}
/// Wenn keine gültige Hangrichtung bekannt ist, gelten vorsichtshalber alle.
Set<String> tourAspects(Tour t) {
  const all = {'N', 'NO', 'O', 'SO', 'S', 'SW', 'W', 'NW'};
  final s = t.exposition.split(',').map((e) => e.trim()).where(all.contains).toSet();
  return s.isEmpty ? all : s;
}

/// Einfache, vorsichtige Faustregel. Sie ersetzt NICHT das Lesen des Bulletins
/// und die Beurteilung vor Ort.
AmpelResult rateTour(Tour t, Avalanche? a, Weather? w) {
  if (a == null || a.level == 0) {
    return AmpelResult(Ampel.grau, ['Kein Lawinenbulletin geladen. Ohne Bulletin nicht starten.']);
  }
  var amp = Ampel.gruen;
  final why = <String>[];
  void up(Ampel x) {
    if (x.index > amp.index) amp = x;
  }

  // Wenn das Bulletin keine Hangrichtungen nennt, gelten alle.
  final hit = a.aspects.isEmpty ? tourAspects(t) : tourAspects(t).intersection(a.aspects.toSet());
  final hits = hit.isNotEmpty;

  switch (a.level) {
    case >= 4:
      up(Ampel.rot);
      why.add('Gefahrenstufe ${a.level} (${a.name}): Skitouren nur für sehr erfahrene Leute, meist verzichten.');
    case 3:
      if (hits) {
        up(Ampel.rot);
        why.add('Stufe 3 (erheblich) und die kritischen Hänge (${hit.join(', ')}) liegen auf deiner Tour.');
      } else {
        up(Ampel.gelb);
        why.add('Stufe 3 (erheblich). Deine Hangrichtungen sind laut Bulletin nicht die kritischsten.');
      }
    case 2:
      if (hits) {
        up(Ampel.gelb);
        why.add('Stufe 2 (mässig), kritische Hänge (${hit.join(', ')}) auf deiner Tour.');
      } else {
        why.add('Stufe 2 (mässig), deine Hangrichtungen sind nicht speziell genannt.');
      }
    default:
      why.add('Stufe 1 (gering).');
  }
  for (final p in a.problems) {
    final on = p.aspects.isEmpty || tourAspects(t).intersection(p.aspects.toSet()).isNotEmpty;
    if (p.type == 'persistent_weak_layers' && on && a.level >= 2) {
      up(Ampel.gelb);
      why.add('Altschneeproblem auf deinen Hangrichtungen: schwer zu erkennen, Fernauslösungen möglich.');
    }
  }
  if (t.level == Level.schwer && a.level >= 2) {
    up(Ampel.gelb);
    why.add('Schwere Tour mit steilen Passagen.');
  }
  if (w != null) {
    final ns = (w.snowToday ?? 0) + (w.snowYesterday ?? 0);
    if (ns >= 20) {
      up(Ampel.gelb);
      why.add('${ns.round()} cm Neuschnee in 2 Tagen: frische Triebschnee- und Neuschneeprobleme möglich.');
    }
    if ((w.gusts ?? 0) >= 60) {
      up(Ampel.gelb);
      why.add('Starke Böen (${w.gusts!.round()} km/h): Triebschnee und Kälte.');
    }
  }
  return AmpelResult(amp, why);
}

// ---------------------------------------------------------------- Koordinaten

/// WGS84 -> Schweizer Landeskoordinaten LV95 (Näherungsformel von swisstopo, ca. 1 m genau).
(int, int) toLv95(double lat, double lon) {
  final p = (lat * 3600 - 169028.66) / 10000;
  final l = (lon * 3600 - 26782.5) / 10000;
  final e = 2600072.37 + 211455.93 * l - 10938.51 * l * p - 0.36 * l * p * p - 44.54 * l * l * l;
  final n = 1200147.07 + 308807.95 * p + 3745.25 * l * l + 76.63 * p * p - 194.56 * l * l * p + 119.79 * p * p * p;
  return (e.round(), n.round());
}

String fmtLv95(double lat, double lon) {
  final (e, n) = toLv95(lat, lon);
  String g(int v) => v.toString().replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => "${m[1]}'");
  return '${g(e)} / ${g(n)}';
}

// ---------------------------------------------------------------- Tourenbuch

class LogEntry {
  final String tourId;
  final DateTime summitAt;
  final int minutes; // Aufstiegszeit laut Navigation
  LogEntry(this.tourId, this.summitAt, this.minutes);
  Map<String, dynamic> toJson() => {'t': tourId, 'at': summitAt.toIso8601String(), 'm': minutes};
  static LogEntry? fromJson(dynamic j) {
    if (j is! Map) return null;
    final at = DateTime.tryParse('${j['at']}');
    if (at == null) return null;
    return LogEntry('${j['t']}', at, (j['m'] as num?)?.toInt() ?? 0);
  }

  Tour? get tour => tours.where((t) => t.id == tourId).firstOrNull;
}

String encodeLog(List<LogEntry> l) => jsonEncode(l.map((e) => e.toJson()).toList());
List<LogEntry> decodeLog(String? s) {
  if (s == null || s.isEmpty) return [];
  try {
    return (jsonDecode(s) as List).map(LogEntry.fromJson).whereType<LogEntry>().toList();
  } catch (_) {
    return [];
  }
}

// ---------------------------------------------------------------- Abzeichen

class Achievement {
  final String id, title, text;
  final IconData icon;
  final bool Function(List<LogEntry>) done;
  const Achievement(this.id, this.title, this.text, this.icon, this.done);
}

bool _sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

int _distinct(List<LogEntry> l) => l.map((e) => e.tourId).toSet().length;

final achievements = <Achievement>[
  Achievement('erster', 'Erster Gipfel', 'Einen Gipfel erreicht', Icons.flag, (l) => l.isNotEmpty),
  Achievement('fuenf', '5 Gipfel', '5 verschiedene Gipfel', Icons.filter_5, (l) => _distinct(l) >= 5),
  Achievement('zehn', '10 Gipfel', '10 verschiedene Gipfel', Icons.military_tech, (l) => _distinct(l) >= 10),
  Achievement('tausend', '1000 Hm', '1000 Höhenmeter an einem Tag', Icons.trending_up, (l) {
    for (final e in l) {
      final sum = l.where((x) => _sameDay(x.summitAt, e.summitAt)).fold<int>(0, (s, x) => s + (x.tour?.ascent ?? 0));
      if (sum >= 1000) return true;
    }
    return false;
  }),
  Achievement('schwer', 'Steil!', 'Eine schwere Tour geschafft', Icons.terrain, (l) => l.any((e) => e.tour?.level == Level.schwer)),
  Achievement('frueh', 'Früher Vogel', 'Gipfel vor 10 Uhr', Icons.wb_twilight, (l) => l.any((e) => e.summitAt.hour < 10)),
  Achievement('treue', 'Stammgast', 'Gleiche Tour 3-mal', Icons.favorite, (l) {
    final c = <String, int>{};
    for (final e in l) {
      c[e.tourId] = (c[e.tourId] ?? 0) + 1;
    }
    return c.values.any((v) => v >= 3);
  }),
  Achievement('alle', 'Gipfelkönig', 'Alle Gipfel der App', Icons.workspace_premium, (l) => _distinct(l) >= tours.where((t) => t.summitPos != null).length),
];
