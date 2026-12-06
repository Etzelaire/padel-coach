// Simple drawn pictures: stick-figure stroke sequences and a wrist movement guide.
// They are schematic illustrations (right-handed player, seen from the front), made to show
// the idea of each stroke. They are not exact technique photos.
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'simple.dart';

enum Family { forehand, backhand, volley, overhead, padelServe, bandeja }

/// Which picture fits a stroke name (padel or tennis).
Family strokeFamily(String name, {bool padel = false}) {
  final n = name.toLowerCase();
  if (padel) {
    if (n == 'serve') return Family.padelServe;
    if (n.contains('smash')) return Family.overhead;
    if (n.contains('bandeja') || n.contains('vibora') || n.contains('gancho') ||
        n.contains('rulo')) {
      return Family.bandeja;
    }
    if (n.contains('volley') || n.contains('chiquita') || n.contains('drop')) {
      return Family.volley;
    }
    if (n.contains('backhand')) return Family.backhand;
    return Family.forehand;
  }
  if (n.contains('return')) return Family.forehand;
  if (n.contains('serve') || n.contains('smash') || n.contains('bandeja') ||
      n.contains('vibora') || n.contains('overhead')) {
    return Family.overhead;
  }
  if (n.contains('volley') || n.contains('chiquita') || n.contains('drop')) return Family.volley;
  if (n.contains('backhand')) return Family.backhand;
  return Family.forehand;
}

String familyTitle(Family f) => switch (f) {
      Family.forehand => 'Forehand side swing',
      Family.backhand => 'Backhand side swing',
      Family.volley => 'Short compact volley',
      Family.overhead => 'Overhead (serve, smash)',
      Family.padelServe => 'Padel serve: underhand, ball bounces first',
      Family.bandeja => 'Bandeja and vibora: high ball, paddle above the head',
    };

/// Padel strokes that use the glass wall.
bool usesWall(String name) {
  final n = name.toLowerCase();
  return n.contains('wall') || n.contains('contrapared') || n.contains('bajada');
}

String familyTip(Family f) => switch (f) {
      Family.forehand =>
        'Turn the shoulders, swing from low to high, meet the ball in front of the body.',
      Family.backhand =>
        'Turn the shoulders the other way, keep the wrist firm and meet the ball in front.',
      Family.volley =>
        'Almost no backswing: a short punch with a firm, near-straight wrist.',
      Family.overhead =>
        'Racket arm up and back, reach up to meet the ball at full height, then swing down.',
      Family.padelServe =>
        'Let the ball bounce, hit it below waist height and in front, then follow through up.',
      Family.bandeja =>
        'Stay sideways, paddle behind and above the head, short swing across and down, '
            'then recover to the net.',
    };

class _Pose {
  final Offset elbow, hand, offElbow, offHand;
  final double racket; // degrees, 0 = to the right, -90 = straight up
  final double lean;
  final Offset? ball;
  const _Pose(this.elbow, this.hand, this.racket, this.offElbow, this.offHand,
      {this.lean = 0, this.ball});
}

const _labels = {
  Family.forehand: ['Ready', 'Prepare', 'Contact', 'Follow-through'],
  Family.backhand: ['Ready', 'Prepare', 'Contact', 'Follow-through'],
  Family.volley: ['Ready', 'Short prep', 'Contact', 'Stop'],
  Family.overhead: ['Ready', 'Toss and trophy', 'Contact', 'Follow-through'],
  Family.padelServe: ['Ready', 'Bounce', 'Contact', 'Follow-through'],
  Family.bandeja: ['Ready', 'Paddle back', 'Contact', 'Follow-through'],
};

const _ready = _Pose(Offset(38, 42), Offset(46, 50), -80, Offset(62, 42), Offset(52, 50));

