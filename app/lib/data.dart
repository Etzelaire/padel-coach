// Data models, metrics and storage.
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

const sports = ['padel', 'tennis'];
const sportLabel = {'padel': 'Padel', 'tennis': 'Tennis'};

const padelStrokes = [
  'Serve', 'Forehand drive', 'Backhand drive', 'Forehand volley', 'Backhand volley',
  'Forehand lob', 'Backhand lob', 'Bandeja', 'Vibora', 'Flat smash', 'Kick smash (x3/x4)',
  'Rulo', 'Gancho', 'Bajada', 'Chiquita', 'Drop shot', 'Back wall forehand',
  'Back wall backhand', 'Double wall', 'Contrapared',
];

const tennisStrokes = [
  'Serve (flat)', 'Serve (slice)', 'Serve (kick)', 'Forehand', 'Backhand one-handed',
  'Backhand two-handed', 'Forehand slice', 'Backhand slice', 'Forehand volley',
  'Backhand volley', 'Half volley', 'Drop shot', 'Lob', 'Overhead smash', 'Return of serve',
];

List<String> strokesFor(String sport) => sport == 'tennis' ? tennisStrokes : padelStrokes;

/// Padel strokes keep their plain name, so data saved before tennis was added still
/// matches. Tennis strokes are saved as "tennis:<name>".
String strokeKey(String sport, String name) => sport == 'padel' ? name : '$sport:$name';
String strokeName(String key) {
  final i = key.indexOf(':');
  return i < 0 ? key : key.substring(i + 1);
}

String sportOf(String key) {
  final i = key.indexOf(':');
  return i < 0 ? 'padel' : key.substring(0, i);
}

List<String> strokeKeys(String sport) => [
      for (final n in strokesFor(sport)) strokeKey(sport, n),
    ];

/// Hand and forearm speeds can be shown as deg/s or as turns per second (360 deg/s = 1).
final speedInTurns = ValueNotifier<bool>(false);

/// Standard gravity. The stick measures acceleration in g; the app shows m/s².
const gravity = 9.80665;

/// key, label, unit
const metricInfo = [
  ['peakForearm', 'Peak forearm turn speed', 'deg/s'],
  ['peakHand', 'Peak hand turn speed', 'deg/s'],
  ['wristGain', 'Hand minus forearm peak', 'deg/s'],
  ['peakPronation', 'Peak twist speed', 'deg/s'],
  ['snapMs', 'Snap timing from contact', 'ms'],
  ['peakHandMs', 'Fastest hand from contact', 'ms'],
  ['speedAtContact', 'Hand speed at contact', 'deg/s'],
  ['forwardMs', 'Forward swing time', 'ms'],
  ['followMs', 'Follow-through time', 'ms'],
  ['swingMs', 'Forward plus follow-through', 'ms'],
  ['flexAt', 'Bend at contact', 'deg'],
  ['devAt', 'Side tilt at contact', 'deg'],
  ['rotAt', 'Twist at contact', 'deg'],
  ['flexRange', 'Bend range', 'deg'],
  ['devRange', 'Side tilt range', 'deg'],
  ['rotRange', 'Twist range', 'deg'],
  ['elevationAt', 'Forearm elevation at contact', 'deg'],
  ['impactMs2', 'Impact shock (peak acceleration)', 'm/s²'],
];

String metricLabel(String key) {
  for (final m in metricInfo) {
    if (m[0] == key) return m[1];
  }
  return key;
}

/// Starting suggestions for what to watch per stroke. Not validated: edit to taste.
List<String> focusFor(String key) {
  final n = strokeName(key).toLowerCase();
  if (n.contains('volley')) return ['flexRange', 'devRange', 'swingMs'];
  if (n.contains('serve') || n.contains('smash')) {
    return ['peakPronation', 'peakHand', 'peakHandMs'];
  }
  if (n.contains('vibora') || n.contains('bandeja')) {
    return ['snapMs', 'rotRange', 'peakHand'];
  }
  if (n.contains('drop') || n.contains('chiquita')) {
    return ['flexRange', 'speedAtContact', 'swingMs'];
  }
  if (n.contains('lob')) return ['flexAt', 'rotAt', 'forwardMs'];
  return ['flexAt', 'devAt', 'rotAt'];
}

