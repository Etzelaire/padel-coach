// Extra screens: phases, trends, drills, reference library, reports, and
// placeholders for features that are not built yet.
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'data.dart';
import 'presets.dart';
import 'diagrams.dart';
import 'package:file_selector/file_selector.dart';
import 'package:path_provider/path_provider.dart';
import 'account.dart';
import 'main.dart';

void openPage(BuildContext context, AppState app, String title, Widget Function() body) {
  Navigator.of(context).push(MaterialPageRoute<void>(
    builder: (_) => ListenableBuilder(
      listenable: app,
      builder: (context, _) => Scaffold(appBar: AppBar(title: Text(title)), body: body()),
    ),
  ));
}

// ---------- swing phases ----------
class PhaseTable extends StatelessWidget {
  final List<Sample> s;
  final int contact;
  const PhaseTable(this.s, this.contact, {super.key});

  @override
  Widget build(BuildContext context) {
    final pts = phasePoints(s, contact);
    if (pts.isEmpty) return const SizedBox.shrink();
    return Table(
      columnWidths: const {0: FlexColumnWidth(2.4)},
      children: [
        const TableRow(children: [
          Text('Moment'), Text('Bend'), Text('Side'), Text('Twist'), Text('Hand'),
        ]),
        for (final p in pts)
          TableRow(children: [
            Text(p.name),
            Text('${p.flex.round()}°'),
            Text('${p.dev.round()}°'),
            Text('${p.rot.round()}°'),
            Text('${p.handSpeed.round()}'),
          ]),
      ],
    );
  }
}

// ---------- progress chart ----------
class TrendCard extends StatefulWidget {
  final List<Swing> swings; // oldest first
  const TrendCard(this.swings, {super.key});
  @override
  State<TrendCard> createState() => _TrendCardState();
}

class _TrendCardState extends State<TrendCard> {
  String key = 'flexAt';

  @override
  Widget build(BuildContext context) {
    final all = widget.swings;
    final list = all.length > 50 ? all.sublist(all.length - 50) : all;
    final values = <double>[for (final s in list) s.metrics[key] ?? 0.0];
    final unit = metricInfo.firstWhere((m) => m[0] == key)[2];
    var note = 'Need at least 4 swings for a trend.';
    if (values.length >= 4) {
      final half = values.length ~/ 2;
      final early = mean(values.sublist(0, half));
      final recent = mean(values.sublist(half));
      note = 'Earlier average ${early.toStringAsFixed(1)} $unit, '
          'recent average ${recent.toStringAsFixed(1)} $unit.';
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('Progress over the last 50 swings'),
      DropdownButton<String>(
        isExpanded: true,
        value: key,
        items: [
          for (final m in metricInfo) DropdownMenuItem(value: m[0], child: Text(m[1])),
        ],
        onChanged: (v) => setState(() => key = v!),
      ),
      SizedBox(
        height: 140,
        child: CustomPaint(size: Size.infinite, painter: TrendPainter(values)),
      ),
      Text(note),
    ]);
  }
}

class TrendPainter extends CustomPainter {
  final List<double> v;
  TrendPainter(this.v);

  @override
  void paint(Canvas canvas, Size size) {
    final frame = Paint()
      ..style = PaintingStyle.stroke
      ..color = Colors.grey;
    canvas.drawRect(Offset.zero & size, frame);
    if (v.length < 2) return;
    var lo = v.reduce((a, b) => a < b ? a : b);
    var hi = v.reduce((a, b) => a > b ? a : b);
    if (hi - lo < 1e-6) {
      lo -= 1;
      hi += 1;
    }
    double x(int i) => 8 + i / (v.length - 1) * (size.width - 16);
    double y(double e) => size.height - 8 - (e - lo) / (hi - lo) * (size.height - 16);
    final m = mean(v);
    canvas.drawLine(Offset(8, y(m)), Offset(size.width - 8, y(m)),
        Paint()..color = Colors.grey);
    final path = Path();
    for (var i = 0; i < v.length; i++) {
      i == 0 ? path.moveTo(x(i), y(v[i])) : path.lineTo(x(i), y(v[i]));
    }
    canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = Colors.orange);
    for (var i = 0; i < v.length; i++) {
      canvas.drawCircle(Offset(x(i), y(v[i])), 3, Paint()..color = Colors.orange);
    }
  }

  @override
  bool shouldRepaint(TrendPainter old) => true;
}

