// Accounts: sign in, sync swings to the server, and the coach view.
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'arm.dart';
import 'data.dart';
import 'extras.dart';
import 'main.dart';

class Account extends ChangeNotifier {
  final Store store;
  Account(this.store);

  String url = '';
  String? token;
  Map<String, dynamic>? user;
  final Set<String> synced = {};
  String lastPull = '';
  bool skipped = false;
  bool loaded = false;
  bool busy = false;
  String message = '';
  DateTime? lastSync;
  List<Map<String, dynamic>> myCoaches = [];
  late File _file;

  bool get signedIn => token != null;
  String get role => (user?['role'] as String?) ?? 'player';
  String get name => (user?['name'] as String?) ?? '';
  String get email => (user?['email'] as String?) ?? '';
  String get inviteCode => (user?['inviteCode'] as String?) ?? '';

  Future<void> load() async {
    final dir = await getApplicationDocumentsDirectory();
    _file = File('${dir.path}/account.json');
    if (await _file.exists()) {
      final j = jsonDecode(await _file.readAsString()) as Map<String, dynamic>;
      url = (j['url'] as String?) ?? '';
      token = j['token'] as String?;
      user = j['user'] as Map<String, dynamic>?;
      synced.addAll(((j['synced'] as List?) ?? []).cast<String>());
      lastPull = (j['lastPull'] as String?) ?? '';
      skipped = (j['skipped'] as bool?) ?? false;
    }
    loaded = true;
    notifyListeners();
  }

  Future<void> _save() => _file.writeAsString(jsonEncode({
        'url': url, 'token': token, 'user': user, 'synced': synced.toList(),
        'lastPull': lastPull, 'skipped': skipped,
      }));

  Future<void> skip() async {
    skipped = true;
    await _save();
    notifyListeners();
  }

  Future<void> setUrl(String v) async {
    var u = v.trim();
    while (u.endsWith('/')) {
      u = u.substring(0, u.length - 1);
    }
    if (u.isNotEmpty && !u.startsWith('http')) u = 'https://$u';
    url = u;
    await _save();
  }

  /// Calls the server. Throws a readable String on failure.
  Future<Map<String, dynamic>> call(String method, String path, {Object? body}) async {
    if (url.isEmpty) throw 'Enter the server address first';
    final uri = Uri.parse('$url$path');
    final headers = {
      'Content-Type': 'application/json',
      if (token != null) 'Authorization': 'Bearer $token',
    };
    try {
      late http.Response r;
      final data = body == null ? null : jsonEncode(body);
      switch (method) {
        case 'POST':
          r = await http.post(uri, headers: headers, body: data);
        case 'PUT':
          r = await http.put(uri, headers: headers, body: data);
        case 'DELETE':
          r = await http.delete(uri, headers: headers);
        default:
          r = await http.get(uri, headers: headers);
      }
      final decoded = r.body.isEmpty ? <String, dynamic>{} : jsonDecode(r.body);
      final map = decoded is Map<String, dynamic> ? decoded : <String, dynamic>{};
      if (r.statusCode == 401 && token != null) {
        token = null;
        user = null;
        await _save();
        notifyListeners();
        throw 'Signed out. Please sign in again.';
      }
      if (r.statusCode >= 400) throw (map['error'] as String?) ?? 'Server error ${r.statusCode}';
      return map;
    } on SocketException {
      throw 'No connection to the server';
    } on HttpException {
      throw 'No connection to the server';
    } on FormatException {
      throw 'The server address does not look right';
    }
  }

  Future<String?> register(String email, String password, String name, String role,
      bool consent) =>
      _auth('/auth/register', {
        'email': email.trim(), 'password': password, 'name': name.trim(),
        'role': role, 'consent': consent,
      });

  Future<String?> login(String email, String password) =>
      _auth('/auth/login', {'email': email.trim(), 'password': password});

