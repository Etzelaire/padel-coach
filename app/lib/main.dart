import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'data.dart';
import 'account.dart';
import 'device.dart';
import 'extras.dart';
import 'simple.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final store = Store();
  await store.load();
  final app = AppState(store);
  await app.account.load();
  if (app.account.signedIn) app.account.sync();
  runApp(PadelApp(app));
}

class AppState extends ChangeNotifier {
  final Store store;
  final Device device = Device();
  late final Account account = Account(store);
  late Profile profile;
  String stroke = 'Vibora';
  int feedbackWhat = 3; // 1 mistakes, 2 good, 3 both
  int feedbackWhen = 2; // 0 off, 1 during, 2 after
  bool practiceSwings = false;
  double impactG = 3.0;
  String? recording; // 'own' or 'pro'
  final List<Map<String, double>> _recorded = [];
  Swing? last;
  int swingCount = 0;
  DateTime? lastAt;
  List<Sample> lastSamples = [];
  int lastContact = 0;
  String message = '';
  bool phoneHaptic = true;
  Drill? drill;
  int drillDone = 0, drillGood = 0, drillJudged = 0;

  AppState(this.store) {
    profile = store.profiles.first;
    final keys = strokeKeys(store.sport);
    stroke = keys.contains('Vibora') ? 'Vibora' : keys.first;
    device.addListener(notifyListeners);
    account.addListener(notifyListeners);
    device.onConnected = push;
    device.onSwing = _swing;
  }

  /// Called after signing in or out, so the screens match the data on the phone.
  void afterAccountChange() {
    profile = store.profiles.first;
    final keys = strokeKeys(store.sport);
    stroke = keys.contains(stroke) ? stroke : keys.first;
    last = null;
    lastSamples = [];
    notifyListeners();
    push();
  }

  String get sport => store.sport;
  List<String> get strokeList => strokeKeys(store.sport);

  void setSport(String s) {
    if (s == store.sport || recording != null) return;
    store.sport = s;
    stroke = strokeKeys(s).first;
    drill = null;
    store.save();
    notifyListeners();
    push();
  }

  void startDrill(Drill d) {
    if (recording != null) return;
    store.sport = d.sport;
    stroke = d.stroke;
    drill = d;
    drillDone = 0;
    drillGood = 0;
    drillJudged = 0;
    message = 'Drill started: hit ${d.reps} swings';
    store.save();
    notifyListeners();
    push();
  }

  void stopDrill() {
    drill = null;
    message = '';
    notifyListeners();
  }

  void addDrill(Drill d) {
    store.drills.add(d);
    store.save();
    notifyListeners();
  }

  void removeDrill(Drill d) {
    store.drills.removeWhere((x) => x.id == d.id);
    store.save();
    notifyListeners();
  }

  String get ownKey => '${profile.id}|$stroke';
  String get proKey => 'pro|$stroke';
  String ownKeyFor(String strokeKey) => '${profile.id}|$strokeKey';
  bool get usingPro => store.usePro.contains(ownKey);
  Target? get target => store.targets[usingPro ? proKey : ownKey];
  int get recorded => _recorded.length;

  void change(VoidCallback edit) {
    edit();
    notifyListeners();
    push();
  }

  void slide(double v) {
    impactG = v;
    notifyListeners();
  }

  /// Sends all current settings to the device.
  Future<void> push() async {
    final t = recording == null ? target : null;
    List<int> i16(double v) {
      final n = v.round() & 0xFFFF;
      return [n & 0xFF, n >> 8];
    }

    int byte(double v) => v.round().clamp(0, 255).toInt();
    await device.send([83, sport == 'tennis' ? 1 : 0]); // S
    final nm = strokeName(stroke);
    final nameBytes = nm.codeUnits.where((c) => c >= 32 && c < 127).take(18).toList();
    await device.send([78, ...nameBytes]); // N
    await device.send([72, profile.leftHanded ? 1 : 0]); // H
    await device.send([67, practiceSwings ? 1 : 0, byte(impactG * 10)]); // C
    await device.send([70, feedbackWhat, recording == null ? feedbackWhen : 0]); // F
    await device.send([
      84, // T
      ...i16(t?.flex ?? 0), ...i16(t?.dev ?? 0), ...i16(t?.rot ?? 0),
      ...i16(t?.snap ?? 0),
      byte(t?.tolFlex ?? 15), byte(t?.tolDev ?? 15), byte(t?.tolRot ?? 20),
      byte(t?.tolSnap ?? 50),
      t?.mask ?? 0,
    ]);
  }

