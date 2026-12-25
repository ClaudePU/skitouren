import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

const slfBulletinWeb = 'https://www.slf.ch/de/lawinenbulletin-und-schneesituation/';

const dangerNames = ['gering', 'mässig', 'erheblich', 'gross', 'sehr gross'];
const _dangerValues = {'low': 1, 'moderate': 2, 'considerable': 3, 'high': 4, 'very_high': 5};

/// Lawinenproblem aus dem Bulletin (z.B. Triebschnee).
class AvProblem {
  final String type; // CAAML: new_snow, wind_slab, persistent_weak_layers, wet_snow, gliding_snow, cornices, favourable_situation
  final List<String> aspects; // deutsche Kürzel
  final String elevation;
  AvProblem(this.type, this.aspects, this.elevation);
  String get name => problemNames[type] ?? type;
}

const problemNames = {
  'new_snow': 'Neuschnee',
  'wind_slab': 'Triebschnee',
  'persistent_weak_layers': 'Altschnee',
  'wet_snow': 'Nassschnee',
  'gliding_snow': 'Gleitschnee',
  'cornices': 'Wechten',
  'favourable_situation': 'Günstige Situation',
  'no_distinct_avalanche_problem': 'Kein ausgeprägtes Problem',
};

class Avalanche {
  final int level; // 1..5, 0 = keine Angabe
  final List<String> aspects;
  final String elevation;
  final String region;
  final DateTime? published, nextUpdate;
  final List<AvProblem> problems;
  Avalanche(this.level, this.aspects, this.elevation, this.region, this.published, this.nextUpdate, [this.problems = const []]);
  String get name => level >= 1 && level <= 5 ? dangerNames[level - 1] : 'keine Angabe';
}

/// Lawinenbulletin des SLF (CAAML v5, GeoJSON). Lizenz CC BY 4.0, Quelle: SLF.
class SlfService {
  static final _url = Uri.parse('https://aws.slf.ch/api/bulletin/caaml/v5/de/geojson');
  List<dynamic> _features = [];
  DateTime? fetchedAt;
  String? raw; // zuletzt geladenes Bulletin (für Offline)

  Future<void> load() async {
    final r = await http.get(_url).timeout(const Duration(seconds: 25));
    if (r.statusCode != 200) throw Exception('SLF antwortet mit ${r.statusCode}');
    loadString(utf8.decode(r.bodyBytes), DateTime.now());
  }

  void loadString(String body, DateTime time) {
    final j = jsonDecode(body);
    _features = (j is Map && j['features'] is List) ? j['features'] as List : [];
    raw = body;
    fetchedAt = time;
  }

  bool get hasData => _features.isNotEmpty;

  /// Gefahr am Punkt für den Höhenbereich [lo]..[hi] (Meter).
  Avalanche? at(LatLng p, {int lo = 0, int hi = 5000}) {
    for (final f in _features) {
      if (f is! Map) continue;
      if (!_contains(f['geometry'], p)) continue;
      final b = (f['properties'] is Map) ? f['properties'] as Map : f;
      int level = 0;
      final aspects = <String>{};
      final elev = <String>[];
      for (final d in (b['dangerRatings'] as List? ?? [])) {
        if (d is! Map) continue;
        final e = d['elevation'] is Map ? d['elevation'] as Map : const {};
        final lb = int.tryParse('${e['lowerBound'] ?? ''}');
        final ub = int.tryParse('${e['upperBound'] ?? ''}');
        if (lb != null && hi < lb) continue;
        if (ub != null && lo > ub) continue;
        final v = _dangerValues['${d['mainValue']}'] ?? 0;
        if (v < level) continue;
        if (v > level) {
          // Nur die Angaben der höchsten Stufe zeigen (wie im Bulletin)
          level = v;
          aspects.clear();
          elev.clear();
        }
        for (final a in (d['aspects'] as List? ?? [])) {
          aspects.add('$a');
        }
        if (lb != null) elev.add('oberhalb $lb m');
        if (ub != null) elev.add('unterhalb $ub m');
      }
      final problems = <AvProblem>[];
      for (final d in (b['avalancheProblems'] as List? ?? [])) {
        if (d is! Map) continue;
        final e = d['elevation'] is Map ? d['elevation'] as Map : const {};
        final lb = int.tryParse('${e['lowerBound'] ?? ''}');
        final ub = int.tryParse('${e['upperBound'] ?? ''}');
        if (lb != null && hi < lb) continue;
        if (ub != null && lo > ub) continue;
        final asp = _sortAspects({for (final a in (d['aspects'] as List? ?? [])) '$a'});
        final el = [if (lb != null) 'oberhalb $lb m', if (ub != null) 'unterhalb $ub m'].join(', ');
        final type = '${d['problemType']}';
        if (problems.any((p) => p.type == type)) continue;
        problems.add(AvProblem(type, asp, el.isEmpty ? 'alle Höhen' : el));
      }
      final regions = (b['regions'] as List? ?? []).whereType<Map>().map((r) => '${r['name']}').toList();
      return Avalanche(
        level,
        _sortAspects(aspects),
        elev.isEmpty ? 'alle Höhen' : elev.toSet().join(', '),
        regions.isEmpty ? '' : regions.first,
        DateTime.tryParse('${b['publicationTime']}')?.toLocal(),
        DateTime.tryParse('${b['nextUpdate']}')?.toLocal(),
        problems,
      );
    }
    return null;
  }