/// One 5 ms sample. Order matches the device.
class Sample {
  final double flex, dev, rot, proSpeed, forearmSpeed, handSpeed, accel, elevation;
  const Sample(this.flex, this.dev, this.rot, this.proSpeed, this.forearmSpeed,
      this.handSpeed, this.accel, this.elevation);
}

class SwingShape {
  final int onset, contact, end;
  const SwingShape(this.onset, this.contact, this.end);
}

SwingShape findPhases(List<Sample> s, int c) {
  var onset = c;
  while (onset > 0 && s[onset - 1].forearmSpeed > 150) {
    onset--;
  }
  var end = c;
  while (end < s.length - 1 && s[end + 1].forearmSpeed > 150) {
    end++;
  }
  return SwingShape(onset, c, end);
}

class PhasePoint {
  final String name;
  final int ms; // from contact
  final double flex, dev, rot, handSpeed;
  const PhasePoint(this.name, this.ms, this.flex, this.dev, this.rot, this.handSpeed);
}

/// Angles at fixed moments of the swing. "Swing start" is where the forearm starts
/// moving fast; the other points are measured from it and from contact.
List<PhasePoint> phasePoints(List<Sample> s, int c) {
  if (s.isEmpty) return [];
  final p = findPhases(s, c);
  PhasePoint at(String name, int i) {
    final k = i < 0 ? 0 : (i > s.length - 1 ? s.length - 1 : i);
    final e = s[k];
    return PhasePoint(name, (k - c) * 5, e.flex, e.dev, e.rot, e.handSpeed);
  }

  return [
    at('Ready', p.onset - 20),
    at('Swing start', p.onset),
    at('Mid forward swing', (p.onset + c) ~/ 2),
    at('Contact', c),
    at('+50 ms', c + 10),
    at('Finish', p.end),
  ];
}

Map<String, double> computeMetrics(List<Sample> s, int c, int snapMs) {
  final p = findPhases(s, c);
  final window = s.sublist(p.onset, p.end + 1);
  double top(Iterable<double> v) => v.reduce(max);
  double range(Iterable<double> v) => v.reduce(max) - v.reduce(min);
  var fastest = 0;
  for (var i = 1; i < s.length; i++) {
    if (s[i].handSpeed > s[fastest].handSpeed) fastest = i;
  }
  final near = s.sublist(max(0, c - 3), min(s.length, c + 4));
  return {
    'peakForearm': top(s.map((e) => e.forearmSpeed)),
    'peakHand': top(s.map((e) => e.handSpeed)),
    'wristGain': top(s.map((e) => e.handSpeed)) - top(s.map((e) => e.forearmSpeed)),
    'peakPronation': top(s.map((e) => e.proSpeed)),
    'snapMs': snapMs.toDouble(),
    'peakHandMs': (fastest - c) * 5.0,
    'speedAtContact': s[c].handSpeed,
    'forwardMs': (c - p.onset) * 5.0,
    'followMs': (p.end - c) * 5.0,
    'swingMs': (p.end - p.onset) * 5.0,
    'flexAt': s[c].flex,
    'devAt': s[c].dev,
    'rotAt': s[c].rot,
    'flexRange': range(window.map((e) => e.flex)),
    'devRange': range(window.map((e) => e.dev)),
    'rotRange': range(window.map((e) => e.rot)),
    'elevationAt': s[c].elevation,
    'impactMs2': top(near.map((e) => e.accel)) * gravity,
  };
}