  Future<String?> _auth(String path, Map<String, dynamic> body) async {
    busy = true;
    message = '';
    notifyListeners();
    try {
      final r = await call('POST', path, body: body);
      token = r['token'] as String;
      user = r['user'] as Map<String, dynamic>;
      await _save();
      busy = false;
      notifyListeners();
      await sync();
      return null;
    } catch (e) {
      return '$e';
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  /// Pulls what the account has, then pushes what is new on this phone.
  Future<void> sync() async {
    if (!signedIn || busy) return;
    busy = true;
    message = 'Syncing...';
    notifyListeners();
    try {
      final remote = await call('GET', '/sync/state');
      store.mergeState((remote['data'] as Map<String, dynamic>?) ?? {});
      await call('PUT', '/sync/state', body: {'data': store.stateJson()});

      final todo = store.swings.where((s) => !synced.contains(s.id)).toList();
      for (var i = 0; i < todo.length; i += 20) {
        final batch = todo.skip(i).take(20).toList();
        final out = [];
        for (final s in batch) {
          out.add({
            'id': s.id, 'profileId': s.profileId, 'stroke': s.stroke,
            'time': s.time.toUtc().toIso8601String(), 'verdict': s.verdict,
            'flags': s.flags, 'metrics': s.metrics,
            'samples': await store.readSamples(s.id),
          });
        }
        final r = await call('PUT', '/sync/swings', body: {'swings': out});
        synced.addAll(((r['saved'] as List?) ?? []).cast<String>());
      }

      var guard = 0;
      while (guard++ < 200) {
        final q = lastPull.isEmpty ? '' : '?since=${Uri.encodeQueryComponent(lastPull)}';
        final r = await call('GET', '/sync/swings$q');
        final list = ((r['swings'] as List?) ?? []).cast<Map<String, dynamic>>();
        for (final s in list) {
          final id = s['id'] as String;
          synced.add(id);
          if (store.swings.any((x) => x.id == id)) continue;
          final metrics = <String, dynamic>{};
          ((s['metrics'] as Map?) ?? {}).forEach((k, v) {
            if (v is num) metrics[k as String] = v;
          });
          store.swings.add(Swing.fromJson({
            'id': id, 'p': (s['profileId'] as String?) ?? 'p1',
            's': (s['stroke'] as String?) ?? '', 't': s['time'] as String,
            'v': (s['verdict'] as num?)?.toInt() ?? 255,
            'f': (s['flags'] as num?)?.toInt() ?? 0, 'm': metrics,
          }));
          final csv = (s['samples'] as String?) ?? '';
          if (csv.isNotEmpty) await store.writeSamples(id, csv);
        }
        final last = r['last'];
        if (last is String) lastPull = last;
        if (list.length < 50 || last == null) break;
      }
      store.swings.sort((a, b) => a.time.compareTo(b.time));
      await store.save();
      final me = await call('GET', '/me');
      user = me['user'] as Map<String, dynamic>;
      myCoaches = ((me['coaches'] as List?) ?? []).cast<Map<String, dynamic>>();
      lastSync = DateTime.now();
      message = 'Synced';
      await _save();
    } catch (e) {
      message = 'Sync failed: $e';
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  /// Signs out and clears this phone, so the next person starts fresh.
  Future<String?> logout() async {
    await sync();
    if (message.startsWith('Sync failed')) {
      return 'Could not sync, so nothing was cleared. Connect to the internet and try again.';
    }
    token = null;
    user = null;
    synced.clear();
    lastPull = '';
    myCoaches = [];
    await store.clearAll();
    await _save();
    notifyListeners();
    return null;
  }

  Future<String?> deleteAccount() async {
    try {
      await call('DELETE', '/me');
    } catch (e) {
      return '$e';
    }
    token = null;
    user = null;
    synced.clear();
    lastPull = '';
    myCoaches = [];
    await store.clearAll();
    await _save();
    notifyListeners();
    return null;
  }

  Future<String?> revokeCoach(String id) async {
    try {
      await call('DELETE', '/me/coaches/$id');
      myCoaches.removeWhere((c) => c['id'] == id);
      notifyListeners();
      return null;
    } catch (e) {
      return '$e';
    }
  }

  Future<String?> linkPlayer(String code) async {
    try {
      final r = await call('POST', '/coach/link', body: {'code': code});
      return 'Linked: ${r['name']}';
    } catch (e) {
      return '$e';
    }
  }
}

// ---------- screens ----------
class AccountPage extends StatefulWidget {
  final AppState app;
  final bool gate; // first launch: offers "continue without account"
  const AccountPage(this.app, {this.gate = false, super.key});
  @override
  State<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends State<AccountPage> {
  late final TextEditingController server =
      TextEditingController(text: widget.app.account.url);
  final email = TextEditingController();
  final password = TextEditingController();
  final name = TextEditingController();
  bool creating = false, consent = false;
  String role = 'player';
  String? error;
  String? info;

  Account get acc => widget.app.account;

  Future<void> submit() async {
    setState(() {
      error = null;
      info = null;
    });
    await acc.setUrl(server.text);
    final err = creating
        ? await acc.register(email.text, password.text, name.text, role, consent)
        : await acc.login(email.text, password.text);
    if (!mounted) return;
    setState(() => error = err);
    if (err == null) widget.app.afterAccountChange();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: acc,
      builder: (context, _) => acc.signedIn ? signedIn(context) : form(context),
    );
  }

  Widget form(BuildContext context) => ListView(padding: const EdgeInsets.all(16), children: [
        const SizedBox(height: 8),
        Text(creating ? 'Create your account' : 'Sign in',
            style: const TextStyle(fontSize: 26)),
        const Text('An account keeps your swings and targets safe and lets you open them '
            'on any phone, over time.'),
        const SizedBox(height: 12),
        TextField(
          controller: server,
          keyboardType: TextInputType.url,
          autocorrect: false,
          decoration: const InputDecoration(
              labelText: 'Server address', hintText: 'https://your-server.onrender.com'),
        ),
        if (creating)
          TextField(controller: name, decoration: const InputDecoration(labelText: 'Your name')),
        TextField(
          controller: email,
          keyboardType: TextInputType.emailAddress,
          autocorrect: false,
          decoration: const InputDecoration(labelText: 'Email'),
        ),
        TextField(
          controller: password,
          obscureText: true,
          decoration: InputDecoration(
              labelText: creating ? 'Password (8 or more characters)' : 'Password'),
        ),
        if (creating) ...[
          const SizedBox(height: 8),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'player', label: Text('Player')),
              ButtonSegment(value: 'coach', label: Text('Coach')),
            ],
            selected: {role},
            onSelectionChanged: (v) => setState(() => role = v.first),
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: consent,
            onChanged: (v) => setState(() => consent = v ?? false),
            title: const Text('I am 18 or older, or a parent or guardian agrees to this account '
                'and to storing the swing data.'),
          ),
        ],
        const SizedBox(height: 8),
        if (error != null) Text(error!, style: const TextStyle(color: Colors.redAccent)),
        if (acc.busy) const LinearProgressIndicator(),
        FilledButton(
          onPressed: acc.busy ? null : submit,
          child: Text(creating ? 'Create account' : 'Sign in'),
        ),
        TextButton(
          onPressed: () => setState(() {
            creating = !creating;
            error = null;
          }),
          child: Text(creating ? 'I already have an account' : 'Create a new account'),
        ),
        if (widget.gate)
          TextButton(
            onPressed: acc.skip,
            child: const Text('Continue without an account (data stays on this phone)'),
          ),
      ]);

  Widget signedIn(BuildContext context) {
    final w = widget.app;
    return ListView(padding: const EdgeInsets.all(16), children: [
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.account_circle, size: 40),
        title: Text(acc.name),
        subtitle: Text('${acc.email} · ${acc.role == 'coach' ? 'Coach' : 'Player'}'),
      ),
      if (acc.busy) const LinearProgressIndicator(),
      Text(acc.message.isEmpty
          ? (acc.lastSync == null ? 'Not synced yet' : 'Synced')
          : acc.message),
      if (acc.lastSync != null)
        Text('Last sync: ${acc.lastSync!.toLocal().toString().substring(0, 16)}'),
      FilledButton(onPressed: acc.busy ? null : acc.sync, child: const Text('Sync now')),
      const Divider(),
      if (acc.role == 'coach') ...[
        const Text('Coach tools', style: TextStyle(fontSize: 18)),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.groups),
          title: const Text('My players'),
          subtitle: const Text('See swings of players who shared their code with you'),
          onTap: () => openPage(context, w, 'My players', () => CoachPage(w)),
        ),
      ] else ...[
        const Text('Share with your coach', style: TextStyle(fontSize: 18)),
        const Text('Give this code to your coach so they can see your swings. '
            'They can only read, never change.'),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(acc.inviteCode, style: const TextStyle(fontSize: 28, letterSpacing: 3)),
          trailing: IconButton(
            icon: const Icon(Icons.copy),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: acc.inviteCode));
              ScaffoldMessenger.of(context)
                  .showSnackBar(const SnackBar(content: Text('Code copied')));
            },
          ),
        ),
        for (final c in acc.myCoaches)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.sports),
            title: Text('Coach ${c['name']}'),
            trailing: TextButton(
              onPressed: () async {
                final e = await acc.revokeCoach(c['id'] as String);
                if (e != null && context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e)));
                }
              },
              child: const Text('Remove'),
            ),
          ),
        if (acc.myCoaches.isEmpty) const Text('No coach linked yet.'),
      ],
      const Divider(),
      OutlinedButton(
        onPressed: () async {
          final e = await acc.logout();
          if (!context.mounted) return;
          if (e != null) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e)));
          } else {
            w.afterAccountChange();
          }
        },
        child: const Text('Sign out (clears this phone after syncing)'),
      ),
      TextButton(
        onPressed: () async {
          final ok = await showDialog<bool>(
            context: context,
            builder: (c) => AlertDialog(
              title: const Text('Delete account?'),
              content: const Text('This permanently deletes your account and every swing stored '
                  'on the server. It cannot be undone.'),
              actions: [
                TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
                TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Delete')),
              ],
            ),
          );
          if (ok != true) return;
          final e = await acc.deleteAccount();
          if (!context.mounted) return;
          if (e != null) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e)));
          } else {
            w.afterAccountChange();
          }
        },
        child: const Text('Delete my account and data', style: TextStyle(color: Colors.redAccent)),
      ),
    ]);
  }
}

