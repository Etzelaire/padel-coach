// Simple, visual results for people who are not experts: a traffic-light verdict,
// one slider per check showing where the wrist was against the green zone, and a
// row of dots for the recent swings. The detailed numbers stay available elsewhere.
import 'package:flutter/material.dart';
import 'data.dart';

const goodColor = Color(0xFF2E9E5B);
const closeColor = Color(0xFFF0A202);
const offColor = Color(0xFFE5484D);
const noneColor = Color(0xFF8A94A0);

enum Level { good, close, off }

Color levelColor(Level l) =>
    l == Level.good ? goodColor : (l == Level.close ? closeColor : offColor);

/// One thing that is checked in a swing, for example the bend of the wrist.
class Check {
  final String name, unit, lowSay, highSay;
  final String? lowEnd, highEnd;
  final double value, center, tol;
  const Check(this.name, this.unit, this.value, this.center, this.tol, this.lowSay,
      this.highSay, this.lowEnd, this.highEnd);

  double get off => (value - center).abs();
  Level get level => off <= tol ? Level.good : (off <= tol * 2 ? Level.close : Level.off);

  String get say {
    if (level == Level.good) return '$name: right in the green zone';
    return '${value < center ? lowSay : highSay} (${off.round()}$unit off)';
  }
}

/// The checks that apply: only the ones the target actually judges.
List<Check> checksFor(Target t, Map<String, double> m) {
  double v(String k) => m[k] ?? 0;
  return [
    if (t.useFlex)
      Check('Wrist bend', '°', v('flexAt'), t.flex, t.tolFlex,
          'Wrist is tipped back too far', 'Wrist is bent toward the palm too far',
          'tipped back', 'bent to palm'),
    if (t.useDev)
      Check('Side tilt', '°', v('devAt'), t.dev, t.tolDev,
          'Wrist leans toward the little-finger side',
          'Wrist leans toward the thumb side', 'little finger', 'thumb'),
    if (t.useRot)
      Check('Forearm twist', '°', v('rotAt'), t.rot, t.tolRot,
          'Forearm is not turned enough (palm not turned down enough)',
          'Forearm is turned too far (palm turned down too much)',
          'less twist', 'more twist'),
    if (t.useSnap)
      Check('Snap timing', ' ms', v('snapMs'), t.snap, t.tolSnap,
          'Snap timing is lower than the target', 'Snap timing is higher than the target',
          null, null),
  ];
}

/// The traffic light of one swing from the saved result bits.
Level swingLevel(Swing s) {
  if (s.verdict == 0) return Level.good;
  var wrong = 0;
  for (var b = 1; b <= 8; b <<= 1) {
    if (s.verdict & b != 0) wrong++;
  }
  return wrong <= 1 ? Level.close : Level.off;
}

String plainResult(Swing s) {
  if (s.verdict == 255) return 'Not judged';
  if (s.verdict == 0) return 'In the green zone';
  final n = [1, 2, 4, 8].where((b) => s.verdict & b != 0).length;
  return n == 1 ? '1 check outside the zone' : '$n checks outside the zone';
}

// ---------- verdict card with sliders ----------
class ResultCard extends StatelessWidget {
  final Swing swing;
  final Target? target;
  const ResultCard(this.swing, this.target, {super.key});

  @override
  Widget build(BuildContext context) {
    final t = target;
    if (t == null || swing.verdict == 255) {
      return const Card(
        child: Padding(
          padding: EdgeInsets.all(14),
          child: Text(
              'Nothing to compare this swing with yet.\n'
              'Easy way: More > Professional reference library > Use preset.\n'
              'Or press "Record my target" and make 5 swings you are happy with.',
              style: TextStyle(fontSize: 16)),
        ),
      );
    }
    final checks = checksFor(t, swing.metrics);
    final good = checks.where((c) => c.level == Level.good).length;
    final all = checks.isNotEmpty && good == checks.length;
    final half = checks.isNotEmpty && good * 2 >= checks.length;
    final color = all ? goodColor : (half ? closeColor : offColor);
    final head = all ? 'Great swing!' : (half ? 'Close, nearly there' : 'Not in the zone yet');
    final icon = all ? Icons.sentiment_very_satisfied : (half ? Icons.sentiment_neutral : Icons.sentiment_dissatisfied);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(icon, color: color, size: 48),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(head,
                    style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: color)),
                Text('$good of ${checks.length} checks in the green zone',
                    style: const TextStyle(fontSize: 16)),
              ]),
            ),
          ]),
          const SizedBox(height: 14),
          for (final c in checks) ...[
            Row(children: [
              Icon(
                  c.level == Level.good ? Icons.check_circle : Icons.arrow_circle_right,
                  color: levelColor(c.level), size: 20),
              const SizedBox(width: 6),
              Expanded(child: Text(c.say, style: const TextStyle(fontSize: 15))),
            ]),
            SizedBox(
              height: 52,
              child: CustomPaint(size: Size.infinite, painter: _SliderPainter(c)),
            ),
            const SizedBox(height: 4),
          ],
          const Text('Green band = where this swing should land. The dot = where it did.',
              style: TextStyle(fontSize: 12)),
        ]),
      ),
    );
  }
}

