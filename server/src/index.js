// Padel Coach server: accounts and swing storage in MongoDB.
const express = require('express');
const helmet = require('helmet');
const cors = require('cors');
const rateLimit = require('express-rate-limit');
const bcrypt = require('bcryptjs');
const jwt = require('jsonwebtoken');
const crypto = require('crypto');
const mongoose = require('mongoose');

const { MONGODB_URI, JWT_SECRET } = process.env;
const PORT = process.env.PORT || 3000;
if (!MONGODB_URI || !JWT_SECRET || JWT_SECRET.length < 32) {
  console.error('Set MONGODB_URI and a JWT_SECRET of at least 32 characters.');
  process.exit(1);
}

// ---------- data ----------
const userSchema = new mongoose.Schema({
  email: { type: String, required: true, unique: true, lowercase: true, trim: true },
  passHash: { type: String, required: true },
  name: { type: String, required: true, trim: true, maxlength: 60 },
  role: { type: String, enum: ['player', 'coach'], default: 'player' },
  inviteCode: { type: String, unique: true, index: true },
  coaches: [{ type: mongoose.Schema.Types.ObjectId, ref: 'User' }],
  consent: { type: Boolean, default: false },
  createdAt: { type: Date, default: Date.now },
});
const stateSchema = new mongoose.Schema({
  userId: { type: mongoose.Schema.Types.ObjectId, unique: true, index: true },
  data: { type: mongoose.Schema.Types.Mixed, default: {} },
  updatedAt: { type: Date, default: Date.now },
});
const swingSchema = new mongoose.Schema({
  userId: { type: mongoose.Schema.Types.ObjectId, index: true },
  sid: { type: String, required: true },
  stroke: String,
  time: Date,
  verdict: Number,
  flags: Number,
  profileId: String,
  contact: Number,
  metrics: { type: mongoose.Schema.Types.Mixed, default: {} },
  samples: { type: String, default: '' },
  updatedAt: { type: Date, default: Date.now, index: true },
});
swingSchema.index({ userId: 1, sid: 1 }, { unique: true });
const User = mongoose.model('User', userSchema);
const State = mongoose.model('State', stateSchema);
const Swing = mongoose.model('Swing', swingSchema);

// ---------- helpers ----------
const app = express();
app.set('trust proxy', 1);
app.use(helmet());
app.use(cors());
app.use(express.json({ limit: '2mb' }));
const authLimit = rateLimit({ windowMs: 15 * 60 * 1000, limit: 30, standardHeaders: true, legacyHeaders: false });

const wrap = (fn) => (req, res) => fn(req, res).catch((e) => {
  console.error(e);
  res.status(500).json({ error: 'Server error' });
});
const newCode = () => crypto.randomBytes(4).toString('hex').toUpperCase(); // 8 characters
const publicUser = (u) => ({ id: String(u._id), email: u.email, name: u.name, role: u.role, inviteCode: u.inviteCode });
const sign = (u) => jwt.sign({ sub: String(u._id) }, JWT_SECRET, { expiresIn: '30d' });
const isId = (v) => typeof v === 'string' && mongoose.isValidObjectId(v);
const str = (v, max) => (typeof v === 'string' ? v.slice(0, max) : '');
const num = (v, d = 0) => (Number.isFinite(v) ? v : d);

async function auth(req, res, next) {
  try {
    const h = req.headers.authorization || '';
    const token = h.startsWith('Bearer ') ? h.slice(7) : '';
    const p = jwt.verify(token, JWT_SECRET);
    const user = await User.findById(p.sub);
    if (!user) return res.status(401).json({ error: 'Not signed in' });
    req.user = user;
    next();
  } catch (e) {
    res.status(401).json({ error: 'Not signed in' });
  }
}

// ---------- accounts ----------
app.get('/', (req, res) => res.json({ ok: true, service: 'padel-coach' }));