// ---------- text report ----------
String buildReport(AppState app, List<Swing> mine) {
  final b = StringBuffer();
  b.writeln('Wrist report');
  b.writeln('Date: ${DateTime.now().toString().substring(0, 16)}');
  b.writeln('Sport: ${sportLabel[app.sport]}');
  b.writeln('Player: ${app.profile.initials}');
  b.writeln('Stroke: ${strokeName(app.stroke)}');
  b.writeln('Swings: ${mine.length}');
  final judged = mine.where((s) => s.verdict != 255).toList();
  if (judged.isNotEmpty) {
    final good = judged.where((s) => s.verdict == 0).length;
    b.writeln('In range: ${(100 * good / judged.length).round()}% of ${judged.length} judged');
  } else {
    b.writeln('In range: no target set, so swings were not judged');
  }
  if (mine.length > 1) {
    b.writeln('');
    b.writeln('Focus metrics, average ± spread:');
    for (final k in focusFor(app.stroke)) {
      final values = [for (final s in mine) s.metrics[k] ?? 0.0];
      final unit = metricInfo.firstWhere((m) => m[0] == k)[2];
      b.writeln('- ${metricLabel(k)}: ${mean(values).toStringAsFixed(1)} ± '
          '${deviation(values).toStringAsFixed(1)} $unit');
    }
  }
  if (app.last != null && app.lastSamples.isNotEmpty) {
    b.writeln('');
    b.writeln('Last swing (bend, side tilt, twist in degrees):');
    for (final p in phasePoints(app.lastSamples, app.lastContact)) {
      b.writeln('- ${p.name}: ${p.flex.round()}, ${p.dev.round()}, ${p.rot.round()}');
    }
  }
  b.writeln('');
  b.writeln('Prototype sensor. Angles have not been checked against a reference system.');
  return b.toString();
}

Future<void> shareText(BuildContext context, String text) async {
  final box = context.findRenderObject() as RenderBox?;
  await SharePlus.instance.share(ShareParams(
    text: text,
    sharePositionOrigin: box == null ? null : box.localToGlobal(Offset.zero) & box.size,
  ));
}

// ---------- drills ----------
class DrillsPage extends StatelessWidget {
  final AppState app;
  final VoidCallback goPractice;
  const DrillsPage(this.app, this.goPractice, {super.key});

  @override
  Widget build(BuildContext context) {
    final list = <Drill>[...drillTemplates, ...app.store.drills]
        .where((d) => d.sport == app.sport)
        .toList();
    final active = app.drill;
    return ListView(padding: const EdgeInsets.all(16), children: [
      Text('Drills: ${sportLabel[app.sport]}', style: const TextStyle(fontSize: 22)),
      const Text('Starting templates, not validated. Each drill counts swings and how '
          'many land inside the target for that stroke, so record a target first.'),
      if (active != null)
        Card(
          child: ListTile(
            title: Text(active.title),
            subtitle: Text('${app.drillDone} of ${active.reps} swings · '
                '${app.drillGood} in range'),
            trailing: TextButton(onPressed: app.stopDrill, child: const Text('Stop')),
          ),
        ),
      for (final d in list)
        Card(
          child: ListTile(
            isThreeLine: true,
            title: Text(d.title),
            subtitle: Text('${strokeName(d.stroke)} · ${d.reps} swings\n${d.goal}'),
            trailing: FilledButton.tonal(
              onPressed: app.recording != null
                  ? null
                  : () {
                      app.startDrill(d);
                      goPractice();
                    },
              child: const Text('Start'),
            ),
            onLongPress: d.custom ? () => app.removeDrill(d) : null,
          ),
        ),
      const SizedBox(height: 8),
      FilledButton(onPressed: () => addDrill(context), child: const Text('Add custom drill')),
      const Text('Long-press a custom drill to delete it.'),
    ]);
  }