  void zero() => device.send([90]); // Z

  void startRecording(String kind) => change(() {
        recording = kind;
        drill = null;
        _recorded.clear();
        message = 'Hit 5 good $stroke swings';
      });

  void cancelRecording() => change(() {
        recording = null;
        message = '';
      });

  Future<void> _swing(RawSwing r) async {
    final id = DateTime.now().millisecondsSinceEpoch.toString();
    final swing = Swing(id, profile.id, stroke, DateTime.now(), r.verdict, r.flags,
        computeMetrics(r.samples, r.contact, r.snapMs));
    last = swing;
    swingCount++;
    lastAt = swing.time;
    lastSamples = r.samples;
    lastContact = r.contact;
    store.swings.add(swing);
    await store.saveSamples(id, r.samples, r.contact);

    final d = drill;
    if (d != null && recording == null) {
      drillDone++;
      if (swing.verdict != 255) drillJudged++;
      if (swing.verdict == 0) drillGood++;
      if (drillDone >= d.reps) {
        message = drillJudged == 0
            ? 'Drill done: ${d.reps} swings, but no target is set so none were judged'
            : 'Drill done: $drillGood of $drillJudged judged swings in range';
        drill = null;
      } else {
        message = 'Drill $drillDone of ${d.reps}';
      }
    }
    if (phoneHaptic && swing.verdict != 255) {
      if (swing.verdict == 0) {
        HapticFeedback.mediumImpact();
      } else {
        HapticFeedback.heavyImpact();
      }
    }

    var finished = false;
    if (recording != null) {
      _recorded.add(swing.metrics);
      message = 'Recorded ${_recorded.length} of 5';
      if (_recorded.length >= 5) {
        final key = recording == 'pro' ? proKey : ownKey;
        store.targets[key] = Target.fromSwings(_recorded);
        if (recording == 'pro') {
          store.usePro.add(ownKey);
        } else {
          store.usePro.remove(ownKey);
        }
        recording = null;
        message = 'Target saved';
        finished = true;
      }
    }
    await store.save();
    notifyListeners();
    if (finished) await push();
    if (account.signedIn) account.sync();
  }
}

class PadelApp extends StatelessWidget {
  final AppState app;
  const PadelApp(this.app, {super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Padel Wrist',
        theme: ThemeData(
            useMaterial3: true,
            colorSchemeSeed: Colors.deepOrange,
            brightness: Brightness.dark),
        home: Home(app),
      );
}

class Home extends StatefulWidget {
  final AppState app;
  const Home(this.app, {super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  int tab = 0;
  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    return ListenableBuilder(
      listenable: app,
      builder: (context, _) => (app.account.loaded && !app.account.signedIn && !app.account.skipped)
          ? Scaffold(
              appBar: AppBar(title: const Text('Padel Wrist')),
              body: AccountPage(app, gate: true))
          : Scaffold(
        appBar: AppBar(
            title: Text('${sportLabel[app.sport]} · ${app.profile.initials}')),
        body: [
          PracticePage(app),
          DrillsPage(app, () => setState(() => tab = 0)),
          HistoryPage(app),
          PlayersPage(app),
          MorePage(app),
        ][tab],
        bottomNavigationBar: NavigationBar(
          selectedIndex: tab,
          onDestinationSelected: (i) => setState(() => tab = i),
          destinations: const [
            NavigationDestination(icon: Icon(Icons.sports_tennis), label: 'Practice'),
            NavigationDestination(icon: Icon(Icons.checklist), label: 'Drills'),
            NavigationDestination(icon: Icon(Icons.bar_chart), label: 'History'),
            NavigationDestination(icon: Icon(Icons.people), label: 'Players'),
            NavigationDestination(icon: Icon(Icons.more_horiz), label: 'More'),
          ],
        ),
      ),
    );
  }
}

class PracticePage extends StatelessWidget {
  final AppState app;
  const PracticePage(this.app, {super.key});

