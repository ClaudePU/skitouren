import 'dart:async';
import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart' hide Path;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'offline.dart';
import 'privacy.dart';
import 'safety.dart';
import 'tracks.dart';
import 'services.dart';
import 'tours.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final app = AppState();
  app.init();
  runApp(SkiApp(app));
}

// ---------------------------------------------------------------- Zustand

class AppState extends ChangeNotifier {
  final slf = SlfService();
  final weather = WeatherService();
  SharedPreferences? _prefs;
  Timer? _timer;

  ThemeMode theme = ThemeMode.system;
  double radius = 8;
  String place = 'Schwyz';
  bool useGps = true;
  LatLng? gps;
  String? gpsError;
  Set<String> saved = {};
  Map<String, String> badges = {};
  List<LogEntry> log = [];
  String sosNumber = '';
  Set<String> offline = {};
  String? slfNote; // z.B. "Offline: Bulletin von 08:00"
  Map<String, List<LatLng>> routes = {};
  List<Track> tracks = [];
  List<String> group = [];
  bool saver = false; // Akku-Sparmodus
  bool privacyOk = true; // Hinweis zum Standort schon bestätigt?

  Weather? hereWeather;
  String? slfError, weatherError;
  DateTime? lastUpdate;
  bool loading = false;

  LatLng get here => (useGps && gps != null) ? gps! : places[place]!;
  String get hereName => (useGps && gps != null) ? 'Mein Standort' : place;

  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
    final p = _prefs!;
    theme = ThemeMode.values[(p.getInt('theme') ?? 0).clamp(0, 2)];
    radius = p.getDouble('radius') ?? 8;
    place = places.containsKey(p.getString('place')) ? p.getString('place')! : 'Schwyz';
    useGps = p.getBool('gps') ?? true;
    saved = (p.getStringList('saved') ?? []).toSet();
    for (final s in p.getStringList('badges') ?? <String>[]) {
      final i = s.indexOf('|');
      if (i > 0) badges[s.substring(0, i)] = s.substring(i + 1);
    }
    log = decodeLog(p.getString('log'));
    sosNumber = p.getString('sos') ?? '';
    offline = (p.getStringList('offline') ?? []).toSet();
    group = p.getStringList('group') ?? [];
    saver = p.getBool('saver') ?? false;
    privacyOk = p.getBool('privacy_ok') ?? false;
    routes = await TrackStore.loadRoutes();
    tracks = await TrackStore.loadTracks();
    notifyListeners();
    if (useGps && privacyOk) await locate();
    await refresh();
    _timer = Timer.periodic(const Duration(minutes: 10), (_) => refresh());
  }

  void _save() {
    final p = _prefs;
    if (p == null) return;
    p.setInt('theme', theme.index);
    p.setDouble('radius', radius);
    p.setString('place', place);
    p.setBool('gps', useGps);
    p.setStringList('saved', saved.toList());
    p.setStringList('badges', badges.entries.map((e) => '${e.key}|${e.value}').toList());
    p.setString('log', encodeLog(log));
    p.setString('sos', sosNumber);
    p.setStringList('offline', offline.toList());
    p.setStringList('group', group);
    p.setBool('saver', saver);
  }

  Future<void> locate() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) throw 'Standortdienst ist ausgeschaltet';
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
      if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) throw 'Kein Zugriff auf den Standort';
      final pos = await Geolocator.getCurrentPosition(locationSettings: const LocationSettings(accuracy: LocationAccuracy.high));
      gps = LatLng(pos.latitude, pos.longitude);
      gpsError = null;
    } catch (e) {
      gpsError = '$e';
    }
    notifyListeners();
  }

  Future<void> refresh() async {
    loading = true;
    notifyListeners();
    try {
      await slf.load();
      slfError = null;
      slfNote = null;
      TileCache.writeText('slf.json', slf.raw!).ignore();
      _prefs?.setString('slf_time', slf.fetchedAt!.toIso8601String());
    } catch (e) {
      slfError = 'Lawinenbulletin nicht erreichbar (kein Netz?)';
      await _loadSlfOffline();
    }
    try {
      hereWeather = await weather.at(here, force: true);
      weatherError = null;
    } catch (e) {
      weatherError = 'Wetterdaten nicht erreichbar';
    }
    lastUpdate = DateTime.now();
    loading = false;
    notifyListeners();
  }

  Future<void> _loadSlfOffline() async {
    try {
      final body = await TileCache.readText('slf.json');
      final t = DateTime.tryParse(_prefs?.getString('slf_time') ?? '');
      if (body == null || t == null) return;
      if (!slf.hasData) slf.loadString(body, t);
      slfNote = 'Offline: gespeichertes Bulletin, geladen am ${_date(t)} ${_hm(t)}. Kann veraltet sein!';
    } catch (_) {}
  }

  /// Gipfel erreicht: Abzeichen + Tourenbuch. Gibt neu freigeschaltete Abzeichen zurück.
  List<Achievement> addSummit(Tour t, int minutes) {
    final before = achievements.where((a) => a.done(log)).map((a) => a.id).toSet();
    badges.putIfAbsent(t.id, () => _date(DateTime.now()));
    log.add(LogEntry(t.id, DateTime.now(), minutes));
    _save();
    notifyListeners();
    return achievements.where((a) => a.done(log) && !before.contains(a.id)).toList();
  }

  void setRoute(String id, List<LatLng>? r) {
    r == null || r.length < 2 ? routes.remove(id) : routes[id] = r;
    TrackStore.saveRoutes(routes);
    notifyListeners();
  }

  void addTrack(Track t) { tracks.add(t); TrackStore.saveTracks(tracks); notifyListeners(); }
  void removeTrack(Track t) { tracks.remove(t); TrackStore.saveTracks(tracks); notifyListeners(); }
  void addGroup(String n) { if (n.trim().isEmpty) return; group.add(n.trim()); _save(); notifyListeners(); }
  void removeGroup(String n) { group.remove(n); _save(); notifyListeners(); }
  void setSaver(bool v) { saver = v; _save(); notifyListeners(); }

  /// GPS-Einstellungen: im Sparmodus seltener und weniger genau.
  LocationSettings get gpsSettings {
    if (defaultTargetPlatform == TargetPlatform.android) {
      return AndroidSettings(
        accuracy: saver ? LocationAccuracy.medium : LocationAccuracy.best,
        distanceFilter: saver ? 20 : 3,
        intervalDuration: Duration(seconds: saver ? 15 : 2),
      );
    }
    return LocationSettings(accuracy: saver ? LocationAccuracy.medium : LocationAccuracy.best, distanceFilter: saver ? 20 : 3);
  }

  void removeLog(LogEntry e) { log.remove(e); _save(); notifyListeners(); }
  void setSos(String n) { sosNumber = n.trim(); _save(); notifyListeners(); }
  void setOffline(String id, bool v) { v ? offline.add(id) : offline.remove(id); _save(); notifyListeners(); }

  Future<void> acceptPrivacy() async {
    privacyOk = true;
    await _prefs?.setBool('privacy_ok', true);
    notifyListeners();
    if (useGps) {
      await locate();
      await refresh();
    }
  }

  /// Löscht alle gespeicherten Daten auf dem Handy.
  Future<void> deleteAll() async {
    await _prefs?.clear();
    await TileCache.clear();
    await TileCache.writeText('slf.json', '');
    routes = {};
    tracks = [];
    await TrackStore.saveRoutes(routes);
    await TrackStore.saveTracks(tracks);
    saved = {};
    badges = {};
    log = [];
    group = [];
    sosNumber = '';
    offline = {};
    saver = false;
    radius = 8;
    theme = ThemeMode.system;
    privacyOk = false;
    notifyListeners();
  }

  void setTheme(ThemeMode m) { theme = m; _save(); notifyListeners(); }
  void setRadius(double r) { radius = r; _save(); notifyListeners(); }
  void setPlace(String? p) {
    if (p == null) return;
    if (p == 'GPS') { useGps = true; locate(); } else { useGps = false; place = p; }
    _save();
    notifyListeners();
    refresh();
  }
  void toggleSaved(String id) { saved.contains(id) ? saved.remove(id) : saved.add(id); _save(); notifyListeners(); }

  double distanceKm(LatLng p) => const Distance().as(LengthUnit.Meter, here, p) / 1000;
  List<Tour> nearTours() {
    final l = tours.where((t) => distanceKm(t.startPos) <= radius).toList();
    l.sort((a, b) => distanceKm(a.startPos).compareTo(distanceKm(b.startPos)));
    return l;
  }

  @override
  void dispose() { _timer?.cancel(); super.dispose(); }
}

