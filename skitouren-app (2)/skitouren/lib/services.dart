import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

const slfBulletinWeb = 'https://www.slf.ch/de/lawinenbulletin-und-schneesituation/';

const dangerNames = ['gering', 'mässig', 'erheblich', 'gross', 'sehr gross'];
const _dangerValues = {'low': 1, 'moderate': 2, 'considerable': 3, 'high': 4, 'very_high': 5};

class Avalanche {
  final int level; // 1..5, 0 = keine Angabe
  final List<String> aspects;
  final String elevation;
  final String region;
  final DateTime? published, nextUpdate;
  Avalanche(this.level, this.aspects, this.elevation, this.region, this.published, this.nextUpdate);
  String get name => level >= 1 && level <= 5 ? dangerNames[level - 1] : 'keine Angabe';
}

/// Lawinenbulletin des SLF (CAAML v5, GeoJSON). Lizenz CC BY 4.0, Quelle: SLF.
class SlfService {
  static final _url = Uri.parse('https://aws.slf.ch/api/bulletin/caaml/v5/de/geojson');
  List<dynamic> _features = [];
  DateTime? fetchedAt;

  Future<void> load() async {
    final r = await http.get(_url).timeout(const Duration(seconds: 25));
    if (r.statusCode != 200) throw Exception('SLF antwortet mit ${r.statusCode}');
    final j = jsonDecode(utf8.decode(r.bodyBytes));
    _features = (j is Map && j['features'] is List) ? j['features'] as List : [];
    fetchedAt = DateTime.now();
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
        if (v > level) level = v;
        for (final a in (d['aspects'] as List? ?? [])) {
          aspects.add('$a');
        }
        if (lb != null) elev.add('oberhalb $lb m');
        if (ub != null) elev.add('unterhalb $ub m');
      }
      final regions = (b['regions'] as List? ?? []).whereType<Map>().map((r) => '${r['name']}').toList();
      return Avalanche(
        level,
        _sortAspects(aspects),
        elev.isEmpty ? 'alle Höhen' : elev.toSet().join(', '),
        regions.isEmpty ? '' : regions.first,
        DateTime.tryParse('${b['publicationTime']}')?.toLocal(),
        DateTime.tryParse('${b['nextUpdate']}')?.toLocal(),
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

class Weather {
  final double? temp, wind, gusts, snowYesterday, snowToday, freezing;
  final DateTime fetchedAt;
  Weather(this.temp, this.wind, this.gusts, this.snowYesterday, this.snowToday, this.freezing, this.fetchedAt);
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
      'daily': 'snowfall_sum',
      'past_days': '1',
      'forecast_days': '1',
      'models': 'meteoswiss_icon_seamless',
      'timezone': 'Europe/Zurich',
    });
    final r = await http.get(u).timeout(const Duration(seconds: 20));
    if (r.statusCode != 200) throw Exception('Wetterdienst antwortet mit ${r.statusCode}');
    final j = jsonDecode(r.body) as Map;
    final cur = (j['current'] as Map?) ?? {};
    final snow = ((j['daily'] as Map?)?['snowfall_sum'] as List?) ?? [];
    double? n(dynamic v) => v is num ? v.toDouble() : null;
    final w = Weather(
      n(cur['temperature_2m']),
      n(cur['wind_speed_10m']),
      n(cur['wind_gusts_10m']),
      snow.isNotEmpty ? n(snow[0]) : null,
      snow.length > 1 ? n(snow[1]) : null,
      n(cur['freezing_level_height']),
      DateTime.now(),
    );
    _cache[key] = w;
    return w;
  }
}