// ---------- coach view ----------
class CoachPage extends StatefulWidget {
  final AppState app;
  const CoachPage(this.app, {super.key});
  @override
  State<CoachPage> createState() => _CoachPageState();
}

class _CoachPageState extends State<CoachPage> {
  final code = TextEditingController();
  List<Map<String, dynamic>> players = [];
  String? note;
  bool loading = true;

  Account get acc => widget.app.account;

  @override
  void initState() {
    super.initState();
    refresh();
  }

  Future<void> refresh() async {
    try {
      final r = await acc.call('GET', '/coach/players');
      players = ((r['players'] as List?) ?? []).cast<Map<String, dynamic>>();
      note = null;
    } catch (e) {
      note = '$e';
    }
    if (mounted) setState(() => loading = false);
  }

  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.all(16), children: [
        const Text("Add a player with the code from their app's Account page."),
        Row(children: [
          Expanded(
            child: TextField(
              controller: code,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(labelText: 'Player code'),
            ),
          ),
          const SizedBox(width: 8),
          FilledButton(
            onPressed: () async {
              final r = await acc.linkPlayer(code.text);
              code.clear();
              note = r;
              await refresh();
            },
            child: const Text('Add'),
          ),
        ]),
        if (note != null) Text(note!),
        if (loading) const LinearProgressIndicator(),
        const Divider(),
        if (!loading && players.isEmpty) const Text('No players yet.'),
        for (final p in players)
          ListTile(
            leading: const Icon(Icons.person),
            title: Text('${p['name']}'),
            subtitle: Text('${p['swings']} swings'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => openPage(
                context, widget.app, '${p['name']}',
                () => PlayerSwingsPage(widget.app, p['id'] as String)),
          ),
      ]);
}

