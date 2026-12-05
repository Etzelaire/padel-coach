// Data models, metrics and storage.
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:path_provider/path_provider.dart';

const strokes = [
  'Serve', 'Forehand drive', 'Backhand drive', 'Forehand volley', 'Backhand volley',
  'Forehand lob', 'Backhand lob', 'Bandeja', 'Vibora', 'Flat smash', 'Kick smash (x3/x4)',
  'Rulo', 'Gancho', 'Bajada', 'Chiquita', 'Drop shot', 'Back wall forehand',
  'Back wall backhand', 'Double wall', 'Contrapared',
];

/// key, label, unit
const metricInfo = [
  ['peakForearm', 'Peak forearm turn speed', 'deg/s'],
  ['peakHand', 'Peak hand turn speed', 'deg/s'],
  ['wristGain', 'Hand minus forearm peak', 'deg/s'],
  ['peakPronation', 'Peak pronation speed', 'deg/s'],
  ['snapMs', 'Snap timing from contact', 'ms'],
  ['peakHandMs', 'Fastest hand from contact', 'ms'],
  ['speedAtContact', 'Hand speed at contact', 'deg/s'],
  ['forwardMs', 'Forward swing time', 'ms'],
  ['followMs', 'Follow-through time', 'ms'],
  ['swingMs', 'Forward plus follow-through', 'ms'],
  ['flexAt', 'Flexion at contact', 'deg'],
  ['devAt', 'Radial deviation at contact', 'deg'],
  ['rotAt', 'Pronation angle at contact', 'deg'],
  ['flexRange', 'Flexion range', 'deg'],
  ['devRange', 'Deviation range', 'deg'],
  ['rotRange', 'Rotation range', 'deg'],
  ['elevationAt', 'Forearm elevation at contact', 'deg'],
  ['impactG', 'Peak shock near contact', 'g'],
];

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
    'impactG': top(near.map((e) => e.accel)),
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
  static Swing fromJson(Map<String, dynamic> j) => Swing(
        j['id'] as String, j['p'] as String, j['s'] as String,
        DateTime.parse(j['t'] as String), j['v'] as int, j['f'] as int,
        (j['m'] as Map<String, dynamic>)
            .map((k, v) => MapEntry(k, (v as num).toDouble())),
      );
}

class Store {
  final List<Profile> profiles = [];
  final List<Swing> swings = [];
  final Map<String, Target> targets = {}; // "<profileId or pro>|<stroke>"
  final Set<String> usePro = {}; // "<profileId>|<stroke>"
  late Directory _dir;

  Future<void> load() async {
    _dir = await getApplicationDocumentsDirectory();
    await Directory('${_dir.path}/swings').create(recursive: true);
    final f = File('${_dir.path}/data.json');
    if (await f.exists()) {
      final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      for (final p in j['profiles'] as List) {
        profiles.add(Profile.fromJson(p as Map<String, dynamic>));
      }
      for (final s in j['swings'] as List) {
        swings.add(Swing.fromJson(s as Map<String, dynamic>));
      }
      (j['targets'] as Map<String, dynamic>).forEach((k, v) {
        targets[k] = Target.fromJson(v as Map<String, dynamic>);
      });
      usePro.addAll((j['usePro'] as List).cast<String>());
    }
    if (profiles.isEmpty) profiles.add(Profile('p1', 'P1', false));
  }

  Future<void> _queue = Future.value();
  Future<void> save() {
    final text = jsonEncode({
      'profiles': profiles.map((p) => p.toJson()).toList(),
      'swings': swings.map((s) => s.toJson()).toList(),
      'targets': targets.map((k, v) => MapEntry(k, v.toJson())),
      'usePro': usePro.toList(),
    });
    return _queue = _queue.then((_) async {
      final tmp = File('${_dir.path}/data.tmp');
      await tmp.writeAsString(text, flush: true);
      await tmp.rename('${_dir.path}/data.json');
    });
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

  Future<void> deleteProfile(Profile p) async {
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
        'forearm_speed,hand_speed,accel_g,elevation\n');
    for (final s in list) {
      final name = profiles
          .firstWhere((p) => p.id == s.profileId, orElse: () => Profile('', '?', false))
          .initials
          .replaceAll(',', ' ');
      summary.writeln('${s.id},$name,${s.stroke},${s.time.toIso8601String()},'
          '"${s.result}",${s.flags & 1},${(s.flags >> 1) & 1},${(s.flags >> 2) & 1},'
          '${keys.map((k) => s.metrics[k]).join(',')}');
      final f = File('${_dir.path}/swings/${s.id}.csv');
      if (await f.exists()) raw.write(await f.readAsString());
    }
    final a = File('${_dir.path}/swing_summary.csv');
    final b = File('${_dir.path}/swing_samples.csv');
    await a.writeAsString(summary.toString());
    await b.writeAsString(raw.toString());
    return [a.path, b.path];
  }
}