double mean(List<double> v) => v.isEmpty ? 0 : v.reduce((a, b) => a + b) / v.length;
double deviation(List<double> v) {
  if (v.length < 2) return 0;
  final m = mean(v);
  return sqrt(v.map((x) => (x - m) * (x - m)).reduce((a, b) => a + b) / (v.length - 1));
}

class Profile {
  final String id;
  String initials;
  bool leftHanded;
  Profile(this.id, this.initials, this.leftHanded);
  Map<String, dynamic> toJson() => {'id': id, 'initials': initials, 'left': leftHanded};
  static Profile fromJson(Map<String, dynamic> j) =>
      Profile(j['id'] as String, j['initials'] as String, j['left'] as bool);
}

class Target {
  double flex, dev, rot, snap, tolFlex, tolDev, tolRot, tolSnap;
  bool useFlex, useDev, useRot, useSnap;
  Target({
    this.flex = 0, this.dev = 0, this.rot = 0, this.snap = 0,
    this.tolFlex = 15, this.tolDev = 15, this.tolRot = 20, this.tolSnap = 50,
    this.useFlex = true, this.useDev = true, this.useRot = true, this.useSnap = true,
  });
  int get mask =>
      (useFlex ? 1 : 0) | (useDev ? 2 : 0) | (useRot ? 4 : 0) | (useSnap ? 8 : 0);

  /// Builds a target from practice swings: average, with a range from the spread.
  static Target fromSwings(List<Map<String, double>> swings) {
    List<double> col(String k) => swings.map((m) => m[k]!).toList();
    double tol(String k, double lo, double hi) =>
        (deviation(col(k)) * 1.5).clamp(lo, hi).toDouble();
    return Target(
      flex: mean(col('flexAt')), dev: mean(col('devAt')),
      rot: mean(col('rotAt')), snap: mean(col('snapMs')),
      tolFlex: tol('flexAt', 8, 30), tolDev: tol('devAt', 8, 30),
      tolRot: tol('rotAt', 10, 40), tolSnap: tol('snapMs', 25, 120),
    );
  }

  Map<String, dynamic> toJson() => {
        'flex': flex, 'dev': dev, 'rot': rot, 'snap': snap,
        'tf': tolFlex, 'td': tolDev, 'tr': tolRot, 'ts': tolSnap, 'mask': mask,
      };
  static Target fromJson(Map<String, dynamic> j) {
    double d(String k) => (j[k] as num).toDouble();
    final m = j['mask'] as int;
    return Target(
      flex: d('flex'), dev: d('dev'), rot: d('rot'), snap: d('snap'),
      tolFlex: d('tf'), tolDev: d('td'), tolRot: d('tr'), tolSnap: d('ts'),
      useFlex: m & 1 != 0, useDev: m & 2 != 0, useRot: m & 4 != 0, useSnap: m & 8 != 0,
    );
  }
}

class Swing {
  final String id, profileId, stroke;
  final DateTime time;
  final int verdict, flags; // verdict 255 = not judged, 0 = in range
  final Map<String, double> metrics;
  Swing(this.id, this.profileId, this.stroke, this.time, this.verdict, this.flags,
      this.metrics);
  String get result {
    if (verdict == 255) return 'Not judged';
    if (verdict == 0) return 'In range';
    return [
      if (verdict & 1 != 0) 'bending',
      if (verdict & 2 != 0) 'side to side',
      if (verdict & 4 != 0) 'rotation',
      if (verdict & 8 != 0) 'timing',
    ].join(', ');
  }

  Map<String, dynamic> toJson() => {
        'id': id, 'p': profileId, 's': stroke, 't': time.toIso8601String(),
        'v': verdict, 'f': flags, 'm': metrics,
      };
  static Swing fromJson(Map<String, dynamic> j) {
    final m = (j['m'] as Map<String, dynamic>)
        .map((k, v) => MapEntry(k, (v as num).toDouble()));
    // swings saved by older versions kept the impact in g
    final oldG = m.remove('impactG');
    m.putIfAbsent('impactMs2', () => (oldG ?? 0) * gravity);
    return Swing(j['id'] as String, j['p'] as String, j['s'] as String,
        DateTime.parse(j['t'] as String), j['v'] as int, j['f'] as int, m);
  }
}