  Future<void> addDrill(BuildContext context) async {
    final title = TextEditingController();
    final goal = TextEditingController();
    final reps = TextEditingController(text: '10');
    var pick = strokeKeys(app.sport).first;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: const Text('New drill'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(controller: title, decoration: const InputDecoration(labelText: 'Name')),
              DropdownButton<String>(
                isExpanded: true,
                value: pick,
                items: [
                  for (final k in strokeKeys(app.sport))
                    DropdownMenuItem(value: k, child: Text(strokeName(k))),
                ],
                onChanged: (v) => setLocal(() => pick = v!),
              ),
              TextField(
                  controller: reps,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Swings')),
              TextField(controller: goal, decoration: const InputDecoration(labelText: 'Goal')),
            ]),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
            TextButton(
                onPressed: () => Navigator.pop(context, true), child: const Text('Add')),
          ],
        ),
      ),
    );
    if (ok != true || title.text.trim().isEmpty) return;
    final n = (int.tryParse(reps.text) ?? 10).clamp(1, 200).toInt();
    app.addDrill(Drill(
      id: 'c${DateTime.now().millisecondsSinceEpoch}',
      sport: app.sport,
      stroke: pick,
      title: title.text.trim(),
      goal: goal.text.trim(),
      reps: n,
      custom: true,
    ));
  }
}

// ---------- professional reference library ----------
String referenceTemplate(String sport) {
  final refs = <String, dynamic>{};
  for (final n in strokesFor(sport)) {
    refs[n] = {
      'flex': null, 'dev': null, 'rot': null, 'snap': null,
      'tolFlex': 15, 'tolDev': 15, 'tolRot': 20, 'tolSnap': 50, 'source': '',
    };
  }
  return const JsonEncoder.withIndent('  ')
      .convert({'sport': sport, 'version': 1, 'references': refs});
}

/// Reads a filled-in template. Strokes with any of the four values empty are skipped.
int importReferences(Store store, String text) {
  final j = jsonDecode(text) as Map<String, dynamic>;
  final sport = (j['sport'] as String?) ?? 'padel';
  if (!sports.contains(sport)) throw const FormatException('Unknown sport');
  final refs = j['references'] as Map<String, dynamic>;
  var count = 0;
  refs.forEach((name, v) {
    final m = v as Map<String, dynamic>;
    double? num0(String k) => (m[k] as num?)?.toDouble();
    final f = num0('flex'), dv = num0('dev'), r = num0('rot'), sn = num0('snap');
    if (f == null || dv == null || r == null || sn == null) return;
    store.targets['pro|${strokeKey(sport, name)}'] = Target(
      flex: f, dev: dv, rot: r, snap: sn,
      tolFlex: num0('tolFlex') ?? 15, tolDev: num0('tolDev') ?? 15,
      tolRot: num0('tolRot') ?? 20, tolSnap: num0('tolSnap') ?? 50,
    );
    count++;
  });
  return count;
}

