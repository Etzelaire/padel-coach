// A drawn arm that replays the wrist movement of a swing next to the reference.
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'data.dart';

const _skin = Color(0xFFD9A47F);
const _skinDark = Color(0xFF8A5A3C);
const _gold = Color(0xFFFFC107);

class ArmCompare extends StatefulWidget {
  final List<Sample> samples;
  final int contact;
  final Target? target;
  const ArmCompare(this.samples, this.contact, this.target, {super.key});
  @override
  State<ArmCompare> createState() => _ArmCompareState();
}

class _ArmCompareState extends State<ArmCompare> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this);
  int m = 0;
  int i0 = 0, i1 = 1;

  static const _names = ['Bend', 'Side tilt', 'Twist'];
  static const _hints = [
    'Side view: the hand bends up or down at the wrist.',
    'View from above: the hand swings toward the thumb or the little finger.',
    'View from the elbow: the forearm turns, palm down to palm sideways.',
  ];

  @override
  void initState() {
    super.initState();
    _setup();
  }

  @override
  void didUpdateWidget(covariant ArmCompare old) {
    super.didUpdateWidget(old);
    if (old.samples != widget.samples || old.contact != widget.contact) _setup();
  }

  void _setup() {
    final n = widget.samples.length;
    i0 = (widget.contact - 60).clamp(0, math.max(0, n - 1));
    i1 = (widget.contact + 25).clamp(i0 + 1, math.max(i0 + 1, n - 1));
    _c.stop();
    _c.duration = Duration(milliseconds: (i1 - i0 + 1) * 5 * 4); // quarter speed
    _c.value = ((widget.contact - i0) / (i1 - i0)).clamp(0.0, 1.0);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  int get frame => (i0 + (_c.value * (i1 - i0)).round()).clamp(0, widget.samples.length - 1);

  double angleOf(Sample e) => [e.flex, e.dev, e.rot][m];

  ({double center, double tol})? get zone {
    final t = widget.target;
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

  void toggle() {
    if (_c.isAnimating) {
      _c.stop();
    } else {
      _c.forward(from: _c.value >= 0.999 ? 0 : _c.value);
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.samples;
    if (s.isEmpty) return const SizedBox.shrink();
    final z = zone;
    final atContact = angleOf(s[widget.contact.clamp(0, s.length - 1)]);
    final inside = z != null && (atContact - z.center).abs() <= z.tol;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Your wrist against the reference', style: TextStyle(fontSize: 18)),
          const SizedBox(height: 6),
          SegmentedButton<int>(
            segments: [
              for (var i = 0; i < 3; i++) ButtonSegment(value: i, label: Text(_names[i])),
            ],
            selected: {m},
            onSelectionChanged: (v) => setState(() => m = v.first),
          ),
          const SizedBox(height: 4),
          Text(_hints[m], style: const TextStyle(fontSize: 12)),
          SizedBox(
            height: 230,
            child: CustomPaint(
              size: Size.infinite,
              painter: _ArmPainter(this),
            ),
          ),
          AnimatedBuilder(
            animation: _c,
            builder: (context, _) {
              final k = frame;
              final cur = angleOf(s[k]);
              final ms = (k - widget.contact) * 5;
              return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  IconButton(
                    icon: Icon(_c.isAnimating ? Icons.pause : Icons.play_arrow),
                    onPressed: toggle,
                  ),
                  Expanded(
                    child: Slider(
                      value: _c.value.clamp(0.0, 1.0),
                      onChanged: (v) {
                        _c.stop();
                        _c.value = v;
                      },
                    ),
                  ),
                ]),
                Text('${ms >= 0 ? '+' : ''}$ms ms from contact · you ${cur >= 0 ? '+' : ''}${cur.round()}°'
                    '${z == null ? '' : ' · reference ${z.center.round()}° ±${z.tol.round()}'}'),
              ]);
            },
          ),
          const SizedBox(height: 6),
          Row(children: [
            Container(width: 14, height: 14, color: _skin),
            const Text('  You    '),
            Container(
                width: 14,
                height: 14,
                decoration: BoxDecoration(border: Border.all(color: _gold, width: 2))),
            const Text('  Reference    '),
            Container(width: 14, height: 14, color: _gold.withOpacity(0.3)),
            const Text('  Allowed range'),
          ]),
          const SizedBox(height: 6),
          Text(z == null
              ? 'No reference yet for this stroke. Record one to see the gold hand and range.'
              : 'At contact you were at ${atContact >= 0 ? '+' : ''}${atContact.round()}°, '
                  '${inside ? 'inside' : 'outside'} the allowed range of '
                  '${(z.center - z.tol).round()}° to ${(z.center + z.tol).round()}°.',
              style: TextStyle(
                  color: z == null ? null : (inside ? Colors.greenAccent : Colors.redAccent))),
          const Text('Playback is at quarter speed. Drag the slider to step through the swing. '
              'The gold hand is the reference pose at contact.',
              style: TextStyle(fontSize: 12)),
        ]),
      ),
    );
  }
}

class _ArmPainter extends CustomPainter {
  final _ArmCompareState st;
  _ArmPainter(this.st) : super(repaint: st._c);

  double rad(double d) => d * math.pi / 180;

  Paint fill(Color c) => Paint()..color = c;
  Paint line(Color c, double w) => Paint()
    ..color = c
    ..style = PaintingStyle.stroke
    ..strokeWidth = w
    ..strokeJoin = StrokeJoin.round;