String _hm(DateTime? d) => d == null ? '--:--' : '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
String _dur(Duration d) => '${d.inHours}:${(d.inMinutes % 60).toString().padLeft(2, '0')} h';
String _date(DateTime d) => '${d.day}.${d.month}.${d.year}';
/// Längste angegebene Zeit in Minuten, z.B. "2:30–3 h" -> 180, "ca. 2 h" -> 120.
int maxMinutes(String time) {
  var best = 0;
  for (final m in RegExp(r'(\d+)(?::(\d+))?').allMatches(time)) {
    final v = int.parse(m[1]!) * 60 + int.parse(m[2] ?? '0');
    if (v > best) best = v;
  }
  return best;
}

AmpelResult rateHere(AppState app, Tour t, [Weather? w]) =>
    rateTour(t, app.slf.hasData ? app.slf.at(t.summitPos ?? t.startPos, lo: t.startAlt, hi: t.summitAlt) : null, w ?? app.hereWeather);

String _n(double? v, [int dec = 0]) => v == null ? '–' : v.toStringAsFixed(dec);

Future<void> openUrl(String u) => launchUrl(Uri.parse(u), mode: LaunchMode.externalApplication);

const levelColor = {Level.leicht: Color(0xFF1D5FBF), Level.mittel: Color(0xFFD52B1E), Level.schwer: Color(0xFF111111)};
const levelName = {Level.leicht: 'Leicht', Level.mittel: 'Mittel', Level.schwer: 'Schwer'};
const dangerColor = [Color(0xFFC8E66B), Color(0xFFFFE600), Color(0xFFFF9A00), Color(0xFFE8231B), Color(0xFF7A0D0D)];
const red = Color(0xFFD52B1E);
const glacier = Color(0xFF0B3A5B);

// ---------------------------------------------------------------- App

class SkiApp extends StatelessWidget {
  final AppState app;
  const SkiApp(this.app, {super.key});

  ThemeData _theme(Brightness b) {
    final dark = b == Brightness.dark;
    final scheme = ColorScheme.fromSeed(seedColor: glacier, brightness: b, primary: dark ? const Color(0xFF8CC3E6) : glacier, secondary: red)
        .copyWith(surface: dark ? Colors.black : const Color(0xFFF5FAFF));
    return ThemeData(
      colorScheme: scheme,
      useMaterial3: true,
      scaffoldBackgroundColor: dark ? Colors.black : const Color(0xFFF5FAFF),
      cardTheme: CardThemeData(color: dark ? const Color(0xFF121212) : Colors.white, elevation: 0, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: dark ? const Color(0xFF2A2A2A) : const Color(0xFFCFE0EC)))),
      navigationBarTheme: NavigationBarThemeData(backgroundColor: dark ? const Color(0xFF0A0A0A) : Colors.white),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: app,
        builder: (_, _) => MaterialApp(
          title: 'Skitouren Schwyz',
          debugShowCheckedModeBanner: false,
          theme: _theme(Brightness.light),
          darkTheme: _theme(Brightness.dark),
          themeMode: app.theme,
          home: HomeShell(app),
        ),
      );
}

class HomeShell extends StatefulWidget {
  final AppState app;
  const HomeShell(this.app, {super.key});
  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int tab = 0;
  bool asked = false;

  void _askPrivacy() {
    if (asked) return;
    asked = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (c) => AlertDialog(
          icon: const Icon(Icons.location_on, size: 40),
          title: const Text('Standort und Datenschutz'),
          content: const Text(
            'Die App braucht deinen Standort, wenn sie offen ist: für Touren in deiner Nähe, Lawinen- und Wetterdaten für deinen Ort, die Navigation und die Notfall-Seite.\n\n'
            'Für das Wetter gehen die Koordinaten an Open-Meteo, die Karten kommen von swisstopo. Wir selbst sammeln keine Daten, alles bleibt auf deinem Handy.',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.push(c, MaterialPageRoute(builder: (_) => const PrivacyPage())), child: const Text('Mehr lesen')),
            FilledButton(onPressed: () => Navigator.pop(c), child: const Text('Verstanden')),
          ],
        ),
      );
      await widget.app.acceptPrivacy();
      asked = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    if (!app.privacyOk) _askPrivacy();
    final pages = [StartPage(app), ToursPage(app), SavedPage(app), ProfilePage(app)];
    return Scaffold(
      body: SafeArea(child: pages[tab]),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: (i) => setState(() => tab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'Start'),
          NavigationDestination(icon: Icon(Icons.terrain_outlined), selectedIcon: Icon(Icons.terrain), label: 'Touren'),
          NavigationDestination(icon: Icon(Icons.bookmark_border), selectedIcon: Icon(Icons.bookmark), label: 'Gemerkt'),
          NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: 'Profil'),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------- Bausteine

class LevelChip extends StatelessWidget {
  final Level l;
  const LevelChip(this.l, {super.key});
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(color: levelColor[l] ?? const Color(0xFF6B7B88), borderRadius: BorderRadius.circular(5), border: Border.all(color: Colors.white24)),
        child: Text(levelName[l] ?? 'Siehe SAC', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13)),
      );
}

class DangerBox extends StatelessWidget {
  final int level;
  const DangerBox(this.level, {super.key});
  @override
  Widget build(BuildContext context) => Container(
        width: 40, height: 40, alignment: Alignment.center,
        decoration: BoxDecoration(color: level >= 1 ? dangerColor[level - 1] : Colors.grey, borderRadius: BorderRadius.circular(6)),
        child: Text(level >= 1 ? '$level' : '?', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 20, color: level > 3 ? Colors.white : Colors.black)),
      );
}

class LocationBar extends StatelessWidget {
  final AppState app;
  const LocationBar(this.app, {super.key});
  @override
  Widget build(BuildContext context) {
    final items = <DropdownMenuItem<String>>[
      const DropdownMenuItem(value: 'GPS', child: Text('Mein Standort (GPS)')),
      for (final p in places.keys) DropdownMenuItem(value: p, child: Text(p)),
    ];
    return Card(
      color: glacier,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 6, 14, 4),
        child: Column(children: [
          Row(children: [
            const Icon(Icons.place, color: Colors.white),
            const SizedBox(width: 8),
            Expanded(
              child: DropdownButton<String>(
                value: app.useGps ? 'GPS' : app.place,
                items: items,
                isExpanded: true,
                underline: const SizedBox(),
                dropdownColor: glacier,
                style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600),
                iconEnabledColor: Colors.white,
                onChanged: app.setPlace,
              ),
            ),
            Text('${app.radius.round()} km', style: const TextStyle(color: Color(0xFFFFD400), fontWeight: FontWeight.w800)),
          ]),
          Slider(value: app.radius, min: 2, max: 30, divisions: 28, label: 'Umkreis ${app.radius.round()} km', activeColor: const Color(0xFFFFD400), onChanged: app.setRadius),
          if (app.useGps && app.gpsError != null)
            Padding(padding: const EdgeInsets.only(bottom: 6), child: Text('GPS: ${app.gpsError}. Ersatzort: ${app.place}.', style: const TextStyle(color: Colors.white70, fontSize: 13))),
        ]),
      ),
    );
  }
}

class TourTile extends StatelessWidget {
  final AppState app;
  final Tour t;
  const TourTile(this.app, this.t, {super.key});
  @override
  Widget build(BuildContext context) => Card(
        child: ListTile(
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => DetailPage(app, t))),
          title: Text(t.name, style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [LevelChip(t.level), Text('SAC ${t.sac} · ${t.time} · ↑ ${t.ascent} m')]),
          ),
          trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text('${app.distanceKm(t.startPos).toStringAsFixed(1)} km', style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Row(mainAxisSize: MainAxisSize.min, children: [
              if (app.offline.contains(t.id)) const Padding(padding: EdgeInsets.only(right: 4), child: Icon(Icons.download_done, size: 16)),
              Container(width: 12, height: 12, decoration: BoxDecoration(shape: BoxShape.circle, color: ampelColor[rateHere(app, t).ampel])),
            ]),
          ]),
        ),
      );
}

/// Gefahrenstufen-Symbol im Stil des SLF-Bulletins (Berg mit Farbe der Stufe).
class DangerIcon extends StatelessWidget {
  final int level;
  final double size;
  const DangerIcon(this.level, {this.size = 46, super.key});
  @override
  Widget build(BuildContext context) => SizedBox(
        width: size, height: size,
        child: CustomPaint(painter: _DangerPainter(level, Theme.of(context).colorScheme.onSurface)),
      );
}

