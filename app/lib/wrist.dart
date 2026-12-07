// Wrist position gauges: live view and swing-moment cards.
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'data.dart';
import 'main.dart';

const _goldColor = Color(0xFFFFC107);

/// One metric: name, short axis hint, value reader and target reader.
class _Metric {
  final String name, plus, minus;
  final Color color;
  const _Metric(this.name, this.plus, this.minus, this.color);
}

const _metrics = [
  _Metric('Bend', 'toward palm', 'back of hand', Colors.orange),
  _Metric('Side tilt', 'toward thumb', 'toward pinky', Colors.greenAccent),
  _Metric('Twist', 'palm down/in', 'palm up/out', Colors.lightBlueAccent),
];

double _valueOf(int m, double flex, double dev, double rot) => [flex, dev, rot][m];

/// Target centre and tolerance for metric m, or null when it is not used.
({double center, double tol})? _zone(int m, Target? t) {
  if (t == null) return null;
  switch (m) {
    case 0:
      return t.useFlex ? (center: t.flex, tol: t.tolFlex) : null;
    case 1:
      return t.useDev ? (center: t.dev, tol: t.tolDev) : null;
    default:
      return t.useRot ? (center: t.rot, tol: t.tolRot) : null;
  }
}

// ---------- the dial ----------
class WristGauge extends StatelessWidget {
  final double value;
  final double? center, tol;
  final Color accent;
  final double size;
  const WristGauge(this.value, this.accent,
      {this.center, this.tol, this.size = 110, super.key});

  bool get hasZone => center != null && tol != null;
  bool get inside => hasZone && (value - center!).abs() <= tol!;

  @override
  Widget build(BuildContext context) {
    final state = !hasZone ? Colors.white : (inside ? Colors.greenAccent : Colors.redAccent);
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _DialPainter(value, center, tol, accent, state)),
    );
  }
}

class _DialPainter extends CustomPainter {
  final double value;
  final double? center, tol;
  final Color accent, state;
  _DialPainter(this.value, this.center, this.tol, this.accent, this.state);

  // 0 degrees is straight up; plus/minus 90 degrees of wrist covers 240 degrees of dial.
  double ang(double v) => -math.pi / 2 + v.clamp(-90, 90) / 90 * (2 * math.pi / 3);

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final r = size.shortestSide / 2 - 8;
    final rect = Rect.fromCircle(center: c, radius: r);
    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 10
      ..strokeCap = StrokeCap.round
      ..color = Colors.white12;
    canvas.drawArc(rect, ang(-90), ang(90) - ang(-90), false, track);

    if (center != null && tol != null) {
      final lo = (center! - tol!).clamp(-90, 90).toDouble();
      final hi = (center! + tol!).clamp(-90, 90).toDouble();
      canvas.drawArc(
          rect,
          ang(lo),
          ang(hi) - ang(lo),
          false,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 10
            ..strokeCap = StrokeCap.butt
            ..color = _goldColor.withOpacity(0.9));
    }

    final tick = Paint()
      ..color = Colors.white38
      ..strokeWidth = 1.5;
    for (final v in [-90, -45, 0, 45, 90]) {
      final a = ang(v.toDouble());
      canvas.drawLine(c + Offset(math.cos(a), math.sin(a)) * (r - 11),
          c + Offset(math.cos(a), math.sin(a)) * (r - 17), tick);
    }

    final a = ang(value);
    final tip = c + Offset(math.cos(a), math.sin(a)) * (r - 18);
    canvas.drawLine(
        c,
        tip,
        Paint()
          ..color = state
          ..strokeWidth = 6
          ..strokeCap = StrokeCap.round);
    canvas.drawCircle(c, 8, Paint()..color = state);
    canvas.drawCircle(c, 3.5, Paint()..color = Colors.black87);
    canvas.drawCircle(tip, 5, Paint()..color = accent);
  }

  @override
  bool shouldRepaint(covariant _DialPainter old) =>
      old.value != value || old.center != center || old.tol != tol || old.state != state;
}

// ---------- live wrist position ----------
class LiveWrist extends StatelessWidget {
  final AppState app;
  const LiveWrist(this.app, {super.key});

