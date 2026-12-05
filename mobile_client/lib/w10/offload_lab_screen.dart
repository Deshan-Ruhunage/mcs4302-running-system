// Week 10 lab: run the same blur locally (in an isolate) or on the server,
// and log every trial to the backend (/w10/log -> backend/w10_results.csv).
// Requires Dart 3 (Flutter 3.10 or later), because it uses records.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'blur.dart';

/// The laptop as seen from the Android emulator. Change if needed.
const String kBaseUrl = 'http://10.0.2.2:8000';

/// Measured trials per run. One extra warm-up trial is logged but ignored.
const int kTrials = 10;

enum RunMode { local, server }

enum NetProfile { fast, slow }

/// Simulated network for server runs: (extra delay in ms, bandwidth in kbps; 0 = unlimited).
const Map<NetProfile, (int, int)> kProfiles = {
  NetProfile.fast: (0, 0),
  NetProfile.slow: (100, 10000),
};

class TrialResult {
  final double totalMs; // the whole trial, as the app sees it
  final double computeMs; // blur only: in the isolate, or on the server
  final bool checksumOk;
  const TrialResult(this.totalMs, this.computeMs, this.checksumOk);

  /// Local: isolate start-up and copying. Server: network + HTTP + JSON.
  double get overheadMs => totalMs - computeMs;
}

class OffloadLabScreen extends StatefulWidget {
  const OffloadLabScreen({super.key});

  @override
  State<OffloadLabScreen> createState() => _OffloadLabScreenState();
}

class _OffloadLabScreenState extends State<OffloadLabScreen> {
  RunMode _mode = RunMode.local;
  NetProfile _profile = NetProfile.fast;
  int _size = 512;
  int _passes = 1;
  bool _running = false;
  String _status = 'Ready';
  final List<String> _history = [];

  String get _profileName => _mode == RunMode.local ? 'local' : _profile.name;

  Uri _blurUri() {
    final (delayMs, kbps) = kProfiles[_profile]!;
    return Uri.parse('$kBaseUrl/w10/blur').replace(queryParameters: {
      'size': '$_size',
      'passes': '$_passes',
      'delay_ms': '$delayMs',
      'kbps': '$kbps',
    });
  }

  // ---------------------------------------------------------------------
  // TODO 1: run the blur locally in a background isolate and time it.
  //   1. Create and start a Stopwatch.
  //   2. final r = await compute(runBlurJob, BlurJob(pixels, _size, _passes));
  //   3. Stop the stopwatch. totalMs = elapsedMicroseconds / 1000.0
  //   4. return TrialResult(totalMs, r.computeMs, true);
  // ---------------------------------------------------------------------
  Future<TrialResult> _runLocalTrial(Uint8List pixels) async {
    final sw = Stopwatch()..start();
    final r = await compute(runBlurJob, BlurJob(pixels, _size, _passes));
    sw.stop();
    final totalMs = sw.elapsedMicroseconds / 1000.0;
    return TrialResult(totalMs, r.computeMs, true);
  }

  // ---------------------------------------------------------------------
  // TODO 2: send the image to the server and time the whole round trip.
  //   1. Create and start a Stopwatch.
  //   2. final resp = await http.post(_blurUri(),
  //        headers: {'Content-Type': 'application/octet-stream'},
  //        body: pixels).timeout(const Duration(seconds: 30));
  //   3. Stop the stopwatch. If resp.statusCode != 200, throw an Exception.
  //   4. final data = jsonDecode(resp.body); it has 'checksum' and 'server_ms'.
  //   5. return TrialResult(totalMs, (data['server_ms'] as num).toDouble(),
  //        data['checksum'] == expected);
  // ---------------------------------------------------------------------
  Future<TrialResult> _runServerTrial(Uint8List pixels, int expected) async {
    final sw = Stopwatch()..start();
    final resp = await http
        .post(_blurUri(),
            headers: {'Content-Type': 'application/octet-stream'}, body: pixels)
        .timeout(const Duration(seconds: 30));
    sw.stop();
    if (resp.statusCode != 200) {
      throw Exception('Server returned ${resp.statusCode}: ${resp.body}');
    }
    final totalMs = sw.elapsedMicroseconds / 1000.0;
    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    return TrialResult(totalMs, (data['server_ms'] as num).toDouble(),
        data['checksum'] == expected);
  }