class _SliderPainter extends CustomPainter {
  final Check c;
  _SliderPainter(this.c);

  @override
  void paint(Canvas canvas, Size size) {
    // wide enough to show the zone and the dot, with the zone near the middle
    final span = [c.tol * 3, c.off + c.tol * 1.2].reduce((a, b) => a > b ? a : b);
    final lo = c.center - span, hi = c.center + span;
    double x(double v) => size.width * ((v - lo) / (hi - lo)).clamp(0.02, 0.98);
    const top = 14.0, h = 14.0;
    final track = RRect.fromRectAndRadius(
        Rect.fromLTWH(0, top, size.width, h), const Radius.circular(7));
    canvas.drawRRect(track, Paint()..color = const Color(0x33888888));
    final zone = RRect.fromRectAndRadius(
        Rect.fromLTRB(x(c.center - c.tol), top, x(c.center + c.tol), top + h),
        const Radius.circular(7));
    canvas.drawRRect(zone, Paint()..color = goodColor.withAlpha(190));
    final cx = x(c.value), cy = top + h / 2;
    canvas.drawCircle(Offset(cx, cy), 12, Paint()..color = Colors.white);
    canvas.drawCircle(Offset(cx, cy), 9, Paint()..color = levelColor(c.level));
    void label(String s, double px, TextAlign a) {
      final tp = TextPainter(
        text: TextSpan(text: s, style: const TextStyle(fontSize: 11, color: Color(0xFF8A94A0))),
        textDirection: TextDirection.ltr,
        textAlign: a,
      )..layout(maxWidth: size.width / 2);
      final dx = a == TextAlign.left ? px : px - tp.width;
      tp.paint(canvas, Offset(dx, top + h + 8));
    }
    if (c.lowEnd != null) label('◀ ${c.lowEnd}', 0, TextAlign.left);
    if (c.highEnd != null) label('${c.highEnd} ▶', size.width, TextAlign.right);
    final mid = TextPainter(
      text: TextSpan(
          text: '${c.value.round()}${c.unit.trim()}',
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: levelColor(c.level))),
      textDirection: TextDirection.ltr,
    )..layout();
    mid.paint(canvas, Offset((cx - mid.width / 2).clamp(0, size.width - mid.width), 0));
  }

  @override
  bool shouldRepaint(_SliderPainter old) => old.c != c;
}

// ---------- recent swings as dots ----------
class RecentDots extends StatelessWidget {
  /// Newest first.
  final List<Swing> swings;
  const RecentDots(this.swings, {super.key});

  static double? share(List<Swing> l) {
    final j = l.where((s) => s.verdict != 255).toList();
    if (j.isEmpty) return null;
    return j.where((s) => s.verdict == 0).length / j.length;
  }

  @override
  Widget build(BuildContext context) {
    if (swings.isEmpty) {
      return const Card(
          child: Padding(
              padding: EdgeInsets.all(14),
              child: Text('No swings yet for this stroke. Connect the stick and swing.',
                  style: TextStyle(fontSize: 16))));
    }
    final recent = swings.take(10).toList();
    final before = swings.skip(10).take(10).toList();
    final now = share(recent);
    final prev = share(before);
    final judgedBefore = before.where((s) => s.verdict != 255).length;
    String trend = '';
    IconData trendIcon = Icons.remove;
    Color trendColor = noneColor;
    if (now != null && prev != null && judgedBefore >= 3) {
      final d = ((now - prev) * 100).round();
      if (d >= 10) {
        trend = 'Better than the 10 swings before';
        trendIcon = Icons.trending_up;
        trendColor = goodColor;
      } else if (d <= -10) {
        trend = 'A little lower than the 10 swings before';
        trendIcon = Icons.trending_down;
        trendColor = closeColor;
      } else {
        trend = 'About the same as the 10 swings before';
      }
    }
    final inZone = recent.where((s) => s.verdict == 0).length;
    final judged = recent.where((s) => s.verdict != 255).length;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
              judged == 0
                  ? 'Your last ${recent.length} swings'
                  : '$inZone of your last $judged swings were in the green zone',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          const SizedBox(height: 10),
          Wrap(spacing: 6, runSpacing: 6, children: [
            // oldest on the left, newest on the right
            for (final s in recent.reversed) _Dot(s),
          ]),
          const SizedBox(height: 6),
          const Text('Green: in the zone · Orange: one check outside · Red: more · Grey: not judged',
              style: TextStyle(fontSize: 12)),
          if (trend.isNotEmpty) ...[
            const SizedBox(height: 8),
            Row(children: [
              Icon(trendIcon, color: trendColor),
              const SizedBox(width: 6),
              Expanded(child: Text(trend, style: const TextStyle(fontSize: 15))),
            ]),
          ],
        ]),
      ),
    );
  }
}

class _Dot extends StatelessWidget {
  final Swing s;
  const _Dot(this.s);

  @override
  Widget build(BuildContext context) {
    final color = s.verdict == 255 ? noneColor : levelColor(swingLevel(s));
    return Container(
      width: 26,
      height: 26,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      child: s.verdict == 0 ? const Icon(Icons.check, size: 16, color: Colors.white) : null,
    );
  }
}