class Drill {
  final String id, sport, stroke, title, goal; // stroke is a stroke key
  final int reps;
  final bool custom;
  const Drill({
    required this.id,
    required this.sport,
    required this.stroke,
    required this.title,
    required this.goal,
    required this.reps,
    this.custom = false,
  });
  Map<String, dynamic> toJson() => {
        'id': id, 'sport': sport, 'stroke': stroke, 'title': title, 'goal': goal,
        'reps': reps,
      };
  static Drill fromJson(Map<String, dynamic> j) => Drill(
        id: j['id'] as String, sport: j['sport'] as String, stroke: j['stroke'] as String,
        title: j['title'] as String, goal: j['goal'] as String, reps: j['reps'] as int,
        custom: true,
      );
}

/// Starting templates. Swings are judged against the player's own target (or the
/// professional reference) for the stroke, so record one first.
const drillTemplates = [
  Drill(id: 'pd1', sport: 'padel', stroke: 'Bandeja', title: 'Bandeja: steady wrist',
      goal: 'Keep bend and twist inside the target at contact.', reps: 10),
  Drill(id: 'pd2', sport: 'padel', stroke: 'Vibora', title: 'Vibora: snap timing',
      goal: 'Land the snap inside the timing range.', reps: 10),
  Drill(id: 'pd3', sport: 'padel', stroke: 'Forehand volley', title: 'Volley: firm wrist',
      goal: 'Keep wrist movement small and inside the target.', reps: 15),
  Drill(id: 'pd4', sport: 'padel', stroke: 'Flat smash', title: 'Smash: repeat the contact',
      goal: 'Repeat the same wrist position at contact.', reps: 10),
  Drill(id: 'pd5', sport: 'padel', stroke: 'Forehand drive', title: 'Drive: consistency',
      goal: 'Keep all judged angles inside the target.', reps: 10),
  Drill(id: 'td1', sport: 'tennis', stroke: 'tennis:Forehand', title: 'Forehand: repeat the contact',
      goal: 'Keep bend and side tilt inside the target at contact.', reps: 10),
  Drill(id: 'td2', sport: 'tennis', stroke: 'tennis:Backhand two-handed',
      title: 'Backhand: consistency', goal: 'Keep all judged angles inside the target.', reps: 10),
  Drill(id: 'td3', sport: 'tennis', stroke: 'tennis:Serve (flat)', title: 'Serve: twist',
      goal: 'Match the twist and timing target.', reps: 8),
  Drill(id: 'td4', sport: 'tennis', stroke: 'tennis:Forehand volley', title: 'Volley: firm wrist',
      goal: 'Keep wrist movement small and inside the target.', reps: 15),
  Drill(id: 'td5', sport: 'tennis', stroke: 'tennis:Return of serve', title: 'Return: short swing',
      goal: 'Keep the swing short and the wrist steady.', reps: 10),
];

class Store {
  final List<Profile> profiles = [];
  final List<Swing> swings = [];
  final Map<String, Target> targets = {}; // "<profileId or pro>|<stroke>"
  final Set<String> usePro = {}; // "<profileId>|<stroke>"
  final List<Drill> drills = [];
  String sport = 'padel';
  /// Choices that must still be there next time the app opens: selected player and stroke,
  /// feedback settings, ball sensitivity, vibration.
  Map<String, dynamic> prefs = {};
  late Directory _dir;

  Future<void> load() async {
    _dir = await getApplicationDocumentsDirectory();
    await Directory('${_dir.path}/swings').create(recursive: true);
    await Directory('${_dir.path}/backups').create(recursive: true);
    // Newest good copy wins: the live file, the copy made before the last write, then
    // the daily snapshots. A damaged file must never stop the app or wipe the data.
    final candidates = [
      File('${_dir.path}/data.json'),
      File('${_dir.path}/data.bak'),
      ...await _snapshots(),
    ];
    for (final f in candidates) {
      if (await _tryRead(f)) {
        loadedFrom = f.uri.pathSegments.last;
        break;
      }
    }
    if (profiles.isEmpty) profiles.add(Profile('p1', 'P1', false));
  }