class _DangerPainter extends CustomPainter {
  final int level;
  final Color line;
  _DangerPainter(this.level, this.line);
  @override
  void paint(Canvas c, Size s) {
    final w = s.width, h = s.height;
    final mountain = Path()
      ..moveTo(w * .04, h * .92)
      ..lineTo(w * .5, h * .12)
      ..lineTo(w * .96, h * .92)
      ..close();
    final fill = Paint();
    if (level >= 1 && level <= 4) {
      fill.color = dangerColor[level - 1];
      c.drawPath(mountain, fill);
    } else if (level == 5) {
      // Stufe 5: rot-schwarz kariert wie im Bulletin
      c.save();
      c.clipPath(mountain);
      const n = 6;
      for (var i = 0; i < n; i++) {
        for (var j = 0; j < n; j++) {
          fill.color = (i + j).isEven ? const Color(0xFFE8231B) : Colors.black;
          c.drawRect(Rect.fromLTWH(w * i / n, h * j / n, w / n + .5, h / n + .5), fill);
        }
      }
      c.restore();
    } else {
      fill.color = Colors.grey;
      c.drawPath(mountain, fill);
    }
    c.drawPath(mountain, Paint()..style = PaintingStyle.stroke..strokeWidth = 1.2..color = line.withValues(alpha: .6));
    final tp = TextPainter(
      text: TextSpan(
        text: level >= 1 ? '$level' : '?',
        style: TextStyle(fontSize: h * .38, fontWeight: FontWeight.w900, color: level >= 4 ? Colors.white : Colors.black),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(c, Offset((w - tp.width) / 2, h * .9 - tp.height));
  }

  @override
  bool shouldRepaint(_DangerPainter o) => o.level != level || o.line != line;
}

/// Expositionsrose wie im SLF-Bulletin: betroffene Hangrichtungen dunkel.
class AspectRose extends StatelessWidget {
  final List<String> aspects; // deutsche Kürzel N, NO, O, SO, S, SW, W, NW
  final double size;
  const AspectRose(this.aspects, {this.size = 46, super.key});
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      width: size, height: size,
      child: CustomPaint(painter: _RosePainter(aspects.toSet(), cs.onSurface, cs.onSurface.withValues(alpha: .12))),
    );
  }
}

class _RosePainter extends CustomPainter {
  static const order = ['N', 'NO', 'O', 'SO', 'S', 'SW', 'W', 'NW'];
  final Set<String> on;
  final Color dark, light;
  _RosePainter(this.on, this.dark, this.light);
  @override
  void paint(Canvas c, Size s) {
    final ctr = Offset(s.width / 2, s.height / 2 + 4);
    final r = s.width / 2 - 6;
    final rect = Rect.fromCircle(center: ctr, radius: r);
    for (var i = 0; i < 8; i++) {
      final start = -math.pi / 2 - math.pi / 8 + i * math.pi / 4;
      c.drawArc(rect, start, math.pi / 4, true, Paint()..color = on.contains(order[i]) ? dark : light);
      c.drawArc(rect, start, math.pi / 4, true, Paint()..style = PaintingStyle.stroke..strokeWidth = 1..color = dark.withValues(alpha: .4));
    }
    final tp = TextPainter(text: TextSpan(text: 'N', style: TextStyle(fontSize: 9, fontWeight: FontWeight.w800, color: dark)), textDirection: TextDirection.ltr)..layout();
    tp.paint(c, Offset(ctr.dx - tp.width / 2, ctr.dy - r - tp.height));
  }

  @override
  bool shouldRepaint(_RosePainter o) => o.on.length != on.length || !o.on.containsAll(on) || o.dark != dark;
}

class AvalancheCard extends StatelessWidget {
  final AppState app;
  final LatLng point;
  final int lo, hi;
  final Tour? tour;
  const AvalancheCard(this.app, this.point, {this.lo = 0, this.hi = 5000, this.tour, super.key});
  @override
  Widget build(BuildContext context) {
    final a = app.slf.hasData ? app.slf.at(point, lo: lo, hi: hi) : null;
    final risky = a != null && a.level >= 3 && tour != null && tour!.level != Level.leicht;
    final small = Theme.of(context).textTheme.bodySmall;
    return Card(
      color: risky ? const Color(0x33FF9A00) : null,
      child: InkWell(
        onTap: () => openUrl(slfBulletinWeb),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(a == null ? 'Lawinengefahr' : 'Lawinengefahr ${a.level} · ${a.name}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                const SizedBox(height: 2),
                if (a == null)
                  Text(app.slfError ?? 'Keine Angabe für diesen Ort', style: small)
                else
                  Text([if (a.region.isNotEmpty) a.region, a.elevation].join(' · '), style: small, maxLines: 2, overflow: TextOverflow.ellipsis),
                if (tour != null) Text('Tour-Exposition: ${tour!.exposition}', style: small),
                if (a != null && a.problems.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Wrap(spacing: 4, runSpacing: 4, children: [for (final p in a.problems) ProblemChip(p)]),
                  ),
                if (app.slfNote != null) Text(app.slfNote!, style: small?.copyWith(color: red, fontWeight: FontWeight.w700)),
                if (risky) const Padding(padding: EdgeInsets.only(top: 2), child: Text('Ab Stufe 3: nur mit Erfahrung, Bulletin lesen!', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12))),
                const SizedBox(height: 3),
                Text('SLF · ${_hm(a?.published)} · nächstes ${_hm(a?.nextUpdate)}  ›', style: small?.copyWith(fontSize: 11)),
              ]),
            ),
            const SizedBox(width: 6),
            DangerIcon(a?.level ?? 0),
            const SizedBox(width: 6),
            AspectRose(a?.aspects ?? const []),
          ]),
        ),
      ),
    );
  }
}

class WeatherCard extends StatelessWidget {
  final Weather? w;
  final String title;
  final String? error;
  final bool hours;
  const WeatherCard(this.w, this.title, {this.error, this.hours = true, super.key});

  static IconData icon(int? c, double? snow) {
    if ((snow ?? 0) > 0) return Icons.ac_unit;
    if (c == null) return Icons.cloud_outlined;
    if (c <= 1) return Icons.wb_sunny;
    if (c == 2) return Icons.wb_cloudy;
    if (c == 3) return Icons.cloud;
    if (c == 45 || c == 48) return Icons.foggy;
    if ((c >= 71 && c <= 77) || c == 85 || c == 86) return Icons.ac_unit;
    if (c >= 95) return Icons.thunderstorm;
    return Icons.water_drop;
  }
  @override
  Widget build(BuildContext context) {
    final small = Theme.of(context).textTheme.bodySmall;
    Widget cell(IconData i, String v, String l) => Expanded(
          child: Column(children: [
            Icon(i, size: 18, color: glacier),
            Text(v, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800), maxLines: 1),
            Text(l, style: small?.copyWith(fontSize: 10), maxLines: 1, overflow: TextOverflow.ellipsis),
          ]),
        );
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
          const SizedBox(height: 6),
          if (w == null)
            Text(error ?? 'Lädt…', style: small)
          else ...[
            Row(children: [
              cell(Icons.thermostat, '${_n(w!.temp)}°', 'Temp.'),
              cell(Icons.air, _n(w!.wind), 'Wind km/h'),
              cell(Icons.storm, _n(w!.gusts), 'Böen km/h'),
              cell(Icons.ac_unit, '${_n(w!.snowToday)}/${_n(w!.snowYesterday)}', 'Neuschnee cm'),
              cell(Icons.landscape, _n(w!.freezing), '0°-Grenze m'),
            ]),
            if (hours && w!.hours.isNotEmpty) ...[
              const Divider(height: 14),
              SizedBox(
                height: 80,
                child: ListView(scrollDirection: Axis.horizontal, children: [
                  for (final h in w!.hours)
                    SizedBox(
                      width: 50,
                      child: Column(children: [
                        Text('${h.time.hour}h', style: small?.copyWith(fontSize: 11)),
                        Icon(icon(h.code, h.snow), size: 18, color: (h.snow ?? 0) > 0 ? const Color(0xFF3B8FD9) : null),
                        Text('${_n(h.temp)}°', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                        Text((h.snow ?? 0) > 0 ? '${_n(h.snow, 1)} cm' : '${_n(h.gusts)} km/h', style: small?.copyWith(fontSize: 10)),
                      ]),
                    ),
                ]),
              ),
            ],
            if (w!.sunrise != null && w!.sunset != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Row(children: [
                  const Icon(Icons.wb_twilight, size: 16, color: Color(0xFFF2A100)),
                  const SizedBox(width: 4),
                  Flexible(child: Text('Sonne ${_hm(w!.sunrise)} bis ${_hm(w!.sunset)}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600))),
                ]),
              ),
            const SizedBox(height: 4),
            Text('Neuschnee heute/gestern${hours ? ' · Stundenwerte: Temp., Böen oder Neuschnee' : ''} · MeteoSchweiz ICON-CH via Open-Meteo · ${_hm(w!.fetchedAt)}', style: small?.copyWith(fontSize: 11)),
          ],
        ]),
      ),
    );
  }
}

class EmergencyCard extends StatelessWidget {
  final AppState app;
  const EmergencyCard(this.app, {super.key});
  @override
  Widget build(BuildContext context) => Card(
        color: const Color(0x22D52B1E),
        child: ListTile(
          leading: const Icon(Icons.emergency, color: red, size: 30),
          title: const Text('Notfall', style: TextStyle(fontWeight: FontWeight.w800)),
          subtitle: const Text('Standort anzeigen, Rega 1414 anrufen, SMS senden'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => EmergencyPage(app))),
        ),
      );
}

