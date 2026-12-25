import 'package:latlong2/latlong.dart';

/// Schwierigkeit für die App, abgeleitet aus der SAC-Skala:
/// leicht = L bis WS, mittel = WS+ bis ZS, schwer = ZS+ und mehr.
enum Level { leicht, mittel, schwer }

class Tour {
  final String id, name, start, time, sac, exposition, sacUrl, note;
  final int startAlt, summitAlt, ascent;
  final Level level;
  final LatLng startPos;
  final LatLng? summitPos;
  const Tour({
    required this.id,
    required this.name,
    required this.start,
    required this.startAlt,
    required this.summitAlt,
    required this.ascent,
    required this.time,
    required this.sac,
    required this.level,
    required this.exposition,
    required this.startPos,
    required this.summitPos,
    required this.sacUrl,
    this.note = '',
  });
}

const _sac = 'https://www.sac-cas.ch/en/huts-and-tours/sac-route-portal/';
const _weglosen = LatLng(47.0196, 8.8084);
const _bisisthal = LatLng(46.9382, 8.8352);
const _lidernen = LatLng(46.9352, 8.6926);
const _lidNote =
    'Zustieg zur Lidernenhütte mit der Luftseilbahn Chäppeliberg. Betrieb vorher prüfen.';

/// Tourdaten aus dem SAC-Tourenportal (abgerufen 27.11.2026).
/// Startkoordinaten aus den SAC-Seiten, Gipfelkoordinaten aus der
/// swisstopo-Ortsnamensuche. Vor Veröffentlichung Erlaubnis beim SAC einholen.
const tours = <Tour>[
  Tour(id: 'wildspitz', name: 'Wildspitz (Rossberg)', start: 'Sattel-Ägeri, Bahnhof', startAlt: 769, summitAlt: 1579, ascent: 900, time: '2:30–3 h', sac: 'WS', level: Level.leicht, exposition: 'N, SO', startPos: LatLng(47.0802, 8.6279), summitPos: LatLng(47.0840, 8.5770), sacUrl: '${_sac}wildspitz-rossberg-4050/ski-touring/from-sattel-1319'),
  Tour(id: 'hochstuckli', name: 'Hochstuckli', start: 'Biberegg, Bahnhof', startAlt: 931, summitAlt: 1565, ascent: 630, time: '2–2:30 h', sac: 'WS-', level: Level.leicht, exposition: 'NO', startPos: LatLng(47.0935, 8.6693), summitPos: LatLng(47.0582, 8.6702), sacUrl: '${_sac}hochstuckli-3390/ski-touring/from-biberegg-rothenthurm-to-schwyz-1324'),
  Tour(id: 'furggelen', name: 'Furggelenstock', start: 'Brunni, Bushaltestelle', startAlt: 1089, summitAlt: 1655, ascent: 570, time: '1:30–2 h', sac: 'L', level: Level.leicht, exposition: 'N, W', startPos: LatLng(47.0460, 8.7064), summitPos: LatLng(47.0385, 8.7329), sacUrl: '${_sac}furggelenstock-8005/ski-touring/from-brunni-1318'),
  Tour(id: 'roggen', name: 'Roggenstock', start: 'Oberiberg, Tschalun', startAlt: 1068, summitAlt: 1776, ascent: 710, time: '2–2:30 h', sac: 'WS+', level: Level.mittel, exposition: 'W, NW', startPos: LatLng(47.0372, 8.7772), summitPos: LatLng(47.0233, 8.7897), sacUrl: '${_sac}roggenstock-4067/ski-touring/from-tschalun-oberiberg-1335'),
  Tour(id: 'huser', name: 'Huser Stock', start: 'Stoos, Bergstation', startAlt: 1300, summitAlt: 1904, ascent: 600, time: '1:30–2 h', sac: 'WS', level: Level.leicht, exposition: 'N, NO', startPos: LatLng(46.9781, 8.6676), summitPos: LatLng(46.9620, 8.6502), sacUrl: '${_sac}huser-stock-4131/ski-touring/from-stoos-1782'),
  Tour(id: 'ruetistein', name: 'Rütistein', start: 'Weglosen, Talstation Hoch-Ybrig', startAlt: 1036, summitAlt: 2025, ascent: 990, time: '2:30–3 h', sac: 'WS-', level: Level.leicht, exposition: 'W', startPos: _weglosen, summitPos: LatLng(47.0138, 8.8397), sacUrl: '${_sac}ruetistein-6283/ski-touring/from-weglosen-1333'),
  Tour(id: 'biet', name: 'Biet', start: 'Weglosen, Talstation Hoch-Ybrig', startAlt: 1036, summitAlt: 1965, ascent: 930, time: '3–3:30 h', sac: 'WS-', level: Level.leicht, exposition: 'SO, S, W', startPos: _weglosen, summitPos: null, sacUrl: '${_sac}biet-piet-ybrig-4164/ski-touring/from-weglosen-1754'),
  Tour(id: 'forst', name: 'Forstberg', start: 'Weglosen, Talstation Hoch-Ybrig', startAlt: 1036, summitAlt: 2215, ascent: 1180, time: '3–3:30 h', sac: 'S-', level: Level.schwer, exposition: 'NO, NW', startPos: _weglosen, summitPos: LatLng(47.0009, 8.8237), sacUrl: '${_sac}forstberg-6201/ski-touring/'),
  Tour(id: 'firsthoereli', name: 'Firsthöreli', start: 'Schwarzenbach (Bisisthal)', startAlt: 955, summitAlt: 2128, ascent: 1180, time: '3–3:30 h', sac: 'WS', level: Level.leicht, exposition: 'NO', startPos: _bisisthal, summitPos: LatLng(46.9272, 8.7907), sacUrl: '${_sac}firsthoereli-6243/ski-touring/from-schwarzenbach-bisistal-1784'),
  Tour(id: 'wasserberg', name: 'Wasserbergfirst', start: 'Schwarzenbach (Bisisthal)', startAlt: 970, summitAlt: 2340, ascent: 1370, time: '3:30–4 h', sac: 'S-', level: Level.schwer, exposition: 'NO, SO, S', startPos: _bisisthal, summitPos: LatLng(46.9395, 8.7890), sacUrl: '${_sac}wasserbergfirst-2185/ski-touring/'),
  Tour(id: 'ross', name: 'Rossstock', start: 'Lidernenhütte SAC', startAlt: 1727, summitAlt: 2460, ascent: 750, time: 'ca. 2 h', sac: 'WS', level: Level.leicht, exposition: 'NW', startPos: _lidernen, summitPos: LatLng(46.9172, 8.7078), sacUrl: '${_sac}rossstock-sz-1567/ski-touring/von-der-lidernenhuette-sac-1345', note: _lidNote),
  Tour(id: 'chaiser', name: 'Chaiserstock', start: 'Lidernenhütte SAC', startAlt: 1727, summitAlt: 2514, ascent: 790, time: '2:30–3 h', sac: 'ZS', level: Level.mittel, exposition: 'W, NW', startPos: _lidernen, summitPos: LatLng(46.9284, 8.7286), sacUrl: '${_sac}chaiserstock-lidernen-331/ski-touring', note: _lidNote),
  // Glarnerland (SAC-Tourenportal, abgerufen 25.12.2026)
  Tour(id: 'schilt', name: 'Schilt (GL)', start: 'Fronalp (Mollis), Skilift Schilt', startAlt: 1583, summitAlt: 2298, ascent: 720, time: '2 h', sac: 'WS', level: Level.leicht, exposition: 'N, NO, NW', startPos: LatLng(47.0653, 9.0980), summitPos: LatLng(47.0443, 9.1123), sacUrl: '${_sac}schilt-gl-1710/ski-touring/from-fronalp-mollis-summit-station-of-a-ski-lift-2634', note: 'Bus auf Bestellung ab Bahnhof Näfels-Mollis zum Parkplatz Chängel (079 693 49 49). Abfahrt nach Mollis nur bei genug Schnee.'),
  Tour(id: 'leuggel', name: 'Leuggelstock', start: 'Brunnenberg, Bergstation Seilbahn (Luchsingen)', startAlt: 1095, summitAlt: 1726, ascent: 660, time: '1:45 h', sac: 'WS-', level: Level.leicht, exposition: 'S, SW', startPos: LatLng(46.9700, 9.0227), summitPos: LatLng(46.9901, 9.0326), sacUrl: '${_sac}leuggelstock-7667/ski-touring/from-brunnenberg-summit-station-of-the-aerial-cableway-2638', note: 'Seilbahn Luchsingen–Brunnenberg fährt im Winter nur zu wenigen Zeiten (058 611 80 80).'),
  Tour(id: 'eggstock', name: 'Hinterer Eggstock', start: 'Ortstockhaus (Braunwald)', startAlt: 1772, summitAlt: 2434, ascent: 700, time: '2:30 h', sac: 'WS+', level: Level.mittel, exposition: 'SO, S', startPos: LatLng(46.9481, 8.9766), summitPos: LatLng(46.9598, 8.9708), sacUrl: '${_sac}hinterer-eggstock-550/ski-touring/from-ortstockhaus-2639', note: 'Drei kurze Steilstufen zwischen P. 1935 und P. 2148. Gipfelaufschwung steil, oft ist der Grat bei P. 2367 das Ziel.'),
];

/// Ersatz-Standorte, falls GPS nicht verfügbar ist (swisstopo-Ortsnamensuche).
const places = <String, LatLng>{
  'Schwyz': LatLng(47.0258, 8.6557),
  'Oberiberg': LatLng(47.0388, 8.7796),
  'Muotathal': LatLng(46.9739, 8.7622),
  'Alpthal': LatLng(47.0699, 8.7149),
  'Sattel': LatLng(47.0817, 8.6274),
  'Glarus': LatLng(47.0424, 9.0645),
  'Braunwald': LatLng(46.9413, 9.0000),
};