class PlayerSwingsPage extends StatefulWidget {
  final AppState app;
  final String playerId;
  const PlayerSwingsPage(this.app, this.playerId, {super.key});
  @override
  State<PlayerSwingsPage> createState() => _PlayerSwingsPageState();
}

class _PlayerSwingsPageState extends State<PlayerSwingsPage> {
  List<Map<String, dynamic>> swings = [];
  String? error;
  bool loading = true;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final r = await widget.app.account.call('GET', '/coach/players/${widget.playerId}/swings');
      swings = ((r['swings'] as List?) ?? []).cast<Map<String, dynamic>>();
    } catch (e) {
      error = '$e';
    }
    if (mounted) setState(() => loading = false);
  }

  String verdictText(int v) {
    if (v == 255) return 'Not judged';
    if (v == 0) return 'In range';
    return [
      if (v & 1 != 0) 'bending',
      if (v & 2 != 0) 'side to side',
      if (v & 4 != 0) 'rotation',
      if (v & 8 != 0) 'timing',
    ].join(', ');
  }

  @override
  Widget build(BuildContext context) {
    if (loading) return const Center(child: CircularProgressIndicator());
    if (error != null) return Center(child: Text(error!));
    if (swings.isEmpty) return const Center(child: Text('No swings yet.'));
    return ListView(children: [
      for (final s in swings)
        ListTile(
          leading: Icon(
            (s['verdict'] as num?) == 0 ? Icons.check_circle : Icons.cancel,
            color: (s['verdict'] as num?) == 255
                ? Colors.blueGrey
                : ((s['verdict'] as num?) == 0 ? Colors.green : Colors.redAccent),
          ),
          title: Text(strokeName((s['stroke'] as String?) ?? '')),
          subtitle: Text('${DateTime.parse(s['time'] as String).toLocal().toString().substring(0, 16)}'
              ' · ${verdictText((s['verdict'] as num?)?.toInt() ?? 255)}'),
          onTap: () => openPage(context, widget.app, 'Swing',
              () => PlayerSwingDetail(widget.app, widget.playerId, s['id'] as String)),
        ),
    ]);
  }
}