app.post('/auth/register', authLimit, wrap(async (req, res) => {
  const { email, password, name, role, consent } = req.body || {};
  if (typeof email !== 'string' || !/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email) || email.length > 120)
    return res.status(400).json({ error: 'Enter a valid email address' });
  if (typeof password !== 'string' || password.length < 8 || password.length > 100)
    return res.status(400).json({ error: 'Password must be 8 to 100 characters' });
  if (typeof name !== 'string' || !name.trim())
    return res.status(400).json({ error: 'Enter a name' });
  if (consent !== true)
    return res.status(400).json({ error: 'Consent is required (18 or older, or a parent or guardian agrees)' });
  if (await User.findOne({ email: email.toLowerCase() }))
    return res.status(409).json({ error: 'That email already has an account' });
  const user = await User.create({
    email, name: name.trim().slice(0, 60), consent: true,
    role: role === 'coach' ? 'coach' : 'player',
    passHash: await bcrypt.hash(password, 11),
    inviteCode: newCode(),
  });
  res.json({ token: sign(user), user: publicUser(user) });
}));

app.post('/auth/login', authLimit, wrap(async (req, res) => {
  const { email, password } = req.body || {};
  const user = typeof email === 'string' ? await User.findOne({ email: email.toLowerCase() }) : null;
  const ok = user && typeof password === 'string' && (await bcrypt.compare(password, user.passHash));
  if (!ok) return res.status(401).json({ error: 'Wrong email or password' });
  res.json({ token: sign(user), user: publicUser(user) });
}));

app.get('/me', auth, wrap(async (req, res) => {
  const coaches = await User.find({ _id: { $in: req.user.coaches } }, 'name email');
  res.json({ user: publicUser(req.user), coaches: coaches.map((c) => ({ id: String(c._id), name: c.name })) });
}));

app.delete('/me', auth, wrap(async (req, res) => {
  await Swing.deleteMany({ userId: req.user._id });
  await State.deleteMany({ userId: req.user._id });
  await User.updateMany({ coaches: req.user._id }, { $pull: { coaches: req.user._id } });
  await User.deleteOne({ _id: req.user._id });
  res.json({ ok: true });
}));

app.post('/me/invite/renew', auth, wrap(async (req, res) => {
  req.user.inviteCode = newCode();
  await req.user.save();
  res.json({ inviteCode: req.user.inviteCode });
}));

app.delete('/me/coaches/:id', auth, wrap(async (req, res) => {
  if (!isId(req.params.id)) return res.status(400).json({ error: 'Bad id' });
  req.user.coaches.pull(req.params.id);
  await req.user.save();
  res.json({ ok: true });
}));

// ---------- sync (your own data) ----------
app.get('/sync/state', auth, wrap(async (req, res) => {
  const s = await State.findOne({ userId: req.user._id });
  res.json({ data: s ? s.data : {} });
}));

app.put('/sync/state', auth, wrap(async (req, res) => {
  const data = req.body && req.body.data;
  if (!data || typeof data !== 'object' || Array.isArray(data))
    return res.status(400).json({ error: 'Bad data' });
  if (JSON.stringify(data).length > 500000) return res.status(413).json({ error: 'Too large' });
  await State.findOneAndUpdate({ userId: req.user._id }, { data, updatedAt: new Date() }, { upsert: true });
  res.json({ ok: true });
}));

app.put('/sync/swings', auth, wrap(async (req, res) => {
  const list = req.body && req.body.swings;
  if (!Array.isArray(list) || list.length > 50) return res.status(400).json({ error: 'Send up to 50 swings' });
  const saved = [];
  for (const s of list) {
    if (!s || typeof s.id !== 'string' || !s.id || s.id.length > 40) continue;
    const t = new Date(s.time);
    await Swing.findOneAndUpdate(
      { userId: req.user._id, sid: s.id },
      {
        stroke: str(s.stroke, 60), time: isNaN(t) ? new Date() : t,
        verdict: num(s.verdict, 255), flags: num(s.flags), profileId: str(s.profileId, 40),
        contact: num(s.contact), metrics: s.metrics && typeof s.metrics === 'object' ? s.metrics : {},
        samples: str(s.samples, 60000), updatedAt: new Date(),
      },
      { upsert: true });
    saved.push(s.id);
  }
  res.json({ saved });
}));