class ReferencePage extends StatelessWidget {
  final AppState app;
  const ReferencePage(this.app, {super.key});

  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.all(16), children: [
        Text('Professional reference: ${sportLabel[app.sport]}',
            style: const TextStyle(fontSize: 22)),
        const Text('A few starting presets are built in (see below). Everything else is '
            'empty: record a professional with the sensor (Practice, Record pro '
            'reference), fill in the template and import it, or type values with '
            '"Edit target". A preset is only a copy, so you can change it freely.'),
        const SizedBox(height: 8),
        Wrap(spacing: 8, children: [
          Builder(
            builder: (context) => FilledButton(
              onPressed: () {
                final n = applyPresets(app.sport);
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                    content: Text(n == 0
                        ? 'Nothing to add: those strokes already have a reference'
                        : 'Added $n presets to empty strokes')));
              },
              child: const Text('Add all presets to empty strokes'),
            ),
          ),
          Builder(
            builder: (context) => FilledButton.tonal(
              onPressed: () => shareText(context, referenceTemplate(app.sport)),
              child: const Text('Share empty template'),
            ),
          ),
          FilledButton.tonal(
              onPressed: () => importDialog(context), child: const Text('Import filled template')),
        ]),
        const SizedBox(height: 4),
        const Text(noPresetNote, style: TextStyle(fontSize: 12)),
        const ExpansionTile(
          title: Text('What do bend, side tilt and twist mean?'),
          childrenPadding: EdgeInsets.all(8),
          children: [WristGuide()],
        ),
        const Divider(),
        for (final k in strokeKeys(app.sport))
          Builder(builder: (context) {
            final t = app.store.targets['pro|$k'];
            final p = presetFor(k);
            final isPreset = p != null && p.matches(t);
            return ListTile(
              leading: Icon(t == null ? Icons.radio_button_unchecked : Icons.check_circle),
              title: Text(strokeName(k)),
              subtitle: Text(t == null
                  ? (p == null ? 'Empty' : 'Empty. Preset available: ${p.title}')
                  : '${isPreset ? 'Preset. ' : ''}${targetText(t)}'),
              trailing: p == null
                  ? null
                  : isPreset
                      ? const Icon(Icons.verified_outlined)
                      : TextButton(
                          onPressed: () => confirmPreset(context, p, t != null),
                          child: const Text('Use preset')),
              onTap: () => showStrokeInfo(context, k, p),
            );
          }),
      ]);

  /// Only the values that are judged.
  static String targetText(Target t) => [
        if (t.useFlex) 'bend ${t.flex.round()}±${t.tolFlex.round()}',
        if (t.useDev) 'side ${t.dev.round()}±${t.tolDev.round()}',
        if (t.useRot) 'twist ${t.rot.round()}±${t.tolRot.round()}',
        if (t.useSnap) 'snap ${t.snap.round()}±${t.tolSnap.round()} ms',
      ].join(', ');

  void usePreset(Preset p) {
    app.store.targets['pro|${p.key}'] = p.toTarget();
    app.store.usePro.add(app.ownKeyFor(p.key));
    app.store.save();
    app.change(() {});
  }

  /// Fills reference slots that are still empty. A stroke where the player already has
  /// their own target keeps using it.
  int applyPresets(String sport) {
    var n = 0;
    for (final p in presets.where((p) => p.sport == sport)) {
      if (app.store.targets.containsKey('pro|${p.key}')) continue;
      app.store.targets['pro|${p.key}'] = p.toTarget();
      if (!app.store.targets.containsKey(app.ownKeyFor(p.key))) {
        app.store.usePro.add(app.ownKeyFor(p.key));
      }
      n++;
    }
    if (n > 0) {
      app.store.save();
      app.change(() {});
    }
    return n;
  }

  Future<void> confirmPreset(BuildContext context, Preset p, bool replaces) async {
    if (replaces) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Replace the current reference?'),
          content: Text('${strokeName(p.key)} already has a reference (recorded, '
              'imported or typed). The preset will replace it.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, false), child: const Text('Keep')),
            TextButton(
                onPressed: () => Navigator.pop(context, true), child: const Text('Replace')),
          ],
        ),
      );
      if (ok != true) return;
    }
    usePreset(p);
  }

  void showStrokeInfo(BuildContext context, String key, Preset? p) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(p?.title ?? strokeName(key)),
        content: SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            StrokeSequence(strokeName(key), padel: !key.startsWith('tennis:')),
            if (p != null) ...[
            const Divider(),
            Text(p.evidenceLabel, style: const TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Text(targetText(p.toTarget())),
            const SizedBox(height: 8),
            Text(p.note),
            const SizedBox(height: 8),
            Text('Source: ${p.source}\n${p.url}', style: const TextStyle(fontSize: 12)),
            ],
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
        ],
      ),
    );
  }

  Future<void> importDialog(BuildContext context) async {
    final box = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Paste the filled template'),
        content: TextField(controller: box, maxLines: 8),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(context, true), child: const Text('Import')),
        ],
      ),
    );
    if (ok != true) return;
    String msg;
    try {
      final n = importReferences(app.store, box.text);
      await app.store.save();
      app.change(() {});
      msg = 'Imported $n strokes';
    } catch (e) {
      msg = 'Could not read that text. Check the template format.';
    }
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    }
  }
}

// ---------- More tab ----------
class Placeholder0 {
  final String title, summary, ready;
  final List<String> needs;
  const Placeholder0(this.title, this.summary, this.ready, this.needs);
}

