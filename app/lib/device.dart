// Bluetooth link to the M5StickS3.
import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:universal_ble/universal_ble.dart';
import 'data.dart';

const _service = '7a1c0001-5b2e-4c1a-9d3f-2f6b8a4e1c10';
const _data = '7a1c0002-5b2e-4c1a-9d3f-2f6b8a4e1c10';
const _cmd = '7a1c0003-5b2e-4c1a-9d3f-2f6b8a4e1c10';

class RawSwing {
  final int contact, flags, snapMs, verdict;
  final List<Sample> samples;
  RawSwing(this.contact, this.flags, this.snapMs, this.verdict, this.samples);
}

class Device extends ChangeNotifier {
  String? _id;
  bool busy = false;
  String status = 'Not connected';
  double flex = 0, dev = 0, rot = 0;
  int battery = 0;
  bool zeroed = false, sensorError = false, zeroRefused = false;
  String raw = '-';

  void Function()? onConnected;
  void Function(RawSwing)? onSwing;

  StreamSubscription<Uint8List>? _values;
  StreamSubscription<bool>? _link;
  List<Sample?> _buffer = [];
  int _contact = 0, _flags = 0, _snap = 0, _verdict = 255;

  Set<String> _seen = {};
  bool get connected => _id != null;

  Future<void> connect() async {
    if (busy || connected) return;
    busy = true;
    status = 'Searching...';
    notifyListeners();
    StreamSubscription<BleDevice>? scan;
    try {
      await UniversalBle.requestPermissions();
      final power = await UniversalBle.getBluetoothAvailabilityState();
      if (power != AvailabilityState.poweredOn) {
        throw const _Problem('Bluetooth is off or not allowed. Switch Bluetooth on and '
            'allow "Nearby devices" for this app in the phone settings.');
      }
      final found = Completer<String>();
      final seen = <String>{};
      scan = UniversalBle.scanStream.listen((d) {
        seen.add(d.deviceId);
        final name = (d.name ?? '');
        if ((name.startsWith('PadelWrist') || d.services.contains(_service)) &&
            !found.isCompleted) {
          found.complete(d.deviceId);
        }
      });
      _seen = seen;
      await UniversalBle.startScan();
      final id = await found.future.timeout(const Duration(seconds: 15));
      await UniversalBle.stopScan();
      status = 'Found it, connecting...';
      notifyListeners();
      await UniversalBle.connect(id);
      await UniversalBle.discoverServices(id);
      _values = UniversalBle.characteristicValueStream(id, _data).listen(_receive);
      await UniversalBle.subscribeNotifications(id, _service, _data);
      _link = UniversalBle.connectionStream(id).listen((up) {
        if (!up) _lost();
      });
      _id = id;
      status = 'Connected';
      onConnected?.call();
    } catch (e) {
      if (e is _Problem) {
        status = e.message;
      } else if (e is TimeoutException) {
        status = 'The stick was not found (${_seen.length} other Bluetooth devices '
            'seen). Check that it is switched on, running the Padel Wrist firmware, and '
            'not connected to another phone or app. Then try again.';
      } else {
        status = 'Found the stick but could not connect: $e';
      }
      debugPrint('$e');
      try {
        await UniversalBle.stopScan();
      } catch (_) {}
    } finally {
      await scan?.cancel();
      busy = false;
      notifyListeners();
    }
  }

  void _lost() {
    _id = null;
    _values?.cancel();
    _link?.cancel();
    status = 'Disconnected';
    notifyListeners();
  }

  Future<void> _queue = Future.value();

  /// Writes are chained so they never arrive back to back.
  Future<void> send(List<int> bytes) =>
      _queue = _queue.then((_) => _write(bytes));

  Future<void> _write(List<int> bytes) async {
    final id = _id;
    if (id == null) return;
    try {
      await UniversalBle.write(id, _service, _cmd, Uint8List.fromList(bytes));
      // the device handles one command at a time
      await Future<void>.delayed(const Duration(milliseconds: 40));
    } catch (e) {
      debugPrint('write failed: $e');
    }
  }

  void _receive(Uint8List p) {
    if (p.isEmpty) return;
    final b = ByteData.sublistView(p);
    int i16(int at) => b.getInt16(at, Endian.little);
    if (p[0] == 1 && p.length >= 9) {
      flex = i16(1) / 10;
      dev = i16(3) / 10;
      rot = i16(5) / 10;
      battery = p[7];
      zeroed = p[8] & 1 != 0;
      sensorError = p[8] & 2 != 0;
      zeroRefused = p[8] & 4 != 0;
      notifyListeners();
    } else if (p[0] == 2 && p.length >= 9) {
      _buffer = List<Sample?>.filled(p[3], null);
      _contact = p[4];
      _flags = p[5];
      _snap = i16(6);
      _verdict = p[8];
      status = 'Receiving swing...';
      notifyListeners();
    } else if (p[0] == 3 && p.length >= 18 && p[1] < _buffer.length) {
      _buffer[p[1]] = Sample(
          i16(2) / 10, i16(4) / 10, i16(6) / 10, i16(8).toDouble(),
          i16(10).toDouble(), i16(12).toDouble(), i16(14) / 100, i16(16) / 10);
    } else if (p[0] == 4) {
      final complete = _buffer.isNotEmpty && !_buffer.contains(null);
      status = complete ? 'Connected' : 'Swing lost in transfer, try again';
      if (complete) {
        onSwing?.call(
            RawSwing(_contact, _flags, _snap, _verdict, _buffer.cast<Sample>()));
      }
      _buffer = [];
      notifyListeners();
    } else if (p[0] == 5 && p.length >= 13) {
      String three(int at) =>
          [0, 2, 4].map((o) => (i16(at + o) / 100).toStringAsFixed(1)).join('  ');
      raw = 'Forearm: ${three(1)}\nHand: ${three(7)}';
      notifyListeners();
    }
  }
}

class _Problem implements Exception {
  final String message;
  const _Problem(this.message);
  @override
  String toString() => message;
}