const problemIcons = {
  'new_snow': Icons.ac_unit,
  'wind_slab': Icons.air,
  'persistent_weak_layers': Icons.layers,
  'wet_snow': Icons.water_drop,
  'gliding_snow': Icons.landslide,
  'cornices': Icons.waves,
  'favourable_situation': Icons.check_circle_outline,
};

class ProblemChip extends StatelessWidget {
  final AvProblem p;
  const ProblemChip(this.p, {super.key});
  @override
  Widget build(BuildContext context) => Tooltip(
        message: '${p.name}: ${p.elevation}${p.aspects.isEmpty ? '' : ', ${p.aspects.join(' ')}'}',
        triggerMode: TooltipTriggerMode.tap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(6), border: Border.all(color: Theme.of(context).colorScheme.outline)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(problemIcons[p.type] ?? Icons.warning_amber, size: 14),
            const SizedBox(width: 3),
            Text(p.name, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
          ]),
        ),
      );
}

class AmpelCard extends StatelessWidget {
  final AmpelResult r;
  const AmpelCard(this.r, {super.key});
  @override
  Widget build(BuildContext context) {
    final c = ampelColor[r.ampel]!;
    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: c, width: 2)),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Column(children: [
            for (final a in [Ampel.rot, Ampel.gelb, Ampel.gruen])
              Container(
                width: 18, height: 18, margin: const EdgeInsets.only(bottom: 3),
                decoration: BoxDecoration(shape: BoxShape.circle, color: r.ampel == a ? ampelColor[a] : ampelColor[a]!.withValues(alpha: .18)),
              ),
          ]),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Lawinen-Ampel: ${ampelTitle[r.ampel]}', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: c)),
              for (final x in r.reasons) Text('• $x', style: const TextStyle(fontSize: 13)),
              const SizedBox(height: 3),
              Text('Einfache Faustregel aus Bulletin, Tour-Exposition und Wetter. Ersetzt nicht das Lesen des Bulletins und die Beurteilung vor Ort.', style: Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 11)),
            ]),
          ),
        ]),
      ),
    );
  }
}

// ---------------------------------------------------------------- Seiten

class StartPage extends StatelessWidget {
  final AppState app;
  const StartPage(this.app, {super.key});
  @override
  Widget build(BuildContext context) {
    final near = app.nearTours();
    final dark = Theme.of(context).brightness == Brightness.dark;
    return RefreshIndicator(
      onRefresh: app.refresh,
      child: ListView(padding: const EdgeInsets.all(14), children: [
        Row(children: [
          const Expanded(child: Text('Skitouren', style: TextStyle(fontSize: 30, fontWeight: FontWeight.w800))),
          IconButton.outlined(
            tooltip: dark ? 'Helles Design' : 'Dunkles Design',
            icon: Icon(dark ? Icons.light_mode : Icons.dark_mode),
            onPressed: () => app.setTheme(dark ? ThemeMode.light : ThemeMode.dark),
          ),
        ]),
        const SizedBox(height: 8),
        LocationBar(app),
        AvalancheCard(app, app.here),
        WeatherCard(app.hereWeather, 'Wetter bei ${app.hereName}', error: app.weatherError, hours: false),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          child: Row(children: [
            Expanded(child: Text(app.loading ? 'Aktualisiere…' : 'Aktualisiert ${_hm(app.lastUpdate)} · nächstes Update ${_hm(app.lastUpdate?.add(const Duration(minutes: 10)))}', style: Theme.of(context).textTheme.bodySmall)),
            TextButton(onPressed: app.loading ? null : app.refresh, child: const Text('Jetzt')),
          ]),
        ),
        const SizedBox(height: 6),
        Text('${near.length} Touren im Umkreis von ${app.radius.round()} km', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17)),
        for (final t in near.take(4)) TourTile(app, t),
        if (near.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('Keine Tour im Umkreis. Vergrössere den Umkreis.')),
        EmergencyCard(app),
      ]),
    );
  }
}

class ToursPage extends StatefulWidget {
  final AppState app;
  const ToursPage(this.app, {super.key});
  @override
  State<ToursPage> createState() => _ToursPageState();
}

class _ToursPageState extends State<ToursPage> {
  Level? filter;
  String q = '';
  String sort = 'Distanz';
  static const sorts = ['Distanz', 'Schwierigkeit', 'Dauer', 'Höhenmeter', 'Gipfelhöhe'];
  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final l = app.nearTours().where((t) => (filter == null || t.level == filter) && t.name.toLowerCase().contains(q.toLowerCase())).toList();
    int Function(Tour, Tour)? cmp = switch (sort) {
      'Schwierigkeit' => (a, b) => a.level.index.compareTo(b.level.index),
      'Dauer' => (a, b) => maxMinutes(a.time).compareTo(maxMinutes(b.time)),
      'Höhenmeter' => (a, b) => a.ascent.compareTo(b.ascent),
      'Gipfelhöhe' => (a, b) => b.summitAlt.compareTo(a.summitAlt),
      _ => null,
    };
    if (cmp != null) l.sort(cmp);
    return ListView(padding: const EdgeInsets.all(14), children: [
      const Text('Touren', style: TextStyle(fontSize: 30, fontWeight: FontWeight.w800)),
      const SizedBox(height: 8),
      LocationBar(app),
      TextField(decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Tour suchen', border: OutlineInputBorder()), onChanged: (v) => setState(() => q = v)),
      const SizedBox(height: 8),
      Wrap(spacing: 6, children: [
        ChoiceChip(label: const Text('Alle'), selected: filter == null, onSelected: (_) => setState(() => filter = null)),
        for (final lv in Level.values) ChoiceChip(label: Text(levelName[lv] ?? 'Unbekannt'), selected: filter == lv, onSelected: (_) => setState(() => filter = lv)),
      ]),
      Row(children: [
        const Icon(Icons.sort, size: 20),
        const SizedBox(width: 6),
        const Text('Sortieren nach'),
        const SizedBox(width: 8),
        Flexible(child: DropdownButton<String>(isExpanded: true, value: sort, items: [for (final x in sorts) DropdownMenuItem(value: x, child: Text(x))], onChanged: (v) => setState(() => sort = v ?? sort))),
      ]),
      const SizedBox(height: 6),
      Text('${l.length} Touren · Leicht = SAC L bis WS, Mittel = WS+ bis ZS, Schwer = ZS+ und mehr · Punkt = Lawinen-Ampel', style: Theme.of(context).textTheme.bodySmall),
      for (final t in l) TourTile(app, t),
      if (l.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('Keine Tour gefunden. Ändere Filter, Suche oder Umkreis.')),
    ]);
  }
}

class SavedPage extends StatelessWidget {
  final AppState app;
  const SavedPage(this.app, {super.key});
  @override
  Widget build(BuildContext context) {
    final l = tours.where((t) => app.saved.contains(t.id)).toList();
    return ListView(padding: const EdgeInsets.all(14), children: [
      const Text('Gemerkt', style: TextStyle(fontSize: 30, fontWeight: FontWeight.w800)),
      for (final t in l) TourTile(app, t),
      if (l.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('Noch nichts gemerkt. Tippe bei einer Tour auf «Merken».')),
    ]);
  }
}