const placeholders = [
  Placeholder0(
    '3D hand and forearm model',
    'A moving 3D hand that copies the wrist during a swing, with target zones shown on it.',
    'The angle data for every swing is already saved (bend, side tilt, twist, every 5 ms).',
    ['A 3D hand and forearm model file', 'A 3D drawing screen that follows the saved angles'],
  ),
  Placeholder0(
    'Video sync',
    'Record or import a swing video and play it next to the angle curves, frame by frame.',
    'Swing timing from contact is saved, so a video can be lined up later.',
    ['Video recording or import', 'A way to line up the video with contact', 'Consent from players and parents'],
  ),
  Placeholder0(
    'Coach dashboard and cloud sync',
    'Several players in one place, shared between coach and player devices.',
    'Players, swings and targets are stored on this phone and can be exported as CSV.',
    ['A server and sign-in', 'Privacy and consent rules for children', 'Sync between devices'],
  ),
  Placeholder0(
    'PDF reports and sharing with parents',
    'A formatted progress report with charts.',
    'A text report can already be shared from History.',
    ['A PDF layout', 'Choice of what to include'],
  ),
  Placeholder0(
    'Automatic stroke recognition',
    'The app picks the stroke by itself instead of you choosing it.',
    'Every swing is saved with its stroke, which can later become training data.',
    ['Many labelled swings per stroke', 'A tested recognition method'],
  ),
  Placeholder0(
    'Level benchmarks',
    'Compare a player with beginner, club and professional groups.',
    'The reference library accepts any numbers you fill in.',
    ['Measured data from many players', 'Agreement on how to group them'],
  ),
  Placeholder0(
    'Vibration on the stick',
    'Feel the feedback on the arm as well as hearing it.',
    'The phone can vibrate after each judged swing (switch above).',
    ['Check whether the stick or a small add-on has a vibration motor', 'Firmware command for it'],
  ),
];

class MorePage extends StatelessWidget {
  final AppState app;
  const MorePage(this.app, {super.key});

  Future<void> saveToPhone(BuildContext context) async {
    final bytes = await app.store.backupBytes();
    final d = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    final name = 'padel-wrist-backup-${d.year}${two(d.month)}${two(d.day)}.json';
    final tmp = await getTemporaryDirectory();
    final file = File('${tmp.path}/$name');
    await file.writeAsBytes(bytes, flush: true);
    if (!context.mounted) return;
    final box = context.findRenderObject() as RenderBox?;
    // the phone's share sheet has "Save to device / Files / Drive": pick one to keep the file
    await SharePlus.instance.share(ShareParams(
      files: [XFile(file.path, mimeType: 'application/json')],
      subject: name,
      sharePositionOrigin: box == null ? null : box.localToGlobal(Offset.zero) & box.size,
    ));
  }

  Future<void> loadFromPhone(BuildContext context) async {
    final picked = await openFile();
    if (picked == null) return;
    final bytes = await picked.readAsBytes();
    if (!context.mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Replace everything with this backup?'),
        content: const Text('All players, swings, targets and drills on this phone are '
            'replaced by the ones in the file.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(context, true), child: const Text('Replace')),
        ],
      ),
    );
    if (ok != true) return;
    final err = await app.store.restoreFromBackup(bytes);
    app.change(() {});
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(err ?? 'Backup loaded')));
    }
  }

  Future<void> restoreBackup(BuildContext context) async {
    final n = await app.store.snapshotCount();
    if (!context.mounted) return;
    if (n == 0) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('No automatic backup yet')));
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Restore the newest daily copy?'),
        content: const Text('Players, swings and targets on this phone are replaced by '
            'the newest daily copy. Swings recorded since then are lost from the list.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(context, true), child: const Text('Restore')),
        ],
      ),
    );
    if (ok != true) return;
    final done = await app.store.restoreLatestSnapshot();
    app.change(() {});
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(done ? 'Restored' : 'The backup could not be read')));
    }
  }

  @override
  Widget build(BuildContext context) => ListView(children: [
        ListTile(
          leading: const Icon(Icons.account_circle),
          title: Text(app.account.signedIn ? 'Account: ${app.account.name}' : 'Sign in or create account'),
          subtitle: Text(app.account.signedIn
              ? (app.account.message.isEmpty ? 'Tap to sync, share a code, or sign out' : app.account.message)
              : 'Keep your swings safe and see them over time'),
          onTap: () => openPage(context, app, 'Account', () => AccountPage(app)),
        ),
        const Divider(),
        const ListTile(title: Text('Working now')),
        ListTile(
          leading: const Icon(Icons.sensors),
          title: const Text('Sensors and direction check'),
          onTap: () => openPage(context, app, 'Sensors', () => SensorPage(app)),
        ),
        ListTile(
          leading: const Icon(Icons.workspace_premium),
          title: const Text('Professional reference library'),
          onTap: () => openPage(context, app, 'Reference', () => ReferencePage(app)),
        ),
        ListTile(
          leading: const Icon(Icons.save_alt),
          title: const Text('Save all data to this phone'),
          subtitle: const Text('Makes one backup file. In the menu that opens choose Save to '
              'device, Files or Drive. It then survives deleting the app.'),
          onTap: () => saveToPhone(context),
        ),
        ListTile(
          leading: const Icon(Icons.upload_file),
          title: const Text('Load a saved backup file'),
          subtitle: const Text('Brings back everything from a file saved above'),
          onTap: () => loadFromPhone(context),
        ),
        ListTile(
          leading: const Icon(Icons.history),
          title: const Text('Restore from automatic backup'),
          subtitle: const Text('Daily copies are kept on this phone for two weeks'),
          onTap: () => restoreBackup(context),
        ),
        SwitchListTile(
          secondary: const Icon(Icons.vibration),
          title: const Text('Phone vibration after each swing'),
          subtitle: const Text('Short for in range, long for out of range'),
          value: app.phoneHaptic,
          onChanged: (v) => app.change(() => app.phoneHaptic = v),
        ),
        ListTile(
          leading: const Icon(Icons.info_outline),
          title: const Text('How the angles work, and limits'),
          onTap: () => openPage(context, app, 'About', () => const AboutPage()),
        ),
        const Divider(),
        const ListTile(title: Text('Placeholders: not built yet')),
        for (final p in placeholders)
          ListTile(
            leading: const Icon(Icons.hourglass_empty),
            title: Text(p.title),
            subtitle: Text(p.summary),
            onTap: () => openPage(context, app, p.title, () => PlaceholderPage(p)),
          ),
      ]);
}