  static List<String> _sortAspects(Set<String> a) {
    const order = ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'];
    const de = {'N': 'N', 'NE': 'NO', 'E': 'O', 'SE': 'SO', 'S': 'S', 'SW': 'SW', 'W': 'W', 'NW': 'NW'};
    final l = a.where(order.contains).toList()..sort((x, y) => order.indexOf(x) - order.indexOf(y));
    return l.map((x) => de[x]!).toList();
  }

  static bool _contains(dynamic g, LatLng p) {
    if (g is! Map) return false;
    final c = g['coordinates'];
    if (g['type'] == 'Polygon') return _poly(c, p);
    if (g['type'] == 'MultiPolygon' && c is List) return c.any((poly) => _poly(poly, p));
    return false;
  }

  static bool _poly(dynamic rings, LatLng p) {
    if (rings is! List || rings.isEmpty) return false;
    if (!_ring(rings[0], p)) return false;
    for (var i = 1; i < rings.length; i++) {
      if (_ring(rings[i], p)) return false; // Loch
    }
    return true;
  }

  static bool _ring(dynamic ring, LatLng p) {
    if (ring is! List) return false;
    final x = p.longitude, y = p.latitude;
    var inside = false;
    for (var i = 0, j = ring.length - 1; i < ring.length; j = i++) {
      final xi = (ring[i][0] as num).toDouble(), yi = (ring[i][1] as num).toDouble();
      final xj = (ring[j][0] as num).toDouble(), yj = (ring[j][1] as num).toDouble();
      if (((yi > y) != (yj > y)) && (x < (xj - xi) * (y - yi) / (yj - yi) + xi)) inside = !inside;
    }
    return inside;
  }
}

class HourWeather {
  final DateTime time;
  final double? temp, gusts, snow;
  final int? code;
  HourWeather(this.time, this.temp, this.gusts, this.snow, this.code);
}

class Weather {
  final double? temp, wind, gusts, snowYesterday, snowToday, freezing;
  final DateTime fetchedAt;
  final DateTime? sunrise, sunset;
  final List<HourWeather> hours; // die nächsten 12 Stunden
  Weather(this.temp, this.wind, this.gusts, this.snowYesterday, this.snowToday, this.freezing, this.fetchedAt,
      {this.sunrise, this.sunset, this.hours = const []});
}

/// Wetter aus den MeteoSchweiz-Modellen (ICON-CH) über Open-Meteo.
/// Open-Meteo ist für nicht-kommerzielle Nutzung gratis.
class WeatherService {
  final _cache = <String, Weather>{};

  Future<Weather> at(LatLng p, {int? elevation, bool force = false}) async {
    final key = '${p.latitude.toStringAsFixed(3)},${p.longitude.toStringAsFixed(3)},$elevation';
    final c = _cache[key];
    if (!force && c != null && DateTime.now().difference(c.fetchedAt).inMinutes < 10) return c;
    final u = Uri.https('api.open-meteo.com', '/v1/forecast', {
      'latitude': p.latitude.toStringAsFixed(4),
      'longitude': p.longitude.toStringAsFixed(4),
      if (elevation != null) 'elevation': '$elevation',
      'current': 'temperature_2m,wind_speed_10m,wind_gusts_10m,freezing_level_height',
      'daily': 'snowfall_sum,sunrise,sunset',
      'hourly': 'temperature_2m,wind_gusts_10m,snowfall,weather_code',
      'past_days': '1',
      'forecast_days': '2',
      'models': 'meteoswiss_icon_seamless',
      'timezone': 'Europe/Zurich',
    });
    final r = await http.get(u).timeout(const Duration(seconds: 20));
    if (r.statusCode != 200) throw Exception('Wetterdienst antwortet mit ${r.statusCode}');
    final j = jsonDecode(r.body) as Map;
    final cur = (j['current'] as Map?) ?? {};
    final daily = (j['daily'] as Map?) ?? {};
    final snow = (daily['snowfall_sum'] as List?) ?? [];
    double? n(dynamic v) => v is num ? v.toDouble() : null;
    // Tag 0 = gestern, Tag 1 = heute
    DateTime? day(String k) {
      final l = daily[k];
      return (l is List && l.length > 1) ? DateTime.tryParse('${l[1]}') : null;
    }
    final hours = <HourWeather>[];
    final h = (j['hourly'] as Map?) ?? {};
    final times = (h['time'] as List?) ?? [];
    final now = DateTime.now().subtract(const Duration(minutes: 59));
    for (var i = 0; i < times.length && hours.length < 12; i++) {
      final t = DateTime.tryParse('${times[i]}');
      if (t == null || t.isBefore(now)) continue;
      dynamic at(String k) => (h[k] is List && (h[k] as List).length > i) ? (h[k] as List)[i] : null;
      hours.add(HourWeather(t, n(at('temperature_2m')), n(at('wind_gusts_10m')), n(at('snowfall')), (at('weather_code') as num?)?.toInt()));
    }
    final w = Weather(
      n(cur['temperature_2m']),
      n(cur['wind_speed_10m']),
      n(cur['wind_gusts_10m']),
      snow.isNotEmpty ? n(snow[0]) : null,
      snow.length > 1 ? n(snow[1]) : null,
      n(cur['freezing_level_height']),
      DateTime.now(),
      sunrise: day('sunrise'),
      sunset: day('sunset'),
      hours: hours,
    );
    _cache[key] = w;
    return w;
  }
}