class PlayerSwingDetail extends StatefulWidget {
  final AppState app;
  final String playerId, swingId;
  const PlayerSwingDetail(this.app, this.playerId, this.swingId, {super.key});
  @override
  State<PlayerSwingDetail> createState() => _PlayerSwingDetailState();
}

class _PlayerSwingDetailState extends State<PlayerSwingDetail> {
  List<Sample> samples = [];
  int contact = 0;
  Target? target;
  String title = '';
  String? error;
  bool loading = true;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final r = await widget.app.account
          .call('GET', '/coach/players/${widget.playerId}/swings/${widget.swingId}');
      final s = r['swing'] as Map<String, dynamic>;
      final csv = (s['samples'] as String?) ?? '';
      var i = 0;
      for (final line in csv.split('\n')) {
        final c = line.trim().split(',');
        if (c.length < 10) continue;
        double d(int k) => double.tryParse(c[k]) ?? 0;
        if (int.tryParse(c[1]) == 0) contact = i;
        samples.add(Sample(d(2), d(3), d(4), d(5), d(6), d(7), d(8), d(9)));
        i++;
      }
      final targets = (r['targets'] as Map?) ?? {};
      final t = targets['${s['profileId']}|${s['stroke']}'];
      if (t is Map<String, dynamic>) target = Target.fromJson(t);
      final v = (s['verdict'] as num?)?.toInt() ?? 255;
      title = '${strokeName((s['stroke'] as String?) ?? '')}: '
          '${v == 255 ? 'not judged' : (v == 0 ? 'in range' : 'outside the target')}';
    } catch (e) {
      error = '$e';
    }
    if (mounted) setState(() => loading = false);
  }

  @override
  Widget build(BuildContext context) {
    if (loading) return const Center(child: CircularProgressIndicator());
    if (error != null) return Center(child: Text(error!));
    if (samples.isEmpty) return const Center(child: Text('No sample data stored for this swing.'));
    return ListView(padding: const EdgeInsets.all(16), children: [
      Text(title, style: const TextStyle(fontSize: 20)),
      const SizedBox(height: 8),
      ArmCompare(samples, contact, target),
      const SizedBox(height: 8),
      RangeCard(samples, contact, target),
      const SizedBox(height: 8),
      PhaseTable(samples, contact),
    ]);
  }
}