  Widget angle(String label, double v, Color c) => Expanded(
        child: Column(children: [
          Text(label, style: TextStyle(color: c)),
          Text('${v.round()}°', style: const TextStyle(fontSize: 34)),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final d = app.device;
    final t = app.target;
    final recentSwings = app.store.swings
        .where((x) => x.profileId == app.profile.id && x.stroke == app.stroke)
        .toList()
        .reversed
        .toList();
    return ListView(padding: const EdgeInsets.all(16), children: [
      FilledButton(
        onPressed: d.connected || d.busy ? null : d.connect,
        child: Text(d.connected ? 'Connected · battery ${d.battery}%' : 'Connect'),
      ),
      Text(d.sensorError ? 'Check the hand sensor cable' : d.status),
      if (app.last != null) SwingBanner(app),
      const SizedBox(height: 12),
      Row(children: [
        angle('Bend', d.flex, Colors.orange),
        angle('Side tilt', d.dev, Colors.greenAccent),
        angle('Twist', d.rot, Colors.lightBlueAccent),
      ]),
      OutlinedButton(
        onPressed: d.connected ? app.zero : null,
        child: Text(d.zeroed ? 'Zero again' : 'Zero (arm flat, palm down)'),
      ),
      const SizedBox(height: 12),
      SegmentedButton<String>(
        segments: [
          for (final s in sports) ButtonSegment<String>(value: s, label: Text(sportLabel[s]!)),
        ],
        selected: {app.sport},
        onSelectionChanged: app.recording != null ? null : (v) => app.setSport(v.first),
      ),
      DropdownButton<String>(
        isExpanded: true,
        value: app.stroke,
        items: [
          for (final k in app.strokeList)
            DropdownMenuItem(value: k, child: Text(strokeName(k))),
        ],
        onChanged: app.recording != null
            ? null
            : (v) => app.change(() => app.stroke = v!),
      ),
      Text('Watch: ${focusFor(app.stroke).map(metricLabel).join(', ')} '
          '(starting suggestion, not validated)'),
      if (app.drill != null)
        Text('Drill: ${app.drill!.title} · ${app.drillDone} of ${app.drill!.reps}',
            style: const TextStyle(fontSize: 18)),
      const Text('Beep on'),
      SegmentedButton<int>(
        segments: const [
          ButtonSegment(value: 1, label: Text('Mistakes')),
          ButtonSegment(value: 2, label: Text('Good')),
          ButtonSegment(value: 3, label: Text('Both')),
        ],
        selected: {app.feedbackWhat},
        onSelectionChanged: (v) => app.change(() => app.feedbackWhat = v.first),
      ),
      const SizedBox(height: 8),
      const Text('When'),
      SegmentedButton<int>(
        segments: const [
          ButtonSegment(value: 1, label: Text('During')),
          ButtonSegment(value: 2, label: Text('After swing')),
          ButtonSegment(value: 0, label: Text('Silent')),
        ],
        selected: {app.feedbackWhen},
        onSelectionChanged: (v) => app.change(() => app.feedbackWhen = v.first),
      ),
      SwitchListTile(
        title: const Text('Practice only (ignore ball impacts)'),
        subtitle: const Text('Off: every swing is recorded, with or without a ball.'),
        value: app.practiceSwings,
        onChanged: (v) => app.change(() => app.practiceSwings = v),
      ),
      const Divider(),
      SwitchListTile(
        title: const Text('Use professional reference'),
        subtitle: Text(app.store.targets.containsKey(app.proKey)
            ? 'Recorded for ${strokeName(app.stroke)}'
            : 'None recorded for ${strokeName(app.stroke)}'),
        value: app.usingPro,
        onChanged: (v) => app.change(() {
          v ? app.store.usePro.add(app.ownKey) : app.store.usePro.remove(app.ownKey);
          app.store.save();
        }),
      ),
      Text(t == null
          ? 'No target yet, so swings are recorded but not judged.'
          : 'Target: ${ReferencePage.targetText(t)}'),
      Wrap(spacing: 8, children: [
        if (app.recording == null) ...[
          FilledButton.tonal(
              onPressed: d.connected ? () => app.startRecording('own') : null,
              child: const Text('Record my target')),
          FilledButton.tonal(
              onPressed: d.connected ? () => app.startRecording('pro') : null,
              child: const Text('Record pro reference')),
          TextButton(
              onPressed: () => editTarget(context),
              child: const Text('Edit target')),
        ] else
          TextButton(
              onPressed: app.cancelRecording,
              child: Text('Cancel recording (${app.recorded}/5)')),
      ]),
      Text(app.message),
      if (app.last != null) ...[
        const Divider(),
        if (app.last!.flags & 1 != 0)
          const Text('Warning: a sensor reached its limit; values may be too low.'),
        if (app.last!.flags & 4 != 0)
          const Text('Warning: arm near vertical; twist angle is unreliable.'),
        if (!d.zeroed)
          const Text('Warning: not zeroed, so the angles are only rough. Press Zero first.'),
        const SizedBox(height: 8),
        ResultCard(app.last!, app.target),
        const SizedBox(height: 8),
        RecentDots(recentSwings),
        const SizedBox(height: 8),
        ExpansionTile(
          title: const Text('Show technical details'),
          subtitle: const Text('Graphs and numbers for coaches'),
          children: [
        RangeCard(app.lastSamples, app.lastContact, app.target),
        const SizedBox(height: 8),
        const Text('Orange bend, green side tilt, blue twist (±90°), '
            'white hand speed. Shaded: forward swing.'),
        SizedBox(
          height: 200,
          child: CustomPaint(
              size: Size.infinite,
              painter: SwingPainter(app.lastSamples, app.lastContact)),
        ),
        const SizedBox(height: 8),
        const Text('Swing moments (angles in degrees, hand speed in deg/s)'),
        PhaseTable(app.lastSamples, app.lastContact),
        const SizedBox(height: 8),
        MetricTable(app.last!.metrics),
          ],
        ),
      ],
    ]);
  }

  Future<void> editTarget(BuildContext context) async {
    // the pro switch decides which target is edited
    final key = app.usingPro ? app.proKey : app.ownKey;
    final t = app.store.targets[key] ?? Target();
    final values = [t.flex, t.dev, t.rot, t.snap, t.tolFlex, t.tolDev, t.tolRot, t.tolSnap];
    const labels = [
      'Bend', 'Side tilt', 'Twist', 'Snap ms',
      'Bend range ±', 'Side tilt range ±', 'Twist range ±', 'Snap range ± ms',
    ];
    final fields = [
      for (final v in values) TextEditingController(text: v.round().toString())
    ];
    final use = [t.useFlex, t.useDev, t.useRot, t.useSnap];
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: Text(app.usingPro ? 'Pro reference' : 'My target'),
          content: SizedBox(
            width: 320,
            child: SingleChildScrollView(
              child: Column(children: [
                for (var i = 0; i < 4; i++)
                  CheckboxListTile(
                    title: Text('Judge ${labels[i]}'),
                    value: use[i],
                    onChanged: (v) => setLocal(() => use[i] = v!),
                  ),
                for (var i = 0; i < 8; i++)
                  TextField(
                    controller: fields[i],
                    keyboardType: const TextInputType.numberWithOptions(signed: true),
                    decoration: InputDecoration(labelText: labels[i]),
                  ),
              ]),
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel')),
            TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Save')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    double n(int i) => double.tryParse(fields[i].text) ?? values[i];
    app.change(() {
      app.store.targets[key] = Target(
        flex: n(0), dev: n(1), rot: n(2), snap: n(3),
        tolFlex: n(4).abs(), tolDev: n(5).abs(), tolRot: n(6).abs(), tolSnap: n(7).abs(),
        useFlex: use[0], useDev: use[1], useRot: use[2], useSnap: use[3],
      );
      app.store.save();
    });
  }
}

class MetricTable extends StatelessWidget {
  final Map<String, double> values;
  const MetricTable(this.values, {super.key});
  @override
  Widget build(BuildContext context) => Column(children: [
        for (final m in metricInfo)
          Row(children: [
            Expanded(child: Text(m[1])),
            Text('${values[m[0]]?.toStringAsFixed(m[0] == 'impactG' ? 1 : 0)} ${m[2]}'),
          ]),
      ]);
}

class SwingPainter extends CustomPainter {
  final List<Sample> s;
  final int contact;
  SwingPainter(this.s, this.contact);

  @override
  void paint(Canvas canvas, Size size) {
    if (s.length < 2) return;
    final p = findPhases(s, contact);
    double x(int i) => i / (s.length - 1) * size.width;
    canvas.drawRect(Rect.fromLTRB(x(p.onset), 0, x(p.contact), size.height),
        Paint()..color = const Color(0x33FFFFFF));
    final axis = Paint()
      ..color = Colors.grey
      ..strokeWidth = 1;
    canvas.drawLine(Offset(0, size.height / 2), Offset(size.width, size.height / 2), axis);
    canvas.drawLine(Offset(x(contact), 0), Offset(x(contact), size.height), axis);
    void line(double Function(Sample) f, double scale, Color c) {
      final path = Path();
      for (var i = 0; i < s.length; i++) {
        final y = size.height / 2 -
            (f(s[i]) / scale).clamp(-1.0, 1.0).toDouble() * size.height / 2;
        i == 0 ? path.moveTo(x(i), y) : path.lineTo(x(i), y);
      }
      canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2
            ..color = c);
    }

    line((e) => e.flex, 90, Colors.orange);
    line((e) => e.dev, 90, Colors.greenAccent);
    line((e) => e.rot, 90, Colors.lightBlueAccent);
    line((e) => e.handSpeed, 2000, Colors.white);
  }

  @override
  bool shouldRepaint(SwingPainter old) => old.s != s;
}

class PlayersPage extends StatelessWidget {
  final AppState app;
  const PlayersPage(this.app, {super.key});

  @override
  Widget build(BuildContext context) => ListView(children: [
        const ListTile(
            title: Text('Use initials only. Get consent before saving a child’s data.')),
        for (final p in app.store.profiles)
          ListTile(
            leading: Icon(p == app.profile ? Icons.check_circle : Icons.person),
            title: Text(p.initials),
            subtitle: Text(p.leftHanded ? 'Left-handed' : 'Right-handed'),
            onTap: app.recording != null ? null : () => app.change(() => app.profile = p),
            trailing: app.store.profiles.length == 1 || app.recording != null
                ? null
                : IconButton(
                    icon: const Icon(Icons.delete),
                    onPressed: () => remove(context, p)),
          ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: FilledButton(
              onPressed: () => add(context), child: const Text('Add player')),
        ),
      ]);

  Future<void> remove(BuildContext context, Profile p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete ${p.initials} and all their swings?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false), child: const Text('Keep')),
          TextButton(
              onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true) return;
    if (app.profile == p) {
      app.change(() => app.profile = app.store.profiles.firstWhere((o) => o != p));
    }
    await app.store.deleteProfile(p);
    app.change(() {});
  }

  Future<void> add(BuildContext context) async {
    final name = TextEditingController();
    var left = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: const Text('New player'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
                controller: name,
                maxLength: 6,
                decoration: const InputDecoration(labelText: 'Initials')),
            SwitchListTile(
                title: const Text('Left-handed'),
                value: left,
                onChanged: (v) => setLocal(() => left = v)),
          ]),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, true), child: const Text('Add')),
          ],
        ),
      ),
    );
    if (ok != true || name.text.trim().isEmpty) return;
    app.change(() {
      final p = Profile('p${DateTime.now().millisecondsSinceEpoch}', name.text.trim(), left);
      app.store.profiles.add(p);
      if (app.recording == null) app.profile = p;
      app.store.save();
    });
  }
}

