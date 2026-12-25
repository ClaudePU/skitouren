import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:latlong2/latlong.dart';
import 'package:path_provider/path_provider.dart';

/// Eine aufgezeichnete Tour (GPS-Spur).
class Track {
  final String tourId;
  final DateTime start;
  final DateTime end;
  final List<LatLng> pts;
  final List<double> alts;
  Track(this.tourId, this.start, this.end, this.pts, this.alts);

  double get km => routeLength(pts) / 1000;

  /// Aufstieg in Metern (kleine GPS-Schwankungen unter 5 m werden ignoriert).
  int get gain {
    if (alts.isEmpty) return 0;
    var g = 0.0, ref = alts.first;
    for (final a in alts) {
      if (a - ref >= 5) {
        g += a - ref;
        ref = a;
      } else if (a < ref) {
        ref = a;
      }
    }
    return g.round();
  }

  Map<String, dynamic> toJson() => {
        't': tourId,
        's': start.toIso8601String(),
        'e': end.toIso8601String(),
        'p': [for (var i = 0; i < pts.length; i++) [pts[i].latitude, pts[i].longitude, i < alts.length ? alts[i] : 0]],
      };

  static Track? fromJson(dynamic j) {
    if (j is! Map) return null;
    final s = DateTime.tryParse('${j['s']}'), e = DateTime.tryParse('${j['e']}');
    if (s == null || e == null) return null;
    final pts = <LatLng>[], alts = <double>[];
    for (final p in (j['p'] as List? ?? [])) {
      if (p is List && p.length >= 2) {
        pts.add(LatLng((p[0] as num).toDouble(), (p[1] as num).toDouble()));
        alts.add(p.length > 2 ? (p[2] as num).toDouble() : 0);
      }
    }
    return Track('${j['t']}', s, e, pts, alts);
  }
}

double routeLength(List<LatLng> pts) {
  const d = Distance();
  var m = 0.0;
  for (var i = 1; i < pts.length; i++) {
    m += d.as(LengthUnit.Meter, pts[i - 1], pts[i]);
  }
  return m;
}

/// Punkte aus einer GPX-Datei lesen (Track- oder Routenpunkte).
List<LatLng> parseGpx(String gpx) {
  final out = <LatLng>[];
  final tag = RegExp(r'<(?:\w+:)?(?:trkpt|rtept)\b([^>]*)>');
  final lat = RegExp(r'''lat\s*=\s*["']([-\d.]+)["']''');
  final lon = RegExp(r'''lon\s*=\s*["']([-\d.]+)["']''');
  for (final m in tag.allMatches(gpx)) {
    final a = lat.firstMatch(m[1]!), o = lon.firstMatch(m[1]!);
    if (a == null || o == null) continue;
    final la = double.tryParse(a[1]!), lo = double.tryParse(o[1]!);
    if (la == null || lo == null || la.abs() > 90 || lo.abs() > 180) continue;
    out.add(LatLng(la, lo));
  }
  return out;
}

/// Ergebnis: wie weit bin ich von der Route weg, und wo ist der nächste Punkt darauf.
class OffRoute {
  final double meters;
  final LatLng nearest;
  final double doneFraction; // wie viel der Route schon hinter mir liegt (0..1)
  OffRoute(this.meters, this.nearest, this.doneFraction);
}

OffRoute? checkRoute(LatLng me, List<LatLng> route) {
  if (route.length < 2) return null;
  // lokale Projektion in Metern
  final k = math.cos(me.latitude * math.pi / 180);
  const r = 6371000.0;
  double x(LatLng p) => (p.longitude - me.longitude) * math.pi / 180 * r * k;
  double y(LatLng p) => (p.latitude - me.latitude) * math.pi / 180 * r;
  var best = double.infinity;
  var bestP = route.first;
  var bestAlong = 0.0, along = 0.0;
  for (var i = 1; i < route.length; i++) {
    final ax = x(route[i - 1]), ay = y(route[i - 1]), bx = x(route[i]), by = y(route[i]);
    final dx = bx - ax, dy = by - ay;
    final len2 = dx * dx + dy * dy;
    var t = len2 == 0 ? 0.0 : -(ax * dx + ay * dy) / len2;
    t = t.clamp(0.0, 1.0);
    final px = ax + t * dx, py = ay + t * dy;
    final d = math.sqrt(px * px + py * py);
    final segLen = math.sqrt(len2);
    if (d < best) {
      best = d;
      bestP = LatLng(route[i - 1].latitude + t * (route[i].latitude - route[i - 1].latitude), route[i - 1].longitude + t * (route[i].longitude - route[i - 1].longitude));
      bestAlong = along + t * segLen;
    }
    along += segLen;
  }
  return OffRoute(best, bestP, along == 0 ? 0 : bestAlong / along);
}

/// Speichern von Routen (pro Tour) und Aufzeichnungen auf dem Handy.
class TrackStore {
  static Future<File> _f(String name) async => File('${(await getApplicationSupportDirectory()).path}/$name');

  static Future<Map<String, List<LatLng>>> loadRoutes() async {
    try {
      final f = await _f('routen.json');
      if (!await f.exists()) return {};
      final j = jsonDecode(await f.readAsString()) as Map;
      return {
        for (final e in j.entries)
          '${e.key}': [for (final p in (e.value as List)) LatLng((p[0] as num).toDouble(), (p[1] as num).toDouble())],
      };
    } catch (_) {
      return {};
    }
  }

  static Future<void> saveRoutes(Map<String, List<LatLng>> r) async {
    final f = await _f('routen.json');
    await f.writeAsString(jsonEncode({for (final e in r.entries) e.key: [for (final p in e.value) [p.latitude, p.longitude]]}));
  }

  static Future<List<Track>> loadTracks() async {
    try {
      final f = await _f('aufzeichnungen.json');
      if (!await f.exists()) return [];
      return (jsonDecode(await f.readAsString()) as List).map(Track.fromJson).whereType<Track>().toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> saveTracks(List<Track> t) async {
    final f = await _f('aufzeichnungen.json');
    await f.writeAsString(jsonEncode([for (final x in t) x.toJson()]));
  }
}