class PlaceholderPage extends StatelessWidget {
  final Placeholder0 p;
  const PlaceholderPage(this.p, {super.key});
  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.all(16), children: [
        Text(p.title, style: const TextStyle(fontSize: 22)),
        const SizedBox(height: 8),
        const Text('Status: placeholder, not built yet.'),
        const SizedBox(height: 8),
        Text(p.summary),
        const SizedBox(height: 16),
        const Text('Already in place'),
        Text(p.ready),
        const SizedBox(height: 16),
        const Text('Still needed'),
        for (final n in p.needs) Text('• $n'),
      ]);
}

class AboutPage extends StatelessWidget {
  const AboutPage({super.key});
  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.all(16), children: const [
        Text('Angles are measured between a sensor on the back of the hand and a sensor on '
            'the forearm, after you press Zero with the arm flat and the wrist straight.'),
        SizedBox(height: 12),
        Text('Bend: bending the wrist toward the palm. Side tilt: bending toward '
            'the thumb. Twist: turning the palm down or inward.'),
        SizedBox(height: 12),
        Text('Limits: this is a prototype. The angles have not been checked against a '
            'reference system, so do not treat them as exact. They drift over time, so zero '
            'often. The hand sensor reads up to about 157 m/s² (16 g), which hard hits can exceed, and the '
            'swing is then marked as clipped.'),
        SizedBox(height: 12),
        Text('Twist is unreliable when the arm points nearly straight up. Focus metrics '
            'per stroke are starting suggestions, not validated coaching rules.'),
        SizedBox(height: 12),
        Text('Use initials only and get consent before saving a child’s data.'),
      ]);
}

// ---------- recorded banner ----------
class SwingBanner extends StatelessWidget {
  final AppState app;
  const SwingBanner(this.app, {super.key});

  @override
  Widget build(BuildContext context) {
    final sw = app.last!;
    final judged = sw.verdict != 255;
    final good = sw.verdict == 0;
    final color = !judged ? Colors.blueGrey : (good ? Colors.green : Colors.redAccent);
    final label = !judged
        ? 'NOT JUDGED (no target set)'
        : (good ? 'IN THE GREEN ZONE' : 'OUTSIDE THE ZONE');
    final t = sw.time;
    String two(int n) => n.toString().padLeft(2, '0');
    final kind = sw.flags & 2 != 0 ? 'practice swing (no ball)' : 'ball hit';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Icon(Icons.check_circle, color: Colors.green),
            const SizedBox(width: 8),
            Expanded(
              child: Text('Swing ${app.swingCount} recorded and saved',
                  style: const TextStyle(fontSize: 18)),
            ),
          ]),
          Text('${strokeName(sw.stroke)} · $kind · ${two(t.hour)}:${two(t.minute)}:${two(t.second)}'),
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
            decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(8)),
            child: Text(label,
                style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
          ),
        ]),
      ),
    );
  }
}