class ProfilePage extends StatelessWidget {
  final AppState app;
  const ProfilePage(this.app, {super.key});
  @override
  Widget build(BuildContext context) {
    final done = tours.where((t) => app.badges.containsKey(t.id)).toList();
    final log = app.log.reversed.toList();
    final totalHm = app.log.fold<int>(0, (s, e) => s + (e.tour?.ascent ?? 0));
    const h = TextStyle(fontWeight: FontWeight.w700, fontSize: 17);
    return ListView(padding: const EdgeInsets.all(14), children: [
      const Text('Profil', style: TextStyle(fontSize: 30, fontWeight: FontWeight.w800)),
      const SizedBox(height: 12),
      const Text('Tourenbuch', style: h),
      Text('${app.log.length} Gipfel · ${app.log.map((e) => e.tourId).toSet().length} verschiedene · $totalHm Höhenmeter', style: Theme.of(context).textTheme.bodySmall),
      if (log.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 6), child: Text('Noch leer. Erreiche einen Gipfel mit «Tour starten», dann wird er hier eingetragen.')),
      for (final e in log)
        Card(
          child: ListTile(
            dense: true,
            leading: const Icon(Icons.flag),
            title: Text(e.tour?.name ?? e.tourId, style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text('${_date(e.summitAt)} ${_hm(e.summitAt)} · ↑ ${e.tour?.ascent ?? '?'} m${e.minutes > 0 ? ' · Aufstieg ${e.minutes ~/ 60}:${(e.minutes % 60).toString().padLeft(2, '0')} h' : ''}'),
            trailing: IconButton(icon: const Icon(Icons.delete_outline), tooltip: 'Löschen', onPressed: () => app.removeLog(e)),
          ),
        ),
      const SizedBox(height: 16),
      const Text('Abzeichen', style: h),
      const SizedBox(height: 6),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final a in achievements) AchievementBadge(a, a.done(app.log)),
      ]),
      const SizedBox(height: 16),
      Text('Gipfel-Sammlung (${done.length})', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17)),
      const SizedBox(height: 6),
      if (done.isEmpty) const Text('Noch keine Abzeichen. Erreiche einen Gipfel mit der Navigation.'),
      Wrap(spacing: 8, runSpacing: 8, children: [for (final t in done) Badge(t, app.badges[t.id]!)]),
      const SizedBox(height: 20),
      const Text('Aufzeichnungen', style: h),
      if (app.tracks.isEmpty) const Text('Noch keine. Beim Beenden einer Tour kannst du deinen Weg speichern.'),
      for (final tr in app.tracks.reversed)
        Card(
          child: ListTile(
            dense: true,
            leading: const Icon(Icons.timeline, color: Color(0xFFFF6D00)),
            title: Text(tours.where((t) => t.id == tr.tourId).firstOrNull?.name ?? tr.tourId, style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text('${_date(tr.start)} · ${tr.km.toStringAsFixed(1)} km · ca. ${tr.gain} Hm · ${_dur(tr.end.difference(tr.start))}'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => TrackPage(app, tr))),
          ),
        ),
      const SizedBox(height: 20),
      const Text('Gruppe', style: h),
      const Text('Wer ist bei der Tour dabei? Die Namen kommen in die Notfall-SMS.'),
      Wrap(spacing: 6, children: [for (final n in app.group) InputChip(label: Text(n), onDeleted: () => app.removeGroup(n))]),
      TextField(
        decoration: const InputDecoration(prefixIcon: Icon(Icons.group_add), hintText: 'Name eintippen und Enter', border: OutlineInputBorder()),
        textInputAction: TextInputAction.done,
        onSubmitted: app.addGroup,
      ),
      const SizedBox(height: 20),
      const Text('Akku', style: h),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        value: app.saver,
        onChanged: app.setSaver,
        title: const Text('Akku-Sparmodus bei der Navigation'),
        subtitle: const Text('GPS nur alle 15 s bzw. 20 m. Hält länger, warnt aber später, wenn du vom Weg abkommst. Tipp: Dunkles Design spart zusätzlich Akku, Kälte leert ihn schneller: Handy nah am Körper tragen.'),
      ),
      const SizedBox(height: 20),
      const Text('Notfallkontakt', style: h),
      const Text('Diese Nummer bekommt im Notfall per SMS deinen Standort (du musst die SMS selbst absenden).'),
      TextFormField(
        initialValue: app.sosNumber,
        keyboardType: TextInputType.phone,
        decoration: const InputDecoration(prefixIcon: Icon(Icons.contact_phone), hintText: 'z.B. 079 123 45 67', border: OutlineInputBorder()),
        onChanged: app.setSos,
      ),
      const SizedBox(height: 20),
      const Text('Offline-Karten', style: h),
      FutureBuilder<int>(
        future: TileCache.sizeBytes(),
        builder: (c, snap) => Text('Gespeichert: ${app.offline.length} Touren · ${((snap.data ?? 0) / 1e6).toStringAsFixed(1)} MB'),
      ),
      TextButton.icon(
        icon: const Icon(Icons.delete_sweep),
        label: const Text('Alle Offline-Karten löschen'),
        onPressed: () async {
          await TileCache.clear();
          for (final id in app.offline.toList()) {
            app.setOffline(id, false);
          }
        },
      ),
      const SizedBox(height: 20),
      const Text('Design', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 17)),
      const SizedBox(height: 6),
      SegmentedButton<ThemeMode>(
        segments: const [
          ButtonSegment(value: ThemeMode.light, label: Text('Hell'), icon: Icon(Icons.light_mode)),
          ButtonSegment(value: ThemeMode.dark, label: Text('Dunkel'), icon: Icon(Icons.dark_mode)),
          ButtonSegment(value: ThemeMode.system, label: Text('Auto')),
        ],
        selected: {app.theme},
        onSelectionChanged: (s) => app.setTheme(s.first),
      ),
      const SizedBox(height: 20),
      const Text('Datenschutz', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 17)),
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.privacy_tip_outlined),
        title: const Text('Datenschutzerklärung lesen'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PrivacyPage())),
      ),
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.delete_forever, color: red),
        title: const Text('Alle Daten löschen', style: TextStyle(color: red)),
        subtitle: const Text('Tourenbuch, Aufzeichnungen, Routen, Gruppe, Notfallnummer, Offline-Karten und Einstellungen'),
        onTap: () async {
          final ok = await showDialog<bool>(
            context: context,
            builder: (c) => AlertDialog(
              title: const Text('Wirklich alles löschen?'),
              content: const Text('Das kann man nicht rückgängig machen.'),
              actions: [
                TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Abbrechen')),
                FilledButton(style: FilledButton.styleFrom(backgroundColor: red), onPressed: () => Navigator.pop(c, true), child: const Text('Löschen')),
              ],
            ),
          );
          if (ok == true) await app.deleteAll();
        },
      ),
      const SizedBox(height: 20),
      const Text('Quellen', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 17)),
      const Text('Lawinenbulletin: WSL-Institut für Schnee- und Lawinenforschung SLF (CC BY 4.0). Wetter: Modelle von MeteoSchweiz über Open-Meteo. Karten: swisstopo. Tourdaten: SAC-Tourenportal. Die App ersetzt nie das eigene Lesen des Bulletins und die Beurteilung vor Ort.'),
      TextButton(onPressed: () => openUrl('https://www.slf.ch'), child: const Text('www.slf.ch')),
    ]);
  }
}

class AchievementBadge extends StatelessWidget {
  final Achievement a;
  final bool done;
  const AchievementBadge(this.a, this.done, {super.key});
  @override
  Widget build(BuildContext context) => SizedBox(
        width: 104,
        child: Opacity(
          opacity: done ? 1 : .35,
          child: Column(children: [
            Container(
              width: 56, height: 56,
              decoration: BoxDecoration(shape: BoxShape.circle, color: done ? glacier : Colors.grey, border: Border.all(color: done ? const Color(0xFFFFD400) : Colors.grey.shade400, width: 4)),
              child: Icon(done ? a.icon : Icons.lock, color: Colors.white),
            ),
            const SizedBox(height: 3),
            Text(a.title, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
            Text(a.text, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 10)),
          ]),
        ),
      );
}

class Badge extends StatelessWidget {
  final Tour t;
  final String date;
  const Badge(this.t, this.date, {super.key});
  @override
  Widget build(BuildContext context) => SizedBox(
        width: 104,
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Column(children: [
              Container(
                width: 64, height: 64, alignment: Alignment.center,
                decoration: BoxDecoration(shape: BoxShape.circle, color: levelColor[t.level] ?? const Color(0xFF6B7B88), border: Border.all(color: const Color(0xFFFFD400), width: 5)),
                child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [const Icon(Icons.landscape, color: Colors.white), Text('${t.summitAlt}', style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800))]),
              ),
              const SizedBox(height: 4),
              Text(t.name, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
              Text(date, style: Theme.of(context).textTheme.bodySmall),
            ]),
          ),
        ),
      );
}

// ---------------------------------------------------------------- Karte

class SwissMap extends StatelessWidget {
  final Tour t;
  final LatLng? me;
  final bool aerial, slope, offline;
  final List<LatLng>? route, track;
  final MapController? controller;
  final LatLng? center;
  final double zoom;
  const SwissMap(this.t, {this.me, this.aerial = false, this.slope = false, this.controller, this.center, this.zoom = 13.5, this.offline = false, this.route, this.track, super.key});

  static final _tiles = CachedTileProvider();
  static String layer(String id, String ext) => 'https://wmts.geo.admin.ch/1.0.0/$id/default/current/3857/{z}/{x}/{y}.$ext';