const _poses = {
  Family.padelServe: [
    _Pose(Offset(36, 46), Offset(40, 58), 80, Offset(60, 46), Offset(58, 54),
        ball: Offset(58, 49)),
    _Pose(Offset(34, 46), Offset(30, 60), 110, Offset(60, 46), Offset(62, 52),
        ball: Offset(64, 72)),
    _Pose(Offset(38, 48), Offset(42, 62), 60, Offset(60, 46), Offset(56, 52),
        ball: Offset(55, 72)),
    _Pose(Offset(50, 42), Offset(58, 48), 20, Offset(62, 44), Offset(56, 50), lean: 2),
  ],
  Family.bandeja: [
    _ready,
    _Pose(Offset(32, 28), Offset(30, 14), -125, Offset(62, 30), Offset(70, 22), lean: -2),
    _Pose(Offset(40, 18), Offset(44, 8), -60, Offset(64, 30), Offset(72, 24),
        ball: Offset(58, -8)),
    _Pose(Offset(52, 36), Offset(60, 46), 40, Offset(66, 40), Offset(60, 46), lean: 2),
  ],
  Family.forehand: [
    _ready,
    _Pose(Offset(30, 38), Offset(20, 44), -105, Offset(60, 36), Offset(70, 30), lean: -2),
    _Pose(Offset(35, 42), Offset(28, 54), -78, Offset(62, 40), Offset(70, 36)),
    _Pose(Offset(54, 26), Offset(62, 16), 20, Offset(66, 38), Offset(60, 44), lean: 3),
  ],
  Family.backhand: [
    _ready,
    _Pose(Offset(56, 38), Offset(66, 34), -95, Offset(66, 40), Offset(64, 34), lean: 2),
    _Pose(Offset(58, 42), Offset(72, 50), -80, Offset(66, 46), Offset(70, 48)),
    _Pose(Offset(46, 24), Offset(36, 16), 160, Offset(40, 32), Offset(34, 22), lean: -3),
  ],
  Family.volley: [
    _ready,
    _Pose(Offset(36, 38), Offset(30, 44), -85, Offset(60, 42), Offset(52, 46)),
    _Pose(Offset(36, 42), Offset(28, 50), -80, Offset(60, 42), Offset(54, 46)),
    _Pose(Offset(37, 44), Offset(32, 52), -70, Offset(60, 42), Offset(54, 48)),
  ],
  Family.overhead: [
    _Pose(Offset(46, 40), Offset(48, 46), -80, Offset(54, 40), Offset(50, 46)),
    _Pose(Offset(30, 30), Offset(34, 16), 120, Offset(60, 18), Offset(62, 6),
        ball: Offset(62, -4)),
    _Pose(Offset(40, 16), Offset(39, 3), -90, Offset(60, 34), Offset(56, 42),
        ball: Offset(46, -16)),
    _Pose(Offset(54, 40), Offset(62, 52), 50, Offset(66, 38), Offset(60, 44), lean: 2),
  ],
};

class _FigurePainter extends CustomPainter {
  final _Pose p;
  final bool highlight, padel, wall;
  _FigurePainter(this.p, this.highlight, this.padel, this.wall);

  static const top = -24.0, span = 124.0; // drawing space is 100 wide, 124 tall