class HistoryPage extends StatelessWidget {
  final AppState app;
  const HistoryPage(this.app, {super.key});

  @override
  Widget build(BuildContext context) {
    final mine = app.store.swings
        .where((s) => s.profileId == app.profile.id && s.stroke == app.stroke)
        .toList()
        .reversed
        .toList();
    final judged = mine.where((s) => s.verdict != 255).toList();
    final good = judged.where((s) => s.verdict == 0).length;
    return ListView(padding: const EdgeInsets.all(16), children: [
      Text('${sportLabel[app.sport]}'),
      DropdownButton<String>(
        isExpanded: true,
        value: app.stroke,
        items: [
          for (final k in app.strokeList)
            DropdownMenuItem(value: k, child: Text(strokeName(k))),
        ],
        onChanged: app.recording != null
            ? null
            : (v) => app.change(() => app.stroke = v!),
      ),
      RecentDots(mine),
      const SizedBox(height: 8),
      Text('${mine.length} swings saved', style: const TextStyle(fontSize: 16)),
      if (judged.isNotEmpty)
        Text('${(100 * good / judged.length).round()}% of judged swings in the green zone'),
      Builder(
        builder: (context) => FilledButton(
          onPressed: app.store.swings.isEmpty ? null : () => share(context),
          child: const Text('Export all data (CSV)'),
        ),
      ),
      Builder(
        builder: (context) => OutlinedButton(
          onPressed: mine.isEmpty ? null : () => shareText(context, buildReport(app, mine)),
          child: const Text('Share session report (text)'),
        ),
      ),
      if (mine.length > 1) ...[
        const SizedBox(height: 12),
        TrendCard(mine.reversed.toList()),
        const SizedBox(height: 12),
        const Text('Average ± spread (smaller spread = more consistent)'),
        for (final m in metricInfo)
          Row(children: [
            Expanded(child: Text(m[1])),
            Text(
                '${mean(mine.map((s) => s.metrics[m[0]]!).toList()).toStringAsFixed(1)} ± '
                '${deviation(mine.map((s) => s.metrics[m[0]]!).toList()).toStringAsFixed(1)} '
                '${m[2]}'),
          ]),
        const Divider(),
      ],
      for (final s in mine.take(50))
        ExpansionTile(
          key: ValueKey(s.id),
          leading: Icon(s.verdict == 255 ? Icons.help_outline : Icons.circle,
              color: s.verdict == 255 ? noneColor : levelColor(swingLevel(s))),
          title: Text(plainResult(s)),
          subtitle: Text(s.time.toString().substring(0, 19)),
          children: [
            ResultCard(s, app.target),
            ExpansionTile(
                title: const Text('Technical numbers'), children: [MetricTable(s.metrics)]),
            TextButton(
              onPressed: () async {
                await app.store.deleteSwing(s);
                app.change(() {
                  if (app.last == s) app.last = null;
                });
              },
              child: const Text('Delete this swing'),
            ),
          ],
        ),
    ]);
  }