  @override
  Widget build(BuildContext context) {
    final d = app.device;
    final t = app.target;
    final values = [d.flex, d.dev, d.rot];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(children: [
          Row(children: [
            for (var m = 0; m < 3; m++)
              Expanded(child: _liveCell(m, values[m], _zone(m, t))),
          ]),
          Text(t == null
              ? 'Live wrist position. Record a target to see the gold zone.'
              : 'Live wrist position. Gold is your target zone. The needle is green inside it.'),
        ]),
      ),
    );
  }

  Widget _liveCell(int m, double v, ({double center, double tol})? z) {
    final inside = z != null && (v - z.center).abs() <= z.tol;
    final color = z == null ? Colors.white : (inside ? Colors.greenAccent : Colors.redAccent);
    final dir = v >= 0 ? _metrics[m].plus : _metrics[m].minus;
    return Column(children: [
      Text(_metrics[m].name, style: TextStyle(color: _metrics[m].color)),
      WristGauge(v, _metrics[m].color, center: z?.center, tol: z?.tol, size: 98),
      Text('${v >= 0 ? '+' : ''}${v.round()}°',
          style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold, color: color)),
      Text(dir, style: const TextStyle(fontSize: 11, color: Colors.white60)),
    ]);
  }
}

// ---------- swing moments as cards ----------
class PhaseCards extends StatefulWidget {
  final AppState app;
  final List<Sample> samples;
  final int contact;
  const PhaseCards(this.app, this.samples, this.contact, {super.key});
  @override
  State<PhaseCards> createState() => _PhaseCardsState();
}

class _PhaseCardsState extends State<PhaseCards> {
  int m = 0;

  @override
  Widget build(BuildContext context) {
    final pts = phasePoints(widget.samples, widget.contact);
    if (pts.isEmpty) return const SizedBox.shrink();
    final z = _zone(m, widget.app.target);
    final streak = widget.app.streakFor(m);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('Wrist position through the swing', style: TextStyle(fontSize: 18)),
      const SizedBox(height: 6),
      SegmentedButton<int>(
        segments: [
          for (var i = 0; i < 3; i++) ButtonSegment(value: i, label: Text(_metrics[i].name)),
        ],
        selected: {m},
        onSelectionChanged: (v) => setState(() => m = v.first),
      ),
      const SizedBox(height: 8),
      SizedBox(
        height: 236,
        child: ListView(scrollDirection: Axis.horizontal, children: [
          for (final p in pts) _card(p, z, streak),
        ]),
      ),
      const Text('Swipe sideways for every moment. Only Contact is judged against the target.',
          style: TextStyle(fontSize: 12)),
    ]);
  }

  Widget _card(PhasePoint p, ({double center, double tol})? z, int streak) {
    final v = _valueOf(m, p.flex, p.dev, p.rot);
    final judged = p.name == 'Contact' && z != null;
    final inside = p.name == 'Contact' && z != null && (v - z.center).abs() <= z.tol;
    final bg = !judged
        ? Colors.white10
        : (inside ? Colors.green.withOpacity(0.35) : Colors.red.withOpacity(0.35));
    final zone = p.name == 'Contact' ? z : null;
    return Container(
      width: 140,
      margin: const EdgeInsets.only(right: 8),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(14)),
      child: Column(children: [
        Text(p.name == 'Contact' ? 'Contact' : p.name,
            textAlign: TextAlign.center, style: const TextStyle(fontSize: 13)),
        WristGauge(v, _metrics[m].color, center: zone?.center, tol: zone?.tol, size: 104),
        Text('${v >= 0 ? '+' : ''}${v.round()}°',
            style: const TextStyle(fontSize: 26, fontWeight: FontWeight.bold)),
        Text(v >= 0 ? _metrics[m].plus : _metrics[m].minus,
            style: const TextStyle(fontSize: 11, color: Colors.white60)),
        const Spacer(),
        if (p.name == 'Contact')
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            const Icon(Icons.local_fire_department, size: 18, color: Colors.orange),
            Text(' $streak in a row', style: const TextStyle(fontSize: 12)),
          ])
        else
          Text('${p.ms >= 0 ? '+' : ''}${p.ms} ms',
              style: const TextStyle(fontSize: 11, color: Colors.white54)),
      ]),
    );
  }
}
