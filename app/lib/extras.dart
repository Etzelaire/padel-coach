// Extra screens: phases, trends, drills, reference library, reports, and
// placeholders for features that are not built yet.
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'data.dart';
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
          Text('Moment'), Text('Flex'), Text('Radial'), Text('Pron.'), Text('Hand'),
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
    b.writeln('Last swing (flex, radial, pronation in degrees):');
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
        const Text('Empty on purpose: no professional data is built in. Fill it by '
            'recording a professional with the sensor (Practice, Record pro reference), '
            'or fill in the template and import it.'),
        const SizedBox(height: 8),
        Wrap(spacing: 8, children: [
          Builder(
            builder: (context) => FilledButton.tonal(
              onPressed: () => shareText(context, referenceTemplate(app.sport)),
              child: const Text('Share empty template'),
            ),
          ),
          FilledButton.tonal(
              onPressed: () => importDialog(context), child: const Text('Import filled template')),
        ]),
        const Divider(),
        for (final k in strokeKeys(app.sport))
          Builder(builder: (context) {
            final t = app.store.targets['pro|$k'];
            return ListTile(
              leading: Icon(t == null ? Icons.radio_button_unchecked : Icons.check_circle),
              title: Text(strokeName(k)),
              subtitle: Text(t == null
                  ? 'Empty'
                  : 'flex ${t.flex.round()}±${t.tolFlex.round()}, '
                      'radial ${t.dev.round()}±${t.tolDev.round()}, '
                      'pronation ${t.rot.round()}±${t.tolRot.round()}, '
                      'snap ${t.snap.round()}±${t.tolSnap.round()} ms'),
            );
          }),
      ]);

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
    'The angle data for every swing is already saved (flexion, radial deviation, pronation, every 5 ms).',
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

  @override
  Widget build(BuildContext context) => ListView(children: [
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
        Text('Flexion: bending the wrist toward the palm. Radial deviation: bending toward '
            'the thumb. Pronation: turning the palm down or inward.'),
        SizedBox(height: 12),
        Text('Limits: this is a prototype. The angles have not been checked against a '
            'reference system, so do not treat them as exact. They drift over time, so zero '
            'often. The hand sensor reads up to 16 g, which hard hits can exceed, and the '
            'swing is then marked as clipped.'),
        SizedBox(height: 12),
        Text('Pronation is unreliable when the arm points nearly straight up. Focus metrics '
            'per stroke are starting suggestions, not validated coaching rules.'),
        SizedBox(height: 12),
        Text('Use initials only and get consent before saving a child’s data.'),
      ]);
}