  @override
  Widget build(BuildContext context) {
    final c = center ?? (t.summitPos == null ? t.startPos : LatLng((t.startPos.latitude + t.summitPos!.latitude) / 2, (t.startPos.longitude + t.summitPos!.longitude) / 2));
    return FlutterMap(
      mapController: controller,
      options: MapOptions(initialCenter: c, initialZoom: zoom, minZoom: 8, maxZoom: 18),
      children: [
        TileLayer(urlTemplate: layer(aerial ? 'ch.swisstopo.swissimage' : 'ch.swisstopo.pixelkarte-farbe', 'jpeg'), tileProvider: _tiles, userAgentPackageName: 'ch.skitouren.skitouren', maxNativeZoom: offline && !aerial ? 16 : 18),
        if (slope) Opacity(opacity: .55, child: TileLayer(urlTemplate: layer('ch.swisstopo-karto.hangneigung', 'png'), tileProvider: _tiles, userAgentPackageName: 'ch.skitouren.skitouren', maxNativeZoom: offline ? 16 : 17)),
        TileLayer(urlTemplate: layer('ch.swisstopo-karto.skitouren', 'png'), tileProvider: _tiles, userAgentPackageName: 'ch.skitouren.skitouren', maxNativeZoom: offline ? 16 : 17),
        if ((route?.length ?? 0) > 1 || (track?.length ?? 0) > 1)
          PolylineLayer(polylines: [
            if ((route?.length ?? 0) > 1) Polyline(points: route!, strokeWidth: 6, color: const Color(0xCC1A73E8), borderStrokeWidth: 2, borderColor: Colors.white),
            if ((track?.length ?? 0) > 1) Polyline(points: track!, strokeWidth: 4, color: const Color(0xFFFF6D00)),
          ]),
        MarkerLayer(markers: [
          Marker(point: t.startPos, width: 34, height: 34, child: const CircleAvatar(backgroundColor: glacier, child: Text('S', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800)))),
          if (t.summitPos != null) Marker(point: t.summitPos!, width: 34, height: 34, child: const Icon(Icons.flag, color: red, size: 32)),
          if (me != null) Marker(point: me!, width: 26, height: 26, child: Container(decoration: BoxDecoration(color: const Color(0xFF1A73E8), shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 3)))),
        ]),
        const RichAttributionWidget(attributions: [TextSourceAttribution('swisstopo')]),
      ],
    );
  }
}

// ---------------------------------------------------------------- Tour-Detail

class DetailPage extends StatefulWidget {
  final AppState app;
  final Tour t;
  const DetailPage(this.app, this.t, {super.key});
  @override
  State<DetailPage> createState() => _DetailPageState();
}

class _DetailPageState extends State<DetailPage> {
  Weather? w;
  String? err;
  bool aerial = false, slope = true;
  double? dl; // Download-Fortschritt 0..1

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final t = widget.t;
    try {
      final r = await widget.app.weather.at(t.summitPos ?? t.startPos, elevation: t.summitAlt);
      if (mounted) setState(() { w = r; err = null; });
    } catch (e) {
      if (mounted) setState(() => err = 'Wetterdaten nicht erreichbar');
    }
  }

  Future<void> _importGpx() async {
    final f = await openFile(acceptedTypeGroups: const [XTypeGroup(label: 'GPX', extensions: ['gpx', 'xml'], mimeTypes: ['application/gpx+xml', 'application/xml', 'text/xml', 'application/octet-stream'])]);
    if (f == null || !mounted) return;
    final pts = parseGpx(await f.readAsString());
    if (!mounted) return;
    if (pts.length < 2) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('In der Datei wurde keine Route gefunden.')));
      return;
    }
    final d = const Distance().as(LengthUnit.Meter, pts.first, widget.t.startPos);
    widget.app.setRoute(widget.t.id, pts);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('Route geladen: ${(routeLength(pts) / 1000).toStringAsFixed(1)} km.${d > 1500 ? ' Achtung: Sie beginnt ${(d / 1000).toStringAsFixed(1)} km vom Tourstart entfernt. Ist es die richtige Datei?' : ''}'),
    ));
  }

  Future<void> _download() async {
    final t = widget.t;
    final urls = tileUrls(t.startPos, t.summitPos ?? t.startPos, layers: [
      ('ch.swisstopo.pixelkarte-farbe', 'jpeg', 16),
      ('ch.swisstopo-karto.skitouren', 'png', 16),
      ('ch.swisstopo-karto.hangneigung', 'png', 16),
    ]);
    setState(() => dl = 0);
    final failed = await downloadTiles(urls, (d, n) {
      if (mounted) setState(() => dl = d / n);
    });
    if (!mounted) return;
    setState(() => dl = null);
    if (failed == 0) widget.app.setOffline(t.id, true);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(failed == 0 ? 'Karte gespeichert (${urls.length} Kacheln). Sie geht jetzt auch ohne Netz.' : '$failed von ${urls.length} Kacheln fehlen. Mit WLAN nochmal versuchen.'),
    ));
  }

  /// Spätester sinnvoller Start: Sonnenuntergang minus längste Aufstiegszeit minus 1:30 h für Abfahrt und Reserve.
  DateTime? _latestStart() {
    final sunset = w?.sunset;
    final m = maxMinutes(widget.t.time);
    if (sunset == null || m == 0) return null;
    return sunset.subtract(Duration(minutes: m + 90));
  }

  Future<void> _start() async {
    final labels = [
      'Ich habe das aktuelle Lawinenbulletin gelesen',
      'LVS ist eingeschaltet (Senden) und wir haben den Gruppencheck gemacht',
      'Schaufel und Sonde sind im Rucksack',
      'Handy ist geladen, Notruf Rega 1414 bekannt',
      'Die Tour passt zu unserem Können, zur Gruppe und zum Wetter',
      'Wir haben eine Umkehrzeit abgemacht${_latestStart() == null ? '' : ' (spätester Start ca. ${_hm(_latestStart())})'}',
    ];
    final checks = List.filled(labels.length, false);
    final amp = rateHere(widget.app, widget.t, w);
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(builder: (c, set) {
        return AlertDialog(
          title: const Text('Vor dem Start'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              if (amp.ampel == Ampel.rot || amp.ampel == Ampel.grau)
                Container(
                  padding: const EdgeInsets.all(10),
                  margin: const EdgeInsets.only(bottom: 6),
                  decoration: BoxDecoration(color: ampelColor[amp.ampel]!.withValues(alpha: .15), borderRadius: BorderRadius.circular(8)),
                  child: Text('Lawinen-Ampel ${ampelTitle[amp.ampel]}: ${amp.reasons.first} Überlegt euch gut, ob ihr heute geht.', style: const TextStyle(fontWeight: FontWeight.w700)),
                ),
              for (var i = 0; i < labels.length; i++) CheckboxListTile(dense: true, value: checks[i], title: Text(labels[i]), onChanged: (v) => set(() => checks[i] = v ?? false)),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Abbrechen')),
            FilledButton(onPressed: checks.every((x) => x) ? () => Navigator.pop(c, true) : null, child: const Text('Tour starten')),
          ],
        );
      }),
    );
    if (ok == true && mounted) Navigator.push(context, MaterialPageRoute(builder: (_) => NavPage(widget.app, widget.t)));
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app, t = widget.t;
    return ListenableBuilder(
      listenable: app,
      builder: (context, _) => Scaffold(
        appBar: AppBar(title: Text(t.name), actions: [
          IconButton(icon: Icon(app.saved.contains(t.id) ? Icons.bookmark : Icons.bookmark_border), tooltip: 'Merken', onPressed: () => app.toggleSaved(t.id)),
        ]),
        body: ListView(padding: const EdgeInsets.all(14), children: [
          Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [LevelChip(t.level), Text('SAC ${t.sac}'), Text('Exposition ${t.exposition}')]),
          const SizedBox(height: 10),
          Row(children: [
            _stat('${t.summitAlt} m', 'Gipfel'),
            _stat('${t.startAlt} m', 'Start'),
            _stat('↑ ${t.ascent} m', 'Aufstieg'),
            _stat(t.time, 'Zeit'),
          ]),
          const SizedBox(height: 6),
          Text('Start: ${t.start} · ${app.distanceKm(t.startPos).toStringAsFixed(1)} km Luftlinie von ${app.hereName}'),
          if (t.note.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(t.note, style: const TextStyle(fontWeight: FontWeight.w600))),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: SizedBox(height: 300, child: SwissMap(t, me: app.gps, aerial: aerial, slope: slope, offline: app.offline.contains(t.id), route: app.routes[t.id])),
          ),
          Wrap(spacing: 8, children: [
            FilterChip(label: const Text('Luftbild'), selected: aerial, onSelected: (v) => setState(() => aerial = v)),
            FilterChip(label: const Text('Hangneigung ab 30°'), selected: slope, onSelected: (v) => setState(() => slope = v)),
          ]),
          Text('Rote Linien: Skirouten von swisstopo. Blau: deine Route. S = Start, Fahne = Gipfel.', style: Theme.of(context).textTheme.bodySmall),
          Card(
            child: ListTile(
              leading: const Icon(Icons.route),
              title: Text(app.routes[t.id] == null ? 'Keine eigene Route' : 'Route: ${(routeLength(app.routes[t.id]!) / 1000).toStringAsFixed(1)} km, ${app.routes[t.id]!.length} Punkte'),
              subtitle: const Text('Mit Route warnt die Navigation, wenn du vom Weg abkommst. GPX-Datei laden oder eine Aufzeichnung verwenden.'),
              trailing: PopupMenuButton<String>(
                onSelected: (v) => v == 'gpx' ? _importGpx() : app.setRoute(t.id, null),
                itemBuilder: (_) => [
                  const PopupMenuItem(value: 'gpx', child: Text('GPX-Datei laden')),
                  if (app.routes[t.id] != null) const PopupMenuItem(value: 'del', child: Text('Route löschen')),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          AmpelCard(rateHere(app, t, w)),
          AvalancheCard(app, t.summitPos ?? t.startPos, lo: t.startAlt, hi: t.summitAlt, tour: t),
          WeatherCard(w, 'Wetter am Gipfel (${t.summitAlt} m)', error: err),
          if (_latestStart() != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
              child: Text('Spätester Start heute ca. ${_hm(_latestStart())} (Sonnenuntergang ${_hm(w?.sunset)} minus ${t.time} Aufstieg minus 1:30 h Abfahrt und Reserve). Im Winter lieber viel früher.', style: Theme.of(context).textTheme.bodySmall),
            ),
          const SizedBox(height: 6),
          if (dl != null)
            Column(children: [LinearProgressIndicator(value: dl), Text('Karte wird gespeichert… ${((dl ?? 0) * 100).round()} %')])
          else
            OutlinedButton.icon(
              onPressed: _download,
              icon: Icon(app.offline.contains(t.id) ? Icons.download_done : Icons.download),
              label: Text(app.offline.contains(t.id) ? 'Offline-Karte gespeichert (neu laden)' : 'Karte offline speichern (für Berg ohne Netz)'),
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(46)),
            ),
          const SizedBox(height: 8),
          FilledButton.icon(onPressed: _start, icon: const Icon(Icons.navigation), label: const Text('Tour starten'), style: FilledButton.styleFrom(backgroundColor: red, minimumSize: const Size.fromHeight(50))),
          const SizedBox(height: 8),
          OutlinedButton.icon(onPressed: () => openUrl(t.sacUrl), icon: const Icon(Icons.open_in_new), label: const Text('Routenbeschreibung im SAC-Tourenportal'), style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(46))),
          const SizedBox(height: 8),
          EmergencyCard(app),
        ]),
      ),
    );
  }

  Widget _stat(String v, String l) => Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(v, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)), Text(l, style: Theme.of(context).textTheme.bodySmall)]));
}

