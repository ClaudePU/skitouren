import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:path_provider/path_provider.dart';

/// Speichert Kartenkacheln auf dem Handy, damit die Karte auch ohne Netz geht.
class TileCache {
  static Directory? _dir;
  static final _client = http.Client();

  static Future<Directory> dir() async {
    if (_dir != null) return _dir!;
    final base = await getApplicationSupportDirectory();
    final d = Directory('${base.path}/kacheln');
    if (!await d.exists()) await d.create(recursive: true);
    return _dir = d;
  }

  static String _name(String url) => url.replaceFirst('https://wmts.geo.admin.ch/1.0.0/', '').replaceAll(RegExp(r'[^A-Za-z0-9.]'), '_');

  static Future<File> _file(String url) async => File('${(await dir()).path}/${_name(url)}');

  static Future<bool> has(String url) async => (await _file(url)).exists();

  /// Holt eine Kachel: zuerst vom Handy, sonst aus dem Internet (und speichert sie).
  static Future<Uint8List> get(String url) async {
    final f = await _file(url);
    if (await f.exists()) return f.readAsBytes();
    final r = await _client.get(Uri.parse(url), headers: {'User-Agent': 'ch.skitouren.skitouren'}).timeout(const Duration(seconds: 20));
    if (r.statusCode != 200) throw Exception('Kachel ${r.statusCode}');
    await f.writeAsBytes(r.bodyBytes, flush: false);
    return r.bodyBytes;
  }

  static Future<int> sizeBytes() async {
    var n = 0;
    await for (final e in (await dir()).list()) {
      if (e is File) n += await e.length();
    }
    return n;
  }

  static Future<void> clear() async {
    final d = await dir();
    if (await d.exists()) await d.delete(recursive: true);
    _dir = null;
  }

  /// Text-Dateien (z.B. letztes Lawinenbulletin) speichern/laden.
  static Future<void> writeText(String name, String text) async => File('${(await dir()).path}/../$name').writeAsString(text);
  static Future<String?> readText(String name) async {
    final f = File('${(await dir()).path}/../$name');
    return await f.exists() ? f.readAsString() : null;
  }
}

class CachedTileProvider extends TileProvider {
  CachedTileProvider();
  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) => CachedTileImage(getTileUrl(coordinates, options));
}

class CachedTileImage extends ImageProvider<CachedTileImage> {
  final String url;
  const CachedTileImage(this.url);

  @override
  Future<CachedTileImage> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(CachedTileImage key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(codec: _load(decode), scale: 1);

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    final bytes = await TileCache.get(url);
    return decode(await ui.ImmutableBuffer.fromUint8List(bytes));
  }

  @override
  bool operator ==(Object other) => other is CachedTileImage && other.url == url;
  @override
  int get hashCode => url.hashCode;
}

/// Alle Kacheln für ein Gebiet berechnen (Web-Mercator, wie swisstopo 3857).
List<String> tileUrls(LatLng a, LatLng b, {required List<(String, String, int)> layers, int minZoom = 12, double padKm = 1.5}) {
  final pad = padKm / 111.0;
  final s = math.min(a.latitude, b.latitude) - pad, n = math.max(a.latitude, b.latitude) + pad;
  final padLon = pad / math.cos(a.latitude * math.pi / 180);
  final w = math.min(a.longitude, b.longitude) - padLon, e = math.max(a.longitude, b.longitude) + padLon;
  int tx(double lon, int z) => ((lon + 180) / 360 * (1 << z)).floor();
  int ty(double lat, int z) {
    final r = lat * math.pi / 180;
    return ((1 - math.log(math.tan(r) + 1 / math.cos(r)) / math.pi) / 2 * (1 << z)).floor();
  }
  final out = <String>[];
  for (final (id, ext, maxZ) in layers) {
    for (var z = minZoom; z <= maxZ; z++) {
      for (var x = tx(w, z); x <= tx(e, z); x++) {
        for (var y = ty(n, z); y <= ty(s, z); y++) {
          out.add('https://wmts.geo.admin.ch/1.0.0/$id/default/current/3857/$z/$x/$y.$ext');
        }
      }
    }
  }
  return out;
}

/// Lädt alle Kacheln herunter (4 gleichzeitig). [progress] bekommt (fertig, total).
Future<int> downloadTiles(List<String> urls, void Function(int done, int total) progress) async {
  var done = 0, failed = 0, i = 0;
  Future<void> worker() async {
    while (i < urls.length) {
      final u = urls[i++];
      try {
        await TileCache.get(u);
      } catch (_) {
        failed++;
      }
      done++;
      progress(done, urls.length);
    }
  }
  await Future.wait(List.generate(4, (_) => worker()));
  return failed;
}