  @override
  void paint(Canvas canvas, Size size) {
    final k = size.width / 100;
    Offset o(Offset a) => Offset(a.dx * k, (a.dy - top) * k);
    final ink = Paint()
      ..color = const Color(0xFF8A94A0)
      ..strokeWidth = 3.2 * k / 1.0
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    final arm = Paint()
      ..color = highlight ? goodColor : const Color(0xFF3B82F6)
      ..strokeWidth = 3.6 * k
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    if (wall) {
      // the glass wall behind the player
      canvas.drawRect(
          Rect.fromLTRB(o(const Offset(90, -20)).dx, o(const Offset(90, -20)).dy,
              o(const Offset(97, 98)).dx, o(const Offset(97, 98)).dy),
          Paint()..color = const Color(0x3360A5FA));
    }
    // ground
    canvas.drawLine(o(const Offset(8, 98)), o(const Offset(92, 98)),
        Paint()..color = const Color(0x55888888)..strokeWidth = 1.5 * k);

    final l = p.lean;
    final hip = Offset(50, 60);
    final neck = Offset(50 + l, 30);
    final head = Offset(50 + l * 1.1, 21);
    final sh1 = Offset(43 + l, 31), sh2 = Offset(57 + l, 31);

    // legs, body, head
    canvas.drawLine(o(hip), o(const Offset(43, 79)), ink);
    canvas.drawLine(o(const Offset(43, 79)), o(const Offset(38, 97)), ink);
    canvas.drawLine(o(hip), o(const Offset(57, 79)), ink);
    canvas.drawLine(o(const Offset(57, 79)), o(const Offset(62, 97)), ink);
    canvas.drawLine(o(hip), o(neck), ink);
    canvas.drawLine(o(sh1), o(sh2), ink);
    canvas.drawCircle(o(head), 6.5 * k, ink);

    // arms (off arm first, racket arm on top)
    final off = Path()
      ..moveTo(o(sh2).dx, o(sh2).dy)
      ..lineTo(o(p.offElbow).dx, o(p.offElbow).dy)
      ..lineTo(o(p.offHand).dx, o(p.offHand).dy);
    canvas.drawPath(off, ink);
    final main = Path()
      ..moveTo(o(sh1).dx, o(sh1).dy)
      ..lineTo(o(p.elbow).dx, o(p.elbow).dy)
      ..lineTo(o(p.hand).dx, o(p.hand).dy);
    canvas.drawPath(main, arm);

    // racket
    final a = p.racket * math.pi / 180;
    final dir = Offset(math.cos(a), math.sin(a));
    final grip = o(p.hand);
    final throat = grip + dir * (8 * k);
    canvas.drawLine(grip, throat, Paint()
      ..color = const Color(0xFFB3702D)
      ..strokeWidth = 2.6 * k
      ..strokeCap = StrokeCap.round);
    final center = grip + dir * (padel ? 16 * k : 18 * k);
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(a);
    if (padel) {
      // a padel paddle: solid, rounded and a bit shorter than a tennis racket, with holes
      final head = RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset.zero, width: 17 * k, height: 15 * k),
          Radius.circular(7 * k));
      canvas.drawRRect(head, Paint()..color = const Color(0x55E08A3C));
      canvas.drawRRect(head, Paint()
        ..color = const Color(0xFFE08A3C)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2 * k);
      final hole = Paint()..color = const Color(0xFFB3702D);
      for (final d in const [Offset(-3, -3), Offset(-3, 3), Offset(1, 0), Offset(4, -3), Offset(4, 3)]) {
        canvas.drawCircle(d * k, 0.9 * k, hole);
      }
    } else {
      canvas.drawOval(Rect.fromCenter(center: Offset.zero, width: 20 * k, height: 15 * k),
          Paint()
            ..color = const Color(0xFFB3702D)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.4 * k);
    }
    canvas.restore();

    if (p.ball != null) {
      final b = o(p.ball!);
      canvas.drawCircle(b, 3.6 * k, Paint()..color = const Color(0xFFD7E23B));
    }
  }

  @override
  bool shouldRepaint(_FigurePainter old) => old.p != p || old.highlight != highlight || old.padel != padel || old.wall != wall;
}

/// Four pictures: ready, prepare, contact, follow-through.
class StrokeSequence extends StatelessWidget {
  final String stroke;
  final bool padel;
  const StrokeSequence(this.stroke, {this.padel = true, super.key});

  @override
  Widget build(BuildContext context) {
    final f = strokeFamily(stroke, padel: padel);
    final wall = padel && usesWall(stroke);
    final poses = _poses[f]!;
    final labels = _labels[f]!;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(wall ? '${familyTitle(f)} (ball comes off the glass wall)' : familyTitle(f), style: const TextStyle(fontWeight: FontWeight.bold)),
      const SizedBox(height: 6),
      Row(children: [
        for (var i = 0; i < 4; i++)
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: Column(children: [
                Container(
                  decoration: BoxDecoration(
                    border: Border.all(
                        color: i == 2 ? goodColor : const Color(0x33888888),
                        width: i == 2 ? 2 : 1),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: AspectRatio(
                    aspectRatio: 100 / _FigurePainter.span,
                    child: CustomPaint(painter: _FigurePainter(poses[i], i == 2, padel, wall)),
                  ),
                ),
                const SizedBox(height: 2),
                SizedBox(
                  height: 28,
                  child: Text(labels[i],
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 10, fontWeight: i == 2 ? FontWeight.bold : null)),
                ),
              ]),
            ),
          ),
      ]),
      const SizedBox(height: 6),
      Text(familyTip(f), style: const TextStyle(fontSize: 13)),
      Text('Schematic drawing of a right-handed ${padel ? 'padel' : 'tennis'} player seen from the front.',
          style: TextStyle(fontSize: 11)),
    ]);
  }
}