const swingOut = (s, withSamples) => ({
  id: s.sid, stroke: s.stroke, time: s.time, verdict: s.verdict, flags: s.flags,
  profileId: s.profileId, contact: s.contact, metrics: s.metrics,
  ...(withSamples ? { samples: s.samples } : {}),
});

// all your swings newer than ?since=, with samples, 50 at a time
app.get('/sync/swings', auth, wrap(async (req, res) => {
  const since = req.query.since ? new Date(String(req.query.since)) : new Date(0);
  const q = { userId: req.user._id, updatedAt: { $gt: isNaN(since) ? new Date(0) : since } };
  const list = await Swing.find(q).sort({ updatedAt: 1 }).limit(50);
  res.json({ swings: list.map((s) => swingOut(s, true)), last: list.length ? list[list.length - 1].updatedAt : null });
}));

app.delete('/sync/swings/:sid', auth, wrap(async (req, res) => {
  await Swing.deleteOne({ userId: req.user._id, sid: str(req.params.sid, 40) });
  res.json({ ok: true });
}));

// ---------- coach (read only) ----------
app.post('/coach/link', auth, wrap(async (req, res) => {
  if (req.user.role !== 'coach') return res.status(403).json({ error: 'Coach accounts only' });
  const code = str(req.body && req.body.code, 20).trim().toUpperCase();
  const player = code ? await User.findOne({ inviteCode: code }) : null;
  if (!player || String(player._id) === String(req.user._id))
    return res.status(404).json({ error: 'No player has that code' });
  if (!player.coaches.some((c) => String(c) === String(req.user._id))) {
    player.coaches.push(req.user._id);
    await player.save();
  }
  res.json({ ok: true, name: player.name });
}));

async function playerFor(req, res) {
  if (req.user.role !== 'coach' || !isId(req.params.id)) {
    res.status(403).json({ error: 'Not allowed' });
    return null;
  }
  const p = await User.findOne({ _id: req.params.id, coaches: req.user._id });
  if (!p) res.status(403).json({ error: 'Not allowed' });
  return p;
}

app.get('/coach/players', auth, wrap(async (req, res) => {
  if (req.user.role !== 'coach') return res.status(403).json({ error: 'Coach accounts only' });
  const list = await User.find({ coaches: req.user._id }, 'name');
  const out = [];
  for (const p of list) {
    out.push({ id: String(p._id), name: p.name, swings: await Swing.countDocuments({ userId: p._id }) });
  }
  res.json({ players: out });
}));

app.get('/coach/players/:id/swings', auth, wrap(async (req, res) => {
  const p = await playerFor(req, res);
  if (!p) return;
  const list = await Swing.find({ userId: p._id }).sort({ time: -1 }).limit(200);
  res.json({ swings: list.map((s) => swingOut(s, false)) });
}));

app.get('/coach/players/:id/swings/:sid', auth, wrap(async (req, res) => {
  const p = await playerFor(req, res);
  if (!p) return;
  const s = await Swing.findOne({ userId: p._id, sid: str(req.params.sid, 40) });
  if (!s) return res.status(404).json({ error: 'Not found' });
  const st = await State.findOne({ userId: p._id });
  res.json({ swing: swingOut(s, true), targets: st && st.data ? st.data.targets || {} : {} });
}));

// ---------- start ----------
mongoose.connect(MONGODB_URI).then(() => {
  app.listen(PORT, () => console.log('Listening on ' + PORT));
}).catch((e) => {
  console.error('Could not connect to MongoDB:', e.message);
  process.exit(1);
});