  Future<void> share(BuildContext context) async {
    final box = context.findRenderObject() as RenderBox?;
    final paths = await app.store.export(app.store.swings);
    await SharePlus.instance.share(ShareParams(
      files: [for (final p in paths) XFile(p)],
      // needed for the share sheet on iPad
      sharePositionOrigin: box == null ? null : box.localToGlobal(Offset.zero) & box.size,
    ));
  }
}

class SensorPage extends StatelessWidget {
  final AppState app;
  const SensorPage(this.app, {super.key});
  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.all(16), children: [
        const Text('Direction check. Both lines should read about:\n'
            'Flat, palm down: 0 0 1\nFingers straight up: 1 0 0\n'
            'Handshake, thumb up: 0 1 0 (right arm) or 0 -1 0 (left arm)'),
        const SizedBox(height: 12),
        Text(app.device.raw, style: const TextStyle(fontSize: 22)),
        const Divider(),
        Text('Ball contact sensitivity: ${app.impactG.toStringAsFixed(1)}'),
        const Text('Raise it if swings without a ball are counted. Lower it if hits are missed.'),
        Slider(
          min: 1,
          max: 8,
          divisions: 28,
          value: app.impactG,
          onChanged: app.slide,
          onChangeEnd: (_) => app.push(),
        ),
        OutlinedButton(
            onPressed: () => app.device.send([66]), child: const Text('Test beep')),
      ]);
}