// ---------- wrist movement guide ----------
// Blue and purple, so they are not mistaken for the green/orange/red result colors.
const _plusColor = Color(0xFF3B82F6);
const _minusColor = Color(0xFFB45FD3);

enum WristMove { bend, side, twist }

class _WristPainter extends CustomPainter {
  final WristMove m;
  _WristPainter(this.m);

  @override
  void paint(Canvas canvas, Size size) {
    final k = size.width / 100;
    final grey = Paint()
      ..color = const Color(0xFF8A94A0)
      ..strokeWidth = 8 * k
      ..strokeCap = StrokeCap.round;
    final faint = Paint()
      ..color = const Color(0x558A94A0)
      ..strokeWidth = 8 * k
      ..strokeCap = StrokeCap.round;
    final plus = Paint()
      ..color = _plusColor
      ..strokeWidth = 8 * k
      ..strokeCap = StrokeCap.round;
    final minus = Paint()
      ..color = _minusColor
      ..strokeWidth = 8 * k
      ..strokeCap = StrokeCap.round;
    Offset p(double x, double y) => Offset(x * k, y * k);

    if (m == WristMove.twist) {
      // looking along the forearm: palm down is a flat bar
      final c = p(50, 40);
      canvas.drawCircle(c, 22 * k, Paint()..color = const Color(0x22888888));
      canvas.drawLine(p(28, 40), p(72, 40), faint);
      void bar(double deg, Paint paint) {
        final a = deg * math.pi / 180;
        final d = Offset(math.cos(a), math.sin(a)) * (22 * k);
        canvas.drawLine(c - d, c + d, paint);
      }
      bar(30, plus);
      bar(-30, minus);
      canvas.drawLine(p(28, 40), p(72, 40), grey);
      return;
    }

    final wrist = p(46, 40);
    // forearm
    canvas.drawLine(p(8, 40), wrist, grey);
    Offset end(double deg) {
      final a = deg * math.pi / 180;
      return wrist + Offset(math.cos(a), math.sin(a)) * (36 * k);
    }
    canvas.drawLine(wrist, end(0), faint); // straight
    if (m == WristMove.bend) {
      canvas.drawLine(wrist, end(32), plus);   // toward the palm (down)
      canvas.drawLine(wrist, end(-32), minus); // tipped back (up)
    } else {
      canvas.drawLine(wrist, end(-32), plus);  // toward the thumb (up, right hand, from above)
      canvas.drawLine(wrist, end(32), minus);  // toward the little finger
    }
    canvas.drawLine(wrist, end(0), grey..strokeWidth = 3 * k);
  }

  @override
  bool shouldRepaint(_WristPainter old) => old.m != m;
}

/// What bend, side tilt and twist look like.
class WristGuide extends StatelessWidget {
  const WristGuide({super.key});

  Widget panel(WristMove m, String title, String plus, String minus) => Expanded(
        child: Column(children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
          AspectRatio(aspectRatio: 100 / 80, child: CustomPaint(painter: _WristPainter(m))),
          Text(plus, textAlign: TextAlign.center, style: const TextStyle(fontSize: 11, color: _plusColor)),
          Text(minus, textAlign: TextAlign.center, style: const TextStyle(fontSize: 11, color: _minusColor)),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        panel(WristMove.bend, 'Bend', '+ bent toward the palm', '- tipped back'),
        panel(WristMove.side, 'Side tilt', '+ toward the thumb', '- toward the little finger'),
        panel(WristMove.twist, 'Twist', '+ palm turns further down/in', '- palm turns up/out'),
      ]),
      const SizedBox(height: 4),
      const Text(
          'Grey is the straight (zero) position. Bend is seen from the side, side tilt from '
          'above, twist looking along the forearm. Right arm shown.',
          style: TextStyle(fontSize: 11)),
    ]);
  }
}
