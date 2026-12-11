import 'dart:async';
import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart' hide Path;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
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
    notifyListeners();
    if (useGps) await locate();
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
    } catch (e) {
      slfError = 'Lawinenbulletin nicht erreichbar';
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
  void addBadge(String id) { badges.putIfAbsent(id, () => _date(DateTime.now())); _save(); notifyListeners(); }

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
String _date(DateTime d) => '${d.day}.${d.month}.${d.year}';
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
  @override
  Widget build(BuildContext context) {
    final app = widget.app;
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
        decoration: BoxDecoration(color: levelColor[l], borderRadius: BorderRadius.circular(5), border: Border.all(color: Colors.white24)),
        child: Text(levelName[l]!, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13)),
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
          trailing: Text('${app.distanceKm(t.startPos).toStringAsFixed(1)} km', style: const TextStyle(fontWeight: FontWeight.w700)),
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
  const WeatherCard(this.w, this.title, {this.error, super.key});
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
            const SizedBox(height: 4),
            Text('Neuschnee heute/gestern · MeteoSchweiz ICON-CH via Open-Meteo · ${_hm(w!.fetchedAt)}', style: small?.copyWith(fontSize: 11)),
          ],
        ]),
      ),
    );
  }
}

class EmergencyCard extends StatelessWidget {
  const EmergencyCard({super.key});
  @override
  Widget build(BuildContext context) => Card(
        child: ListTile(
          leading: const Icon(Icons.emergency, color: red),
          title: const Text('Notruf Rega 1414 · Euronotruf 112'),
          onTap: () => launchUrl(Uri.parse('tel:1414')),
        ),
      );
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
        WeatherCard(app.hereWeather, 'Wetter bei ${app.hereName}', error: app.weatherError),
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
        const EmergencyCard(),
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
  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final l = app.nearTours().where((t) => (filter == null || t.level == filter) && t.name.toLowerCase().contains(q.toLowerCase())).toList();
    return ListView(padding: const EdgeInsets.all(14), children: [
      const Text('Touren', style: TextStyle(fontSize: 30, fontWeight: FontWeight.w800)),
      const SizedBox(height: 8),
      LocationBar(app),
      TextField(decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Tour suchen', border: OutlineInputBorder()), onChanged: (v) => setState(() => q = v)),
      const SizedBox(height: 8),
      Wrap(spacing: 6, children: [
        ChoiceChip(label: const Text('Alle'), selected: filter == null, onSelected: (_) => setState(() => filter = null)),
        for (final lv in Level.values) ChoiceChip(label: Text(levelName[lv]!), selected: filter == lv, onSelected: (_) => setState(() => filter = lv)),
      ]),
      const SizedBox(height: 6),
      Text('${l.length} Touren · Leicht = SAC L bis WS, Mittel = WS+ bis ZS, Schwer = ZS+ und mehr', style: Theme.of(context).textTheme.bodySmall),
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
    return ListView(padding: const EdgeInsets.all(14), children: [
      const Text('Profil', style: TextStyle(fontSize: 30, fontWeight: FontWeight.w800)),
      const SizedBox(height: 12),
      Text('Gipfel-Abzeichen (${done.length})', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17)),
      const SizedBox(height: 6),
      if (done.isEmpty) const Text('Noch keine Abzeichen. Erreiche einen Gipfel mit der Navigation.'),
      Wrap(spacing: 8, runSpacing: 8, children: [for (final t in done) Badge(t, app.badges[t.id]!)]),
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
      const Text('Quellen', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 17)),
      const Text('Lawinenbulletin: WSL-Institut für Schnee- und Lawinenforschung SLF (CC BY 4.0). Wetter: Modelle von MeteoSchweiz über Open-Meteo. Karten: swisstopo. Tourdaten: SAC-Tourenportal. Die App ersetzt nie das eigene Lesen des Bulletins und die Beurteilung vor Ort.'),
      TextButton(onPressed: () => openUrl('https://www.slf.ch'), child: const Text('www.slf.ch')),
    ]);
  }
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
                decoration: BoxDecoration(shape: BoxShape.circle, color: levelColor[t.level], border: Border.all(color: const Color(0xFFFFD400), width: 5)),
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
  final bool aerial, slope;
  final MapController? controller;
  final LatLng? center;
  final double zoom;
  const SwissMap(this.t, {this.me, this.aerial = false, this.slope = false, this.controller, this.center, this.zoom = 13.5, super.key});

  static String layer(String id, String ext) => 'https://wmts.geo.admin.ch/1.0.0/$id/default/current/3857/{z}/{x}/{y}.$ext';