// ---------- range image ----------
const _gold = Color(0xFFFFC107);

class RangeCard extends StatelessWidget {
  final List<Sample> s;
  final int contact;
  final Target? target;
  const RangeCard(this.s, this.contact, this.target, {super.key});

  @override
  Widget build(BuildContext context) {
    if (s.isEmpty) return const SizedBox.shrink();
    final i0 = (contact - 60).clamp(0, s.length - 1);
    final i1 = (contact + 25).clamp(0, s.length - 1);
    final w = s.sublist(i0, i1 + 1);
    final c = s[contact.clamp(0, s.length - 1)];
    final t = target;

    double lo(Iterable<double> v) => v.reduce((a, b) => a < b ? a : b);
    double hi(Iterable<double> v) => v.reduce((a, b) => a > b ? a : b);
    final rows = <_Row>[
      _Row('Bend', Colors.orange, w.map((e) => e.flex).toList(), c.flex,
          t != null && t.useFlex ? t.flex : null, t?.tolFlex),
      _Row('Side tilt', Colors.greenAccent, w.map((e) => e.dev).toList(), c.dev,
          t != null && t.useDev ? t.dev : null, t?.tolDev),
      _Row('Twist', Colors.lightBlueAccent, w.map((e) => e.rot).toList(), c.rot,
          t != null && t.useRot ? t.rot : null, t?.tolRot),
    ];
    var ext = 40.0;
    for (final r in rows) {
      ext = [ext, lo(r.values).abs(), hi(r.values).abs(),
          if (r.center != null) r.center!.abs() + r.tol!].reduce((a, b) => a > b ? a : b);
    }
    ext = ((ext / 10).ceil() * 10).clamp(40, 120).toDouble();

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Where the wrist moved', style: TextStyle(fontSize: 18)),
          Text(t == null
              ? 'No golden zone yet. Record a target to see it.'
              : 'Gold = your preferred zone. Green dot = contact inside it, red = outside.'),
          const SizedBox(height: 8),
          Center(
            child: AspectRatio(
              aspectRatio: 1.15,
              child: CustomPaint(
                size: Size.infinite,
                painter: _PathPainter(w, w.indexOf(c) < 0 ? w.length - 1 : w.indexOf(c), c, t, ext),
              ),
            ),
          ),
          const Text('Horizontal: bend. Vertical: side tilt. Line fades in from the start; '
              'white ring = start.',
              style: TextStyle(fontSize: 12)),
          const SizedBox(height: 8),
          for (final r in rows) ...[
            Text(r.summary()),
            SizedBox(
              height: 38,
              child: CustomPaint(size: Size.infinite, painter: _BarPainter(r, ext)),
            ),
          ],
        ]),
      ),
    );
  }
}

class _Row {
  final String name;
  final Color color;
  final List<double> values;
  final double contact;
  final double? center, tol;
  _Row(this.name, this.color, this.values, this.contact, this.center, this.tol);
  double get min => values.reduce((a, b) => a < b ? a : b);
  double get max => values.reduce((a, b) => a > b ? a : b);
  bool get hasZone => center != null && tol != null;
  bool get contactIn => hasZone && (contact - center!).abs() <= tol!;
  bool get allIn => hasZone && min >= center! - tol! && max <= center! + tol!;
  String summary() {
    final base = '$name: moved ${min.round()}° to ${max.round()}°, contact ${contact.round()}°';
    if (!hasZone) return base;
    final zone = '${(center! - tol!).round()}° to ${(center! + tol!).round()}°';
    final verdict = contactIn
        ? (allIn ? 'inside the golden zone all the way' : 'contact inside, path partly outside')
        : 'contact OUTSIDE the golden zone';
    return '$base. Golden $zone: $verdict';
  }
}

class _BarPainter extends CustomPainter {
  final _Row r;
  final double ext;
  _BarPainter(this.r, this.ext);