// ---------------------------------------------------------------- Navigation

class NavPage extends StatefulWidget {
  final AppState app;
  final Tour t;
  const NavPage(this.app, this.t, {super.key});
  @override
  State<NavPage> createState() => _NavPageState();
}

class _NavPageState extends State<NavPage> {
  final map = MapController();
  StreamSubscription<Position>? sub;
  Position? pos;
  bool follow = true, aerial = false, celebrated = false;
  String? error;
  final started = DateTime.now();
  final rec = <LatLng>[];
  final recAlt = <double>[];
  bool wasOff = false;

  @override
  void initState() {
    super.initState();
    _listen();
  }

  Future<void> _listen() async {
    await widget.app.locate();
    if (widget.app.gpsError != null) {
      setState(() => error = widget.app.gpsError);
      return;
    }
    _subscribe();
  }

  void _subscribe() {
    sub?.cancel();
    sub = Geolocator.getPositionStream(locationSettings: widget.app.gpsSettings).listen((p) {
      setState(() => pos = p);
      final me = LatLng(p.latitude, p.longitude);
      if (p.accuracy <= 40) {
        rec.add(me);
        recAlt.add(p.altitude);
      }
      final route = widget.app.routes[widget.t.id];
      if (route != null) {
        final o = checkRoute(me, route);
        final off = o != null && o.meters > math.max(50, p.accuracy);
        if (off && !wasOff) HapticFeedback.heavyImpact();
        wasOff = off;
      }
      if (follow) map.move(me, map.camera.zoom);
      final s = widget.t.summitPos;
      if (s != null && !celebrated && const Distance().as(LengthUnit.Meter, me, s) < 80) {
        celebrated = true;
        final mins = DateTime.now().difference(started).inMinutes;
        _celebrate(widget.app.addSummit(widget.t, mins), mins);
      }
    }, onError: (e) => setState(() => error = '$e'));
  }

  void _celebrate(List<Achievement> fresh, int mins) => showDialog(
        context: context,
        builder: (c) => AlertDialog(
          icon: const Icon(Icons.emoji_events, size: 48, color: Color(0xFFFFB300)),
          title: const Text('Glückwunsch!'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('Du hast den Gipfel ${widget.t.name} (${widget.t.summitAlt} m) erreicht, Aufstieg ${mins ~/ 60}:${(mins % 60).toString().padLeft(2, '0')} h. Er steht jetzt in deinem Tourenbuch. Plane die Abfahrt sorgfältig.'),
            if (fresh.isNotEmpty) ...[
              const SizedBox(height: 12),
              const Text('Neue Abzeichen:', style: TextStyle(fontWeight: FontWeight.w800)),
              const SizedBox(height: 6),
              Wrap(spacing: 8, runSpacing: 8, children: [for (final a in fresh) AchievementBadge(a, true)]),
            ],
          ]),
          actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('Danke'))],
        ),
      );

  Future<void> _finish() async {
    final app = widget.app, t = widget.t;
    if (rec.length < 10) {
      Navigator.pop(context);
      return;
    }
    final track = Track(t.id, started, DateTime.now(), List.of(rec), List.of(recAlt));
    var asRoute = app.routes[t.id] == null;
    final r = await showDialog<String>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: const Text('Tour beenden'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Aufgezeichnet: ${track.km.toStringAsFixed(1)} km, ca. ${track.gain} Hm, ${_dur(track.end.difference(track.start))}.'),
            CheckboxListTile(contentPadding: EdgeInsets.zero, value: asRoute, title: const Text('Als Route für diese Tour verwenden'), onChanged: (v) => set(() => asRoute = v ?? false)),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, 'weiter'), child: const Text('Weiter navigieren')),
            TextButton(onPressed: () => Navigator.pop(c, 'nein'), child: const Text('Nicht speichern')),
            FilledButton(onPressed: () => Navigator.pop(c, 'ja'), child: const Text('Speichern')),
          ],
        ),
      ),
    );
    if (r == null || r == 'weiter' || !mounted) return;
    if (r == 'ja') {
      app.addTrack(track);
      if (asRoute) app.setRoute(t.id, track.pts);
    }
    if (mounted) Navigator.pop(context);
  }

  @override
  void dispose() {
    sub?.cancel();
    super.dispose();
  }

  static const _dirs = ['Norden', 'Nordosten', 'Osten', 'Südosten', 'Süden', 'Südwesten', 'Westen', 'Nordwesten'];

  @override
  Widget build(BuildContext context) {
    final t = widget.t;
    final me = pos == null ? null : LatLng(pos!.latitude, pos!.longitude);
    final target = t.summitPos;
    String msg;
    String sub2 = '';
    var offRoute = false;
    if (error != null) {
      msg = 'GPS nicht verfügbar: $error';
    } else if (me == null) {
      msg = 'Suche GPS-Signal…';
    } else if (widget.app.routes[t.id] != null && (checkRoute(me, widget.app.routes[t.id]!)?.meters ?? 0) > math.max(50, pos!.accuracy)) {
      final o = checkRoute(me, widget.app.routes[t.id]!)!;
      final b = (const Distance().bearing(me, o.nearest) + 360) % 360;
      offRoute = true;
      msg = 'Du bist ${o.meters.round()} m neben der Route!';
      sub2 = 'Geh Richtung ${_dirs[((b + 22.5) % 360 ~/ 45)]} zurück zur blauen Linie. Im steilen Gelände vorsichtig queren.';
    } else if (target == null) {
      msg = widget.app.routes[t.id] != null ? 'Du bist auf der Route' : 'Folge der roten Skiroute auf der Karte';
      sub2 = 'Für diesen Gipfel sind keine Koordinaten hinterlegt';
    } else {
      final d = const Distance().as(LengthUnit.Meter, me, target);
      final b = (const Distance().bearing(me, target) + 360) % 360;
      final up = t.summitAlt - (pos!.altitude);
      msg = 'Gipfel ${d >= 1000 ? '${(d / 1000).toStringAsFixed(1)} km' : '${d.round()} m'} Richtung ${_dirs[((b + 22.5) % 360 ~/ 45)]}';
      final o = widget.app.routes[t.id] == null ? null : checkRoute(me, widget.app.routes[t.id]!);
      sub2 = '${o != null ? 'Auf der Route, ${(o.doneFraction * 100).round()} % geschafft. ' : 'Luftlinie. Folge der roten Skiroute, nicht der Luftlinie.'}${pos!.altitude > 0 ? ' Noch ca. ${math.max(0, up).round()} Hm (GPS-Höhe, ungenau).' : ''}';
    }
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _finish();
      },
      child: Scaffold(
      body: Stack(children: [
        SwissMap(t, me: me, aerial: aerial, slope: true, controller: map, center: t.startPos, zoom: 15, offline: widget.app.offline.contains(t.id), route: widget.app.routes[t.id], track: rec),
        SafeArea(
          child: Column(children: [
            Card(
              color: offRoute ? const Color(0xFFB71C1C) : glacier,
              margin: const EdgeInsets.all(10),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(msg, style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700)),
                  if (sub2.isNotEmpty) Text(sub2, style: const TextStyle(color: Colors.white70, fontSize: 13)),
                  if (pos != null) Text('GPS-Genauigkeit ±${pos!.accuracy.round()} m · Aufzeichnung ${(routeLength(rec) / 1000).toStringAsFixed(1)} km${widget.app.saver ? ' · Akku-Sparmodus' : ''}', style: const TextStyle(color: Colors.white70, fontSize: 13)),
                ]),
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: Padding(
                padding: const EdgeInsets.only(right: 10),
                child: Column(children: [
                  FloatingActionButton.small(heroTag: 'f', onPressed: () => setState(() { follow = true; if (me != null) map.move(me, 16); }), child: Icon(follow ? Icons.gps_fixed : Icons.gps_not_fixed)),
                  FloatingActionButton.small(heroTag: 'a', onPressed: () => setState(() => aerial = !aerial), child: Icon(aerial ? Icons.map : Icons.satellite_alt)),
                  FloatingActionButton.small(
                    heroTag: 'b',
                    tooltip: 'Akku-Sparmodus',
                    backgroundColor: widget.app.saver ? const Color(0xFF2E9E44) : null,
                    onPressed: () {
                      widget.app.setSaver(!widget.app.saver);
                      _subscribe();
                      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(widget.app.saver ? 'Akku-Sparmodus an: GPS seltener (alle 15 s / 20 m). Warnung vom Weg kommt etwas später.' : 'Akku-Sparmodus aus: GPS genau.')));
                      setState(() {});
                    },
                    child: const Icon(Icons.battery_saver),
                  ),
                ]),
              ),
            ),
            const Spacer(),
            Card(
              margin: const EdgeInsets.all(10),
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Row(children: [
                  Expanded(child: Text('${t.name} · SAC ${t.sac}', style: const TextStyle(fontWeight: FontWeight.w700))),
                  TextButton.icon(
                    onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => EmergencyPage(widget.app, pos: pos))),
                    icon: const Icon(Icons.emergency, color: red),
                    label: const Text('SOS', style: TextStyle(color: red, fontWeight: FontWeight.w800)),
                  ),
                  FilledButton(style: FilledButton.styleFrom(backgroundColor: red), onPressed: _finish, child: const Text('Beenden')),
                ]),
              ),
            ),
          ]),
        ),
      ]),
    ),
    );
  }
}