  /// Name of the file the data came from (null = nothing to load, a fresh install).
  String? loadedFrom;

  Future<bool> _tryRead(File f) async {
    try {
      if (!await f.exists()) return false;
      final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      final p = <Profile>[
        for (final x in j['profiles'] as List) Profile.fromJson(x as Map<String, dynamic>)
      ];
      final s = <Swing>[
        for (final x in j['swings'] as List) Swing.fromJson(x as Map<String, dynamic>)
      ];
      final t = (j['targets'] as Map<String, dynamic>)
          .map((k, v) => MapEntry(k, Target.fromJson(v as Map<String, dynamic>)));
      final u = (j['usePro'] as List).cast<String>();
      final dr = j['drills'];
      final d = <Drill>[
        if (dr is List)
          for (final x in dr) Drill.fromJson(x as Map<String, dynamic>)
      ];
      // everything parsed: only now replace what is in memory
      profiles..clear()..addAll(p);
      swings..clear()..addAll(s);
      targets..clear()..addAll(t);
      usePro..clear()..addAll(u);
      drills..clear()..addAll(d);
      final sp = j['sport'];
      sport = sp is String && sports.contains(sp) ? sp : 'padel';
      speedInTurns.value = j['turns'] == true;
      final pr = j['prefs'];
      prefs = pr is Map ? Map<String, dynamic>.from(pr) : {};
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Daily snapshots, newest first.
  Future<List<File>> _snapshots() async {
    final dir = Directory('${_dir.path}/backups');
    if (!await dir.exists()) return [];
    final list = await dir
        .list()
        .where((e) => e is File && e.path.endsWith('.json'))
        .cast<File>()
        .toList();
    list.sort((a, b) => b.path.compareTo(a.path));
    return list;
  }

  /// Goes back to the newest daily snapshot. Returns false when there is none.
  Future<bool> restoreLatestSnapshot() async {
    for (final f in await _snapshots()) {
      if (await _tryRead(f)) {
        if (profiles.isEmpty) profiles.add(Profile('p1', 'P1', false));
        await save();
        return true;
      }
    }
    return false;
  }

  Future<int> snapshotCount() async => (await _snapshots()).length;

  Future<void> _snapshotToday(String text) async {
    final n = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final f = File('${_dir.path}/backups/data-${n.year}${two(n.month)}${two(n.day)}.json');
    if (!await f.exists()) {
      await f.writeAsString(text, flush: true);
      final all = await _snapshots();
      for (final old in all.skip(14)) {
        await old.delete();
      }
    }
  }

  Map<String, dynamic> _snapshot() => {
        'profiles': profiles.map((p) => p.toJson()).toList(),
        'swings': swings.map((s) => s.toJson()).toList(),
        'targets': targets.map((k, v) => MapEntry(k, v.toJson())),
        'usePro': usePro.toList(),
        'sport': sport,
        'turns': speedInTurns.value,
        'prefs': prefs,
        'drills': drills.map((d) => d.toJson()).toList(),
      };

  /// Everything in ONE file the user can keep anywhere on the phone: players, swings,
  /// targets, drills and every swing's samples. Works for both padel and tennis.
  Future<Uint8List> backupBytes() async {
    await _queue; // let a pending save finish first
    final samples = <String, String>{};
    for (final s in swings) {
      final f = File('${_dir.path}/swings/${s.id}.csv');
      if (await f.exists()) samples[s.id] = await f.readAsString();
    }
    return Uint8List.fromList(utf8.encode(jsonEncode({
      'kind': 'padel-wrist-backup',
      'version': 1,
      'saved': DateTime.now().toIso8601String(),
      'data': _snapshot(),
      'samples': samples,
    })));
  }

  /// Replaces the data on this phone with a backup file. Returns null when it worked,
  /// otherwise a message. Nothing is changed unless the whole file reads correctly.
  Future<String?> restoreFromBackup(List<int> bytes) async {
    try {
      final j = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      if (j['kind'] != 'padel-wrist-backup') return 'This is not a backup file from this app.';
      final tmp = File('${_dir.path}/data.import');
      await tmp.writeAsString(jsonEncode(j['data']), flush: true);
      final ok = await _tryRead(tmp);
      await tmp.delete();
      if (!ok) return 'The backup file could not be read.';
      final samples = (j['samples'] as Map<String, dynamic>? ?? {});
      for (final e in samples.entries) {
        await File('${_dir.path}/swings/${e.key}.csv').writeAsString(e.value as String);
      }
      if (profiles.isEmpty) profiles.add(Profile('p1', 'P1', false));
      await save();
      return null;
    } catch (_) {
      return 'The backup file could not be read.';
    }
  }

  Future<void> _queue = Future.value();
  Future<void> save() {
    final text = jsonEncode(_snapshot());
    return _queue = _queue.then((_) async {
      try {
        final tmp = File('${_dir.path}/data.tmp');
        final live = File('${_dir.path}/data.json');
        await tmp.writeAsString(text, flush: true);
        if (await live.exists()) await live.copy('${_dir.path}/data.bak');
        await tmp.rename(live.path);
        await _snapshotToday(text);
      } catch (_) {
        // a failed write must not break the app; the next save tries again
      }
    });
  }

  /// Reads a saved swing's samples back (for showing the last swing after the app opens).
  Future<({List<Sample> samples, int contact})?> loadSamples(String id) async {
    try {
      final f = File('${_dir.path}/swings/$id.csv');
      if (!await f.exists()) return null;
      final out = <Sample>[];
      var contact = -1;
      for (final line in await f.readAsLines()) {
        final c = line.split(',');
        if (c.length < 10) continue;
        double v(int i) => double.parse(c[i]);
        if (int.parse(c[1]) == 0) contact = out.length;
        out.add(Sample(v(2), v(3), v(4), v(5), v(6), v(7), v(8), v(9)));
      }
      if (out.length < 2 || contact < 0) return null;
      return (samples: out, contact: contact);
    } catch (_) {
      return null;
    }
  }

  Future<void> saveSamples(String id, List<Sample> s, int contact) async {
    final rows = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      final e = s[i];
      rows.writeln('$id,${(i - contact) * 5},${e.flex},${e.dev},${e.rot},'
          '${e.proSpeed},${e.forearmSpeed},${e.handSpeed},${e.accel},${e.elevation}');
    }
    await File('${_dir.path}/swings/$id.csv').writeAsString(rows.toString());
  }


  // ---- account sync helpers ----
  Map<String, dynamic> stateJson() => {
        'profiles': profiles.map((p) => p.toJson()).toList(),
        'targets': targets.map((k, v) => MapEntry(k, v.toJson())),
        'usePro': usePro.toList(),
        'drills': drills.map((d) => d.toJson()).toList(),
      };

  /// Adds what the account has and this phone lacks. Nothing local is overwritten.
  void mergeState(Map<String, dynamic> r) {
    final rp = r['profiles'];
    if (rp is List) {
      for (final raw in rp) {
        final p = Profile.fromJson(raw as Map<String, dynamic>);
        final i = profiles.indexWhere((x) => x.id == p.id);
        if (i < 0) {
          profiles.add(p);
        } else if (profiles[i].initials == 'P1' && !profiles[i].leftHanded &&
            !swings.any((s) => s.profileId == p.id)) {
          profiles[i] = p; // the untouched default profile takes the account's
        }
      }
    }
    final rt = r['targets'];
    if (rt is Map) {
      rt.forEach((k, v) {
        targets.putIfAbsent(k as String, () => Target.fromJson(v as Map<String, dynamic>));
      });
    }
    final ru = r['usePro'];
    if (ru is List) usePro.addAll(ru.cast<String>());
    final rd = r['drills'];
    if (rd is List) {
      for (final raw in rd) {
        final d = Drill.fromJson(raw as Map<String, dynamic>);
        if (!drills.any((x) => x.id == d.id)) drills.add(d);
      }
    }
  }

  Future<String> readSamples(String id) async {
    final f = File('${_dir.path}/swings/$id.csv');
    return await f.exists() ? await f.readAsString() : '';
  }

  Future<void> writeSamples(String id, String csv) =>
      File('${_dir.path}/swings/$id.csv').writeAsString(csv);

  /// Deletes the safety copies (used when data is meant to disappear).
  Future<void> _purgeCopies() async {
    final b = File('${_dir.path}/data.bak');
    if (await b.exists()) await b.delete();
    for (final f in await _snapshots()) {
      await f.delete();
    }
  }

  /// Removes everything on this phone (used when signing out).
  Future<void> clearAll() async {
    await _purgeCopies();
    final d = Directory('${_dir.path}/swings');
    if (await d.exists()) await d.delete(recursive: true);
    await d.create(recursive: true);
    swings.clear();
    targets.clear();
    usePro.clear();
    drills.clear();
    profiles
      ..clear()
      ..add(Profile('p1', 'P1', false));
    sport = 'padel';
    await save();
  }

  Future<void> deleteProfile(Profile p) async {
    await _purgeCopies();
    for (final s in swings.where((s) => s.profileId == p.id)) {
      final f = File('${_dir.path}/swings/${s.id}.csv');
      if (await f.exists()) await f.delete();
    }
    swings.removeWhere((s) => s.profileId == p.id);
    targets.removeWhere((k, _) => k.startsWith('${p.id}|'));
    usePro.removeWhere((k) => k.startsWith('${p.id}|'));
    profiles.remove(p);
    await save();
  }

  Future<void> deleteSwing(Swing s) async {
    final f = File('${_dir.path}/swings/${s.id}.csv');
    if (await f.exists()) await f.delete();
    swings.remove(s);
    await save();
  }

  /// Returns two files: one row per swing, and every sample.
  Future<List<String>> export(List<Swing> list) async {
    final keys = metricInfo.map((m) => m[0]).toList();
    final summary = StringBuffer(
        'swing_id,player,stroke,time,result,clipped,practice,rotation_unreliable,'
        '${keys.join(',')}\n');
    final raw = StringBuffer('swing_id,ms_from_contact,flex,dev,rot,pronation_speed,'
        'forearm_speed,hand_speed,accel_ms2,elevation\n');
    for (final s in list) {
      final name = profiles
          .firstWhere((p) => p.id == s.profileId, orElse: () => Profile('', '?', false))
          .initials
          .replaceAll(',', ' ');
      summary.writeln('${s.id},$name,${s.stroke},${s.time.toIso8601String()},'
          '"${s.result}",${s.flags & 1},${(s.flags >> 1) & 1},${(s.flags >> 2) & 1},'
          '${keys.map((k) => s.metrics[k]).join(',')}');
      final f = File('${_dir.path}/swings/${s.id}.csv');
      if (await f.exists()) {
        // samples are stored in g; the export shows m/s²
        for (final line in (await f.readAsString()).split('\n')) {
          final c = line.split(',');
          if (c.length < 10) continue;
          c[8] = ((double.tryParse(c[8]) ?? 0) * gravity).toStringAsFixed(2);
          raw.writeln(c.join(','));
        }
      }
    }
    final a = File('${_dir.path}/swing_summary.csv');
    final b = File('${_dir.path}/swing_samples.csv');
    await a.writeAsString(summary.toString());
    await b.writeAsString(raw.toString());
    return [a.path, b.path];
  }
}