  @override
  void paint(Canvas canvas, Size size) {
    double x(double v) => (v + ext) / (2 * ext) * size.width;
    final mid = size.height / 2;
    final track = Paint()..color = Colors.white12;
    canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTRB(0, mid - 3, size.width, mid + 3),
            const Radius.circular(3)),
        track);
    if (r.hasZone) {
      canvas.drawRect(
          Rect.fromLTRB(x(r.center! - r.tol!), mid - 14, x(r.center! + r.tol!), mid + 14),
          Paint()..color = _gold.withOpacity(0.35));
      final edge = Paint()
        ..color = _gold
        ..strokeWidth = 2;
      canvas.drawLine(Offset(x(r.center! - r.tol!), mid - 14), Offset(x(r.center! - r.tol!), mid + 14), edge);
      canvas.drawLine(Offset(x(r.center! + r.tol!), mid - 14), Offset(x(r.center! + r.tol!), mid + 14), edge);
    }
    final moved = !r.hasZone
        ? r.color
        : (r.allIn ? Colors.green : (r.contactIn ? Colors.amber : Colors.redAccent));
    canvas.drawRRect(
        RRect.fromRectAndRadius(
            Rect.fromLTRB(x(r.min), mid - 6, x(r.max).clamp(x(r.min) + 3, size.width).toDouble(), mid + 6),
            const Radius.circular(6)),
        Paint()..color = moved);
    canvas.drawLine(Offset(x(0), mid - 16), Offset(x(0), mid + 16),
        Paint()..color = Colors.white54);
    canvas.drawCircle(Offset(x(r.contact), mid), 7,
        Paint()..color = r.hasZone ? (r.contactIn ? Colors.green : Colors.redAccent) : Colors.white);
    canvas.drawCircle(Offset(x(r.contact), mid), 7,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2);
  }

  @override
  bool shouldRepaint(covariant _BarPainter old) => true;
}

class _PathPainter extends CustomPainter {
  final List<Sample> w;
  final int ci;
  final Sample contact;
  final Target? t;
  final double ext;
  _PathPainter(this.w, this.ci, this.contact, this.t, this.ext);

  @override
  void paint(Canvas canvas, Size size) {
    final side = size.shortestSide;
    final ox = (size.width - side) / 2;
    Offset p(double flex, double dev) => Offset(
        ox + (flex + ext) / (2 * ext) * side, side - (dev + ext) / (2 * ext) * side);
    final frame = Rect.fromLTWH(ox, 0, side, side);
    canvas.drawRect(frame, Paint()..color = Colors.white10);
    final grid = Paint()
      ..color = Colors.white24
      ..strokeWidth = 1;
    canvas.drawLine(p(-ext, 0), p(ext, 0), grid);
    canvas.drawLine(p(0, -ext), p(0, ext), grid);

    final tt = t;
    var inZone = false;
    if (tt != null && tt.useFlex && tt.useDev) {
      final a = p(tt.flex - tt.tolFlex, tt.dev + tt.tolDev);
      final b = p(tt.flex + tt.tolFlex, tt.dev - tt.tolDev);
      final zone = Rect.fromPoints(a, b);
      canvas.drawRect(zone, Paint()..color = _gold.withOpacity(0.3));
      canvas.drawRect(
          zone,
          Paint()
            ..color = _gold
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.5);
      inZone = (contact.flex - tt.flex).abs() <= tt.tolFlex &&
          (contact.dev - tt.dev).abs() <= tt.tolDev;
    }
    for (var i = 1; i < w.length; i++) {
      final f = i / w.length;
      canvas.drawLine(
          p(w[i - 1].flex, w[i - 1].dev),
          p(w[i].flex, w[i].dev),
          Paint()
            ..color = Colors.white.withOpacity(0.2 + 0.8 * f)
            ..strokeWidth = 3
            ..strokeCap = StrokeCap.round);
    }
    canvas.drawCircle(
        p(w.first.flex, w.first.dev),
        6,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2);
    final cp = p(contact.flex, contact.dev);
    canvas.drawCircle(cp, 9,
        Paint()..color = tt == null ? Colors.white : (inZone ? Colors.green : Colors.redAccent));
    canvas.drawCircle(
        cp,
        9,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2);
  }

  @override
  bool shouldRepaint(covariant _PathPainter old) => true;
}