  @override
  Widget build(BuildContext context) {
    final c = center ?? (t.summitPos == null ? t.startPos : LatLng((t.startPos.latitude + t.summitPos!.latitude) / 2, (t.startPos.longitude + t.summitPos!.longitude) / 2));
    return FlutterMap(
      mapController: controller,
      options: MapOptions(initialCenter: c, initialZoom: zoom, minZoom: 8, maxZoom: 18),
      children: [
        TileLayer(urlTemplate: layer(aerial ? 'ch.swisstopo.swissimage' : 'ch.swisstopo.pixelkarte-farbe', 'jpeg'), userAgentPackageName: 'ch.skitouren.skitouren', maxNativeZoom: 18),
        if (slope) Opacity(opacity: .55, child: TileLayer(urlTemplate: layer('ch.swisstopo-karto.hangneigung', 'png'), userAgentPackageName: 'ch.skitouren.skitouren', maxNativeZoom: 17)),
        TileLayer(urlTemplate: layer('ch.swisstopo-karto.skitouren', 'png'), userAgentPackageName: 'ch.skitouren.skitouren', maxNativeZoom: 17),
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

  Future<void> _start() async {
    final checks = [false, false, false];
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(builder: (c, set) {
        const labels = ['Ich habe das aktuelle Lawinenbulletin gelesen', 'LVS, Schaufel und Sonde dabei und getestet', 'Die Tour passt zu meinem Können und zum Wetter'];
        return AlertDialog(
          title: const Text('Vor dem Start'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            for (var i = 0; i < 3; i++) CheckboxListTile(value: checks[i], title: Text(labels[i]), onChanged: (v) => set(() => checks[i] = v ?? false)),
          ]),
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
            child: SizedBox(height: 300, child: SwissMap(t, me: app.gps, aerial: aerial, slope: slope)),
          ),
          Wrap(spacing: 8, children: [
            FilterChip(label: const Text('Luftbild'), selected: aerial, onSelected: (v) => setState(() => aerial = v)),
            FilterChip(label: const Text('Hangneigung ab 30°'), selected: slope, onSelected: (v) => setState(() => slope = v)),
          ]),
          Text('Rote Linien: Skirouten von swisstopo. S = Start, Fahne = Gipfel.', style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 8),
          AvalancheCard(app, t.summitPos ?? t.startPos, lo: t.startAlt, hi: t.summitAlt, tour: t),
          WeatherCard(w, 'Wetter am Gipfel (${t.summitAlt} m)', error: err),
          const SizedBox(height: 8),
          FilledButton.icon(onPressed: _start, icon: const Icon(Icons.navigation), label: const Text('Tour starten'), style: FilledButton.styleFrom(backgroundColor: red, minimumSize: const Size.fromHeight(50))),
          const SizedBox(height: 8),
          OutlinedButton.icon(onPressed: () => openUrl(t.sacUrl), icon: const Icon(Icons.open_in_new), label: const Text('Routenbeschreibung im SAC-Tourenportal'), style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(46))),
          const SizedBox(height: 8),
          const EmergencyCard(),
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
    sub = Geolocator.getPositionStream(locationSettings: const LocationSettings(accuracy: LocationAccuracy.best, distanceFilter: 3)).listen((p) {
      setState(() => pos = p);
      final me = LatLng(p.latitude, p.longitude);
      if (follow) map.move(me, map.camera.zoom);
      final s = widget.t.summitPos;
      if (s != null && !celebrated && const Distance().as(LengthUnit.Meter, me, s) < 80) {
        celebrated = true;
        widget.app.addBadge(widget.t.id);
        _celebrate();
      }
    }, onError: (e) => setState(() => error = '$e'));
  }

  void _celebrate() => showDialog(
        context: context,
        builder: (c) => AlertDialog(
          icon: const Icon(Icons.emoji_events, size: 48, color: Color(0xFFFFB300)),
          title: const Text('Glückwunsch!'),
          content: Text('Du hast den Gipfel ${widget.t.name} (${widget.t.summitAlt} m) erreicht. Das Abzeichen ist in deinem Profil. Plane die Abfahrt sorgfältig.'),
          actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('Danke'))],
        ),
      );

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
    if (error != null) {
      msg = 'GPS nicht verfügbar: $error';
    } else if (me == null) {
      msg = 'Suche GPS-Signal…';
    } else if (target == null) {
      msg = 'Folge der roten Skiroute auf der Karte';
      sub2 = 'Für diesen Gipfel sind keine Koordinaten hinterlegt';
    } else {
      final d = const Distance().as(LengthUnit.Meter, me, target);
      final b = (const Distance().bearing(me, target) + 360) % 360;
      final up = t.summitAlt - (pos!.altitude);
      msg = 'Gipfel ${d >= 1000 ? '${(d / 1000).toStringAsFixed(1)} km' : '${d.round()} m'} Richtung ${_dirs[((b + 22.5) % 360 ~/ 45)]}';
      sub2 = 'Luftlinie. Folge der roten Skiroute, nicht der Luftlinie.${pos!.altitude > 0 ? ' Noch ca. ${math.max(0, up).round()} Hm (GPS-Höhe, ungenau).' : ''}';
    }
    return Scaffold(
      body: Stack(children: [
        SwissMap(t, me: me, aerial: aerial, slope: true, controller: map, center: t.startPos, zoom: 15),
        SafeArea(
          child: Column(children: [
            Card(
              color: glacier,
              margin: const EdgeInsets.all(10),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(msg, style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700)),
                  if (sub2.isNotEmpty) Text(sub2, style: const TextStyle(color: Colors.white70, fontSize: 13)),
                  if (pos != null) Text('GPS-Genauigkeit ±${pos!.accuracy.round()} m', style: const TextStyle(color: Colors.white70, fontSize: 13)),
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
                  TextButton(onPressed: () => launchUrl(Uri.parse('tel:1414')), child: const Text('Rega 1414')),
                  FilledButton(style: FilledButton.styleFrom(backgroundColor: red), onPressed: () => Navigator.pop(context), child: const Text('Beenden')),
                ]),
              ),
            ),
          ]),
        ),
      ]),
    );
  }
}
