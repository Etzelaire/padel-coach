// Built-in starting references. They are copied into the reference slot of a stroke,
// where they can be edited by hand ("Edit target") or replaced by recording a coach or
// importing a template. Nothing here is a validated norm for every player.
import 'data.dart';

enum Evidence {
  /// A number taken from a published measurement.
  published,

  /// A coaching convention that sources describe in words. The numbers are our
  /// translation of it and are deliberately wide.
  guideline,
}

class Preset {
  final String sport, stroke; // stroke is the plain name, as in the stroke lists
  final Evidence evidence;
  final String title, note, source, url;
  final double flex, dev, rot, snap, tolFlex, tolDev, tolRot, tolSnap;
  final bool useFlex, useDev, useRot, useSnap;
  const Preset({
    required this.sport,
    required this.stroke,
    required this.evidence,
    required this.title,
    required this.note,
    required this.source,
    required this.url,
    this.flex = 0,
    this.dev = 0,
    this.rot = 0,
    this.snap = 0,
    this.tolFlex = 15,
    this.tolDev = 15,
    this.tolRot = 20,
    this.tolSnap = 50,
    this.useFlex = false,
    this.useDev = false,
    this.useRot = false,
    this.useSnap = false,
  });

  String get key => strokeKey(sport, stroke);

  Target toTarget() => Target(
        flex: flex, dev: dev, rot: rot, snap: snap,
        tolFlex: tolFlex, tolDev: tolDev, tolRot: tolRot, tolSnap: tolSnap,
        useFlex: useFlex, useDev: useDev, useRot: useRot, useSnap: useSnap,
      );

  /// True when [t] still holds exactly this preset (nobody edited it).
  bool matches(Target? t) {
    if (t == null) return false;
    final p = toTarget();
    return t.mask == p.mask &&
        t.flex == p.flex && t.dev == p.dev && t.rot == p.rot && t.snap == p.snap &&
        t.tolFlex == p.tolFlex && t.tolDev == p.tolDev &&
        t.tolRot == p.tolRot && t.tolSnap == p.tolSnap;
  }

  String get evidenceLabel =>
      evidence == Evidence.published ? 'From a published measurement' : 'Coaching guideline';
}

// Sign convention of the app: bend + is flexion (toward the palm), so extension is negative.
const _volleyNote =
    'Coaches describe a firm, near-neutral wrist at contact on the volley, with the '
    'racket head kept up and a short punch instead of a wrist snap. This preset only '
    'checks that bend and side tilt at contact stay near the straight, zeroed position. '
    'The range is wide on purpose. Zero the stick with a straight wrist before using it.';
const _volleySource = 'LTA Padel: volley technique';
const _volleyUrl = 'https://www.ltapadel.org.uk/play/padel-tips-and-techniques/volleys/';

const presets = <Preset>[
  Preset(
    sport: 'tennis',
    stroke: 'Forehand',
    evidence: Evidence.published,
    title: 'Forehand: wrist extended at contact',
    note: 'Elite players measured with body-worn inertial sensors showed the hand about '
        '30 degrees extended at impact, with a spread of about 13 degrees. It was a '
        'hand-segment measure, so it may differ from a strict wrist-joint angle, and '
        'wrist angles at contact vary between players. Treat it as a starting point and '
        'adjust it to the player.',
    source: 'Sensors 2022: upper limb joint contribution, elite forehand drive',
    url: 'https://doi.org/10.3390/s22031283',
    flex: -30,
    tolFlex: 15,
    useFlex: true,
  ),
  Preset(
    sport: 'padel',
    stroke: 'Forehand volley',
    evidence: Evidence.guideline,
    title: 'Padel forehand volley: firm wrist',
    note: _volleyNote,
    source: _volleySource,
    url: _volleyUrl,
    tolFlex: 20,
    tolDev: 20,
    useFlex: true,
    useDev: true,
  ),
  Preset(
    sport: 'padel',
    stroke: 'Backhand volley',
    evidence: Evidence.guideline,
    title: 'Padel backhand volley: firm wrist',
    note: _volleyNote,
    source: _volleySource,
    url: _volleyUrl,
    tolFlex: 20,
    tolDev: 20,
    useFlex: true,
    useDev: true,
  ),
  Preset(
    sport: 'tennis',
    stroke: 'Forehand volley',
    evidence: Evidence.guideline,
    title: 'Tennis forehand volley: firm wrist',
    note: _volleyNote,
    source: _volleySource,
    url: _volleyUrl,
    tolFlex: 20,
    tolDev: 20,
    useFlex: true,
    useDev: true,
  ),
  Preset(
    sport: 'tennis',
    stroke: 'Backhand volley',
    evidence: Evidence.guideline,
    title: 'Tennis backhand volley: firm wrist',
    note: _volleyNote,
    source: _volleySource,
    url: _volleyUrl,
    tolFlex: 20,
    tolDev: 20,
    useFlex: true,
    useDev: true,
  ),
];

Preset? presetFor(String key) {
  for (final p in presets) {
    if (p.key == key) return p;
  }
  return null;
}

/// Why other strokes have no preset (shown in the app).
const noPresetNote =
    'No preset for the other strokes: the literature found does not give reliable wrist '
    'angles at contact for them (the serve and smash depend mostly on timing and the '
    'body chain, and padel-specific wrist data is scarce). Record a good swing '
    '(Practice, Record my target), record a coach, or enter numbers by hand.';