// ---------------------------------------------------------------- Notfall

class EmergencyPage extends StatefulWidget {
  final AppState app;
  final Position? pos;
  const EmergencyPage(this.app, {this.pos, super.key});
  @override
  State<EmergencyPage> createState() => _EmergencyPageState();
}

class _EmergencyPageState extends State<EmergencyPage> {
  Position? pos;
  String? error;

  @override
  void initState() {
    super.initState();
    pos = widget.pos;
    _locate();
  }

  Future<void> _locate() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) throw 'Standortdienst ist ausgeschaltet';
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
      if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) throw 'Kein Zugriff auf den Standort';
      final p = await Geolocator.getCurrentPosition(locationSettings: const LocationSettings(accuracy: LocationAccuracy.best, timeLimit: Duration(seconds: 30)));
      if (mounted) setState(() { pos = p; error = null; });
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }

  String _text() {
    final p = pos;
    if (p == null) return 'NOTFALL Skitour. Standort unbekannt.';
    return 'NOTFALL Skitour. Mein Standort: LV95 ${fmtLv95(p.latitude, p.longitude)}, '
        'WGS84 ${p.latitude.toStringAsFixed(5)}, ${p.longitude.toStringAsFixed(5)}, '
        'Höhe ca. ${p.altitude.round()} m, Genauigkeit ±${p.accuracy.round()} m. '
        '${widget.app.group.isEmpty ? '' : 'Gruppe: ${widget.app.group.join(', ')}. '}'
        'Karte: https://map.geo.admin.ch/?swisssearch=${p.latitude.toStringAsFixed(5)},${p.longitude.toStringAsFixed(5)}';
  }

  Future<void> _sms() async {
    final n = widget.app.sosNumber.replaceAll(' ', '');
    await launchUrl(Uri.parse('sms:$n?body=${Uri.encodeComponent(_text())}'));
  }

  @override
  Widget build(BuildContext context) {
    final p = pos;
    const big = TextStyle(fontSize: 22, fontWeight: FontWeight.w800);
    return Scaffold(
      appBar: AppBar(title: const Text('Notfall'), backgroundColor: red, foregroundColor: Colors.white),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        FilledButton.icon(
          onPressed: () => launchUrl(Uri.parse('tel:1414')),
          icon: const Icon(Icons.call, size: 28),
          label: const Text('Rega 1414 anrufen', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
          style: FilledButton.styleFrom(backgroundColor: red, minimumSize: const Size.fromHeight(64)),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: () => launchUrl(Uri.parse('tel:112')),
          icon: const Icon(Icons.call),
          label: const Text('Euronotruf 112 (wenn Rega nicht geht)'),
          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
        ),
        const SizedBox(height: 18),
        const Text('Dein Standort (der Rega vorlesen)', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
        const SizedBox(height: 6),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: p == null
                ? Text(error == null ? 'Suche GPS-Signal…' : 'GPS: $error')
                : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('Schweizer Koordinaten (LV95)'),
                    SelectableText(fmtLv95(p.latitude, p.longitude), style: big),
                    const SizedBox(height: 8),
                    const Text('GPS (WGS84)'),
                    SelectableText('${p.latitude.toStringAsFixed(5)}, ${p.longitude.toStringAsFixed(5)}', style: big),
                    const SizedBox(height: 8),
                    Text('Höhe ca. ${p.altitude.round()} m · Genauigkeit ±${p.accuracy.round()} m · ${_hm(p.timestamp.toLocal())}'),
                  ]),
          ),
        ),
        TextButton.icon(onPressed: _locate, icon: const Icon(Icons.my_location), label: const Text('Standort neu bestimmen')),
        const SizedBox(height: 10),
        FilledButton.icon(
          onPressed: _sms,
          icon: const Icon(Icons.sms),
          label: Text(widget.app.sosNumber.isEmpty ? 'Standort per SMS senden' : 'SMS an Notfallkontakt ${widget.app.sosNumber}'),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
        ),
        if (widget.app.sosNumber.isEmpty)
          const Padding(padding: EdgeInsets.only(top: 4), child: Text('Tipp: Im Profil einen Notfallkontakt eintragen.')),
        const SizedBox(height: 18),
        const Text('Bei einem Lawinenunfall', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
        const Text('1. Unfallstelle beobachten, eigene Sicherheit beachten.\n2. Alarmieren (Rega 1414), wenn genug Leute da sind sofort, sonst zuerst suchen.\n3. Alle LVS auf Suchen stellen, Verschüttete orten, sondieren, schaufeln.\n4. Erste Hilfe, warm halten.'),
        const SizedBox(height: 8),
        Text('Tipp: Die offizielle App «Rega» sendet deinen Standort beim Alarm automatisch.', style: Theme.of(context).textTheme.bodySmall),
      ]),
    );
  }
}

// ---------------------------------------------------------------- Aufzeichnung ansehen

class TrackPage extends StatelessWidget {
  final AppState app;
  final Track tr;
  const TrackPage(this.app, this.tr, {super.key});
  @override
  Widget build(BuildContext context) {
    final t = tours.where((x) => x.id == tr.tourId).firstOrNull;
    final c = tr.pts.isEmpty ? null : tr.pts[tr.pts.length ~/ 2];
    return Scaffold(
      appBar: AppBar(title: Text(t?.name ?? 'Aufzeichnung'), actions: [
        IconButton(
          icon: const Icon(Icons.delete_outline),
          tooltip: 'Löschen',
          onPressed: () {
            app.removeTrack(tr);
            Navigator.pop(context);
          },
        ),
      ]),
      body: ListView(padding: const EdgeInsets.all(14), children: [
        Text('${_date(tr.start)} ${_hm(tr.start)} bis ${_hm(tr.end)} · ${tr.km.toStringAsFixed(1)} km · ca. ${tr.gain} Hm (GPS-Höhe, ungenau)'),
        const SizedBox(height: 10),
        if (t != null)
          ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: SizedBox(height: 380, child: SwissMap(t, track: tr.pts, center: c, zoom: 14)),
          ),
        const SizedBox(height: 10),
        if (t != null)
          FilledButton.icon(
            onPressed: () {
              app.setRoute(t.id, tr.pts);
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Als Route gespeichert. Die Navigation warnt jetzt, wenn du davon abkommst.')));
            },
            icon: const Icon(Icons.route),
            label: const Text('Als Route für diese Tour verwenden'),
          ),
      ]),
    );
  }
}
