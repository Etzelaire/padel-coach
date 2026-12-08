// Guided setup for each stroke: connect, set a reference, practice and compare.
import 'package:flutter/material.dart';
import 'data.dart';
import 'extras.dart';
import 'main.dart';
import 'wrist.dart';

class StrokeSetupCard extends StatelessWidget {
  final AppState app;
  final VoidCallback onEdit;
  const StrokeSetupCard(this.app, this.onEdit, {super.key});

  String zoneText(Target t) {
    final parts = <String>[
      if (t.useFlex) 'Bend ${t.flex.round()}° ±${t.tolFlex.round()}',
      if (t.useDev) 'Side tilt ${t.dev.round()}° ±${t.tolDev.round()}',
      if (t.useRot) 'Twist ${t.rot.round()}° ±${t.tolRot.round()}',
      if (t.useSnap) 'Snap timing ${t.snap.round()} ±${t.tolSnap.round()} ms',
    ];
    return parts.join('\n');
  }

  Widget step(bool done, int n, String title, List<Widget> body) => Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CircleAvatar(
            radius: 14,
            backgroundColor: done ? Colors.green : Colors.white24,
            child: done
                ? const Icon(Icons.check, size: 18, color: Colors.white)
                : Text('$n'),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              ...body,
            ]),
          ),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final d = app.device;
    final t = app.target;
    final rec = app.recording;
    final name = strokeName(app.stroke);
    final ready = d.connected && d.zeroed;
    final hasOwn = app.store.targets.containsKey(app.ownKey);
    final hasPro = app.store.targets.containsKey(app.proKey);

    final step1 = step(ready, 1, 'Connect and zero', [
      Text(!d.connected
          ? 'Switch the stick on, then tap Connect at the top.'
          : (!d.zeroed
              ? 'Rest your arm flat, palm down, wrist straight, then tap Zero. '
                  'All angles are measured from this position.'
              : 'Connected and zeroed.')),
    ]);

    late final Widget step2;
    if (rec != null) {
      final who = rec == 'pro' ? 'the pro reference' : 'your reference';
      step2 = step(false, 2, 'Recording $who', [
        Text('Swing ${app.recorded + 1} of 5. Hit your best, most typical $name. '
            'These swings are not judged; they are averaged to make the reference.'),
        const SizedBox(height: 6),
        LinearProgressIndicator(value: app.recorded / 5),
        TextButton(onPressed: app.cancelRecording, child: const Text('Cancel')),
      ]);
    } else if (t == null) {
      step2 = step(false, 2, 'Set your reference for $name', [
        const Text('A reference is the wrist position you want to copy. It is measured at the '
            'moment of contact. Pick where it comes from:'),
        const SizedBox(height: 8),
        FilledButton.icon(
          icon: const Icon(Icons.fiber_manual_record),
          onPressed: ready ? () => app.startRecording('own') : null,
          label: const Text('Record my best 5 swings'),
        ),
        const SizedBox(height: 6),
        OutlinedButton.icon(
          icon: const Icon(Icons.workspace_premium),
          onPressed: () {
            if (hasPro) {
              app.change(() {
                app.store.usePro.add(app.ownKey);
                app.store.save();
              });
            } else {
              openPage(context, app, 'Reference library', () => ReferencePage(app));
            }
          },
          label: Text(hasPro ? 'Use the pro reference' : 'Add a pro reference'),
        ),
        if (!ready) const Text('Connect and zero first to record.', style: TextStyle(fontSize: 12)),
      ]);
    } else {
      step2 = step(true, 2, 'Reference set', [
        Text(app.usingPro ? 'Comparing with: a pro reference' : 'Comparing with: your own best swings'),
        const SizedBox(height: 4),
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
              color: Colors.amber.withOpacity(0.15), borderRadius: BorderRadius.circular(8)),
          child: Text('Gold zone\n${zoneText(t)}'),
        ),
        const SizedBox(height: 6),
        if (hasOwn && hasPro)
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'own', label: Text('Mine')),
              ButtonSegment(value: 'pro', label: Text('Pro')),
            ],
            selected: {app.usingPro ? 'pro' : 'own'},
            onSelectionChanged: (v) => app.change(() {
              v.first == 'pro' ? app.store.usePro.add(app.ownKey) : app.store.usePro.remove(app.ownKey);
              app.store.save();
            }),
          ),
        Wrap(spacing: 8, children: [
          TextButton(
            onPressed: ready ? () => app.startRecording('own') : null,
            child: const Text('Record mine again'),
          ),
          if (!hasPro)
            TextButton(
              onPressed: () =>
                  openPage(context, app, 'Reference library', () => ReferencePage(app)),
              child: const Text('Add a pro reference'),
            ),
          TextButton(onPressed: onEdit, child: const Text('Edit numbers')),
        ]),
      ]);
    }

    final step3 = step(false, 3, 'Practice and compare', [
      const Text('Hit swings. After each one you see IN RANGE or what to fix, and a picture of '
          'where your wrist was against the gold zone.'),
      TextButton(
        onPressed: () => openPage(context, app, 'How you are compared', () => const HowComparedPage()),
        child: const Text('How am I compared?'),
      ),
    ]);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('$name: set up in 3 steps', style: const TextStyle(fontSize: 18)),
          const SizedBox(height: 10),
          step1,
          step2,
          step3,
        ]),
      ),
    );
  }
}

class HowComparedPage extends StatelessWidget {
  const HowComparedPage({super.key});

  Widget h(String s) => Padding(
        padding: const EdgeInsets.only(top: 16, bottom: 4),
        child: Text(s, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
      );

  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.all(16), children: [
        h('1. The reference'),
        const Text('A reference is the wrist position you want to repeat, one for each stroke. '
            'It comes from either your own best swings or a pro reference. Each stroke has '
            'its own reference.'),
        h('2. How you record your own'),
        const Text('Zero the stick, choose the stroke, then tap Record my best 5 swings. Hit five '
            'good, typical swings of that stroke. The app takes the wrist angles at the moment '
            'of contact for each swing and averages them.\n\n'
            'Record when you feel your technique is good, warmed up and relaxed. Record again '
            'if you change racket, grip or technique.'),
        h('3. The gold zone'),
        const Text('The average becomes the centre of the zone. The width of the zone comes from '
            'how much your five swings differed: steady swings give a narrow zone, varied swings '
            'a wider one. You can edit the numbers by hand.'),
        const SizedBox(height: 8),
        Center(child: WristGauge(14, Colors.orange, center: 10, tol: 8, size: 140)),
        const Center(child: Text('Example: reference 10° with ±8° gives gold from 2° to 18°.')),
        h('4. How each swing is compared'),
        const Text('For every swing the app reads Bend, Side tilt and Twist at the moment of '
            'contact, and compares each with the gold zone.\n\n'
            '• All inside: IN RANGE (green).\n'
            '• Any outside: it names what to fix, such as bending or rotation (red).\n'
            '• Snap timing is also checked if it is switched on.\n\n'
            'Without a reference, swings are recorded but not judged.'),
        h('5. Own versus pro'),
        const Text('Your own reference shows if you repeat your best swing. A pro reference shows '
            'how close you are to a professional. You can switch between them for each stroke.'),
        h('6. After the swing'),
        const Text('You get a banner with the verdict, dials for each moment of the swing, a '
            'picture of the path of your wrist against the gold zone, and a table of the angles. '
            'The History tab shows progress over time.'),
        h('Good to know'),
        const Text('These are early tools and not validated against a reference system. Use them '
            'as a guide for repeating your own technique, and ask a coach about what is right '
            'for you.'),
      ]);
}