  Future<bool> _log(TrialResult r, int trial, bool warmup, int bytes) async {
    final row = {
      'mode': _mode.name,
      'profile': _profileName,
      'size': _size,
      'passes': _passes,
      'trial': trial,
      'warmup': warmup ? 1 : 0,
      'total_ms': r.totalMs.toStringAsFixed(3),
      'compute_ms': r.computeMs.toStringAsFixed(3),
      'overhead_ms': r.overheadMs.toStringAsFixed(3),
      'bytes': bytes,
      'checksum_ok': r.checksumOk ? 1 : 0,
    };
    try {
      final resp = await http
          .post(Uri.parse('$kBaseUrl/w10/log'),
              headers: {'Content-Type': 'application/json'}, body: jsonEncode(row))
          .timeout(const Duration(seconds: 10));
      return resp.statusCode == 200;
    } catch (_) {
      return false; // never stop the experiment because logging failed
    }
  }

  static double _median(List<double> xs) {
    final s = [...xs]..sort();
    final m = s.length ~/ 2;
    return s.length.isOdd ? s[m] : (s[m - 1] + s[m]) / 2;
  }

  static double _p95(List<double> xs) {
    final s = [...xs]..sort();
    final k = 0.95 * (s.length - 1);
    final lo = k.floor(), hi = k.ceil();
    return s[lo] + (s[hi] - s[lo]) * (k - lo);
  }

  Future<void> _run() async {
    setState(() {
      _running = true;
      _status = 'Preparing...';
    });
    final label = '${_mode.name} (${_profileName}), $_size px, $_passes passes';
    try {
      final pixels = makeImage(_size);
      var expected = 0;
      if (_mode == RunMode.server) {
        setState(() => _status = 'Computing the reference checksum locally...');
        expected = (await compute(runBlurJob, BlurJob(pixels, _size, _passes))).checksum;
      }
      final totals = <double>[];
      var ok = 0;
      var notLogged = 0;
      for (var t = 0; t <= kTrials; t++) {
        setState(() => _status = t == 0 ? 'Warm-up trial...' : 'Trial $t of $kTrials...');
        final r = _mode == RunMode.local
            ? await _runLocalTrial(pixels)
            : await _runServerTrial(pixels, expected);
        final warmup = t == 0;
        if (!await _log(r, t, warmup, pixels.length)) notLogged++;
        if (!warmup) {
          totals.add(r.totalMs);
          if (r.checksumOk) ok++;
        }
      }
      // Local runs are the reference, so only server runs are checked.
      final check = _mode == RunMode.server ? ', checksum OK $ok/$kTrials' : '';
      final line = '$label: median ${_median(totals).toStringAsFixed(1)} ms, '
          'p95 ${_p95(totals).toStringAsFixed(1)} ms$check';
      final warn = notLogged > 0
          ? '\nWARNING: $notLogged trials were not logged. Is the backend running?'
          : '';
      setState(() {
        _status = 'Done. $line$warn';
        _history.insert(0, line);
      });
    } catch (e) {
      setState(() => _status = 'Error: $e');
    } finally {
      setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Week 10: Offload lab')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          DropdownButtonFormField<RunMode>(
            value: _mode,
            decoration: const InputDecoration(labelText: 'Where to run'),
            items: const [
              DropdownMenuItem(value: RunMode.local, child: Text('Local (phone, isolate)')),
              DropdownMenuItem(value: RunMode.server, child: Text('Server (offload)')),
            ],
            onChanged: _running ? null : (v) => setState(() => _mode = v!),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<NetProfile>(
            value: _profile,
            decoration: const InputDecoration(labelText: 'Network (server runs only)'),
            items: const [
              DropdownMenuItem(value: NetProfile.fast, child: Text('Fast (no added delay)')),
              DropdownMenuItem(value: NetProfile.slow, child: Text('Slow (+100 ms, 10 Mbps)')),
            ],
            onChanged: (_running || _mode == RunMode.local)
                ? null
                : (v) => setState(() => _profile = v!),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<int>(
            value: _size,
            decoration: const InputDecoration(labelText: 'Image size (data)'),
            items: const [
              DropdownMenuItem(value: 512, child: Text('512 x 512 (256 KiB)')),
              DropdownMenuItem(value: 1024, child: Text('1024 x 1024 (1 MiB)')),
            ],
            onChanged: _running ? null : (v) => setState(() => _size = v!),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<int>(
            value: _passes,
            decoration: const InputDecoration(labelText: 'Blur passes (computation)'),
            items: const [
              DropdownMenuItem(value: 1, child: Text('1')),
              DropdownMenuItem(value: 5, child: Text('5')),
              DropdownMenuItem(value: 20, child: Text('20')),
              DropdownMenuItem(value: 50, child: Text('50')),
            ],
            onChanged: _running ? null : (v) => setState(() => _passes = v!),
          ),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: _running ? null : _run,
            child: Text(_running ? 'Running...' : 'Run ${kTrials + 1} trials'),
          ),
          const SizedBox(height: 16),
          Text(_status),
          const Divider(height: 32),
          Text('Completed runs', style: Theme.of(context).textTheme.titleMedium),
          ..._history.map((h) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(h),
              )),
        ],
      ),
    );
  }
}