  @override
  void paint(Canvas canvas, Size size) {
    final s = st.widget.samples;
    if (s.isEmpty) return;
    final k = st.frame;
    final cur = st.angleOf(s[k]).clamp(-90.0, 90.0);
    final z = st.zone;
    final nearContact = (k - st.widget.contact).abs() <= 2;
    final inside = z != null && (cur - z.center).abs() <= z.tol;
    final outline = (!nearContact || z == null)
        ? Colors.white70
        : (inside ? Colors.greenAccent : Colors.redAccent);

    if (st.m == 2) {
      _twist(canvas, size, cur, z, outline);
    } else {
      _sideOrTop(canvas, size, cur, z, outline, top: st.m == 1);
    }
  }

  void _hand(Canvas canvas, {required bool top, required Paint f, required Paint l}) {
    final palm = RRect.fromLTRBR(-4, -15, 60, 15, const Radius.circular(9));
    final fingers = RRect.fromLTRBR(56, -13, 106, 13, const Radius.circular(11));
    canvas.drawRRect(palm, f);
    canvas.drawRRect(fingers, f);
    canvas.drawRRect(palm, l);
    canvas.drawRRect(fingers, l);
    for (final y in [-6.5, 0.0, 6.5]) {
      canvas.drawLine(Offset(72, y), Offset(106, y), l);
    }
    if (top) {
      final thumb = RRect.fromLTRBR(8, -27, 44, -13, const Radius.circular(7));
      canvas.drawRRect(thumb, f);
      canvas.drawRRect(thumb, l);
    }
  }

  void _sideOrTop(Canvas canvas, Size size, double cur, ({double center, double tol})? z,
      Color outline, {required bool top}) {
    final joint = Offset(size.width * 0.5, size.height * 0.5);
    final sign = top ? -1.0 : 1.0; // positive side tilt turns toward the thumb (up)
    final forearm = RRect.fromLTRBR(
        joint.dx - size.width * 0.46, joint.dy - 17, joint.dx + 4, joint.dy + 17,
        const Radius.circular(10));

    // allowed range
    if (z != null) {
      final lo = sign > 0 ? z.center - z.tol : -(z.center + z.tol);
      canvas.drawArc(Rect.fromCircle(center: joint, radius: 118), rad(lo), rad(2 * z.tol), true,
          fill(_gold.withOpacity(0.22)));
    }
    canvas.drawRRect(forearm, fill(_skin));
    canvas.drawRRect(forearm, line(_skinDark, 2));

    // reference hand
    if (z != null) {
      canvas.save();
      canvas.translate(joint.dx, joint.dy);
      canvas.rotate(rad(sign * z.center.clamp(-90.0, 90.0)));
      _hand(canvas, top: top, f: fill(_gold.withOpacity(0.18)), l: line(_gold, 2.5));
      canvas.restore();
    }
    // your hand
    canvas.save();
    canvas.translate(joint.dx, joint.dy);
    canvas.rotate(rad(sign * cur));
    _hand(canvas, top: top, f: fill(_skin), l: line(outline, 3));
    canvas.restore();
    canvas.drawCircle(joint, 5, fill(_skinDark));
    _label(canvas, 'forearm', Offset(joint.dx - size.width * 0.3, joint.dy + 26));
    _label(canvas, top ? 'thumb side ↑' : 'palm side ↓', Offset(joint.dx + 40, joint.dy + 90));
  }

  void _twistShape(Canvas canvas, Paint f, Paint l) {
    final palm = RRect.fromLTRBR(-30, 30, 30, 46, const Radius.circular(8));
    canvas.drawRRect(palm, f);
    canvas.drawRRect(palm, l);
    canvas.drawCircle(const Offset(-46, 2), 9, f);
    canvas.drawCircle(const Offset(-46, 2), 9, l);
  }

  void _twist(Canvas canvas, Size size, double cur, ({double center, double tol})? z,
      Color outline) {
    final c = Offset(size.width * 0.5, size.height * 0.46);
    if (z != null) {
      canvas.drawArc(Rect.fromCircle(center: c, radius: 92), rad(z.center - z.tol), rad(2 * z.tol),
          true, fill(_gold.withOpacity(0.22)));
    }
    canvas.drawCircle(c, 34, fill(_skin));
    canvas.drawCircle(c, 34, line(_skinDark, 2));
    if (z != null) {
      canvas.save();
      canvas.translate(c.dx, c.dy);
      canvas.rotate(rad(z.center.clamp(-90.0, 90.0)));
      _twistShape(canvas, fill(_gold.withOpacity(0.18)), line(_gold, 2.5));
      canvas.restore();
    }
    canvas.save();
    canvas.translate(c.dx, c.dy);
    canvas.rotate(rad(cur));
    _twistShape(canvas, fill(_skin), line(outline, 3));
    canvas.restore();
    _label(canvas, 'palm', Offset(c.dx + 36, c.dy + 62));
    _label(canvas, 'thumb', Offset(c.dx - 92, c.dy + 18));
    _label(canvas, 'seen from the elbow', Offset(c.dx - 52, size.height - 18));
  }

  void _label(Canvas canvas, String text, Offset at) {
    final tp = TextPainter(
      text: TextSpan(text: text, style: const TextStyle(color: Colors.white54, fontSize: 11)),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, at);
  }

  @override
  bool shouldRepaint(covariant _ArmPainter old) => true;
}
