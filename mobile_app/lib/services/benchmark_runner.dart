import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../models/result.dart';
import '../models/types.dart';
import 'classification_engine.dart';

/// One labelled test image. [trueIndex] is the class index in labels.txt
/// (0 = background, 1..1000 = ImageNet classes), or null if unknown.
class TestImage {
  final String name;
  final int? trueIndex;
  final Future<Uint8List> Function() load;
  const TestImage(this.name, this.trueIndex, this.load);
}

class BenchmarkConfig {
  final Set<ExecMode> modes;
  final Set<ModelType> models;
  final Set<UploadFormat> formats;
  final int repetitions;
  final int warmupRuns;
  final int maxImages; // 0 = all
  final String networkLabel; // e.g. wifi / 4g / 3g / poor, set to match the emulator
  final bool shuffleOrder;
  final bool probeEveryAutoRun;

  const BenchmarkConfig({
    required this.modes,
    required this.models,
    required this.formats,
    this.repetitions = 3,
    this.warmupRuns = 2,
    this.maxImages = 0,
    this.networkLabel = 'wifi',
    this.shuffleOrder = true,
    this.probeEveryAutoRun = false,
  });

  /// Build from launch-intent extras (all strings), e.g.
  /// network=3g modes=device,edge,cloud,auto models=float,quant
  /// formats=original,compressed reps=3 warmup=2 max_images=20 shuffle=1 probe_every=0
  factory BenchmarkConfig.fromArgs(Map<String, String> a) {
    Set<T> parse<T extends Enum>(String? s, List<T> values, Set<T> fallback) {
      if (s == null || s.trim().isEmpty) return fallback;
      final names = s.split(',').map((e) => e.trim().toLowerCase()).toSet();
      final out = values.where((v) => names.contains(v.name)).toSet();
      return out.isEmpty ? fallback : out;
    }

    int i(String k, int d) => int.tryParse(a[k] ?? '') ?? d;
    bool b(String k, bool d) => a[k] == null ? d : a[k] == '1' || a[k] == 'true';
    return BenchmarkConfig(
      modes: parse(a['modes'], ExecMode.values, {ExecMode.device, ExecMode.edge}),
      models: parse(a['models'], ModelType.values, {ModelType.float}),
      formats: parse(a['formats'], UploadFormat.values, {UploadFormat.original}),
      repetitions: i('reps', 3),
      warmupRuns: i('warmup', 2),
      maxImages: i('max_images', 0),
      networkLabel: a['network'] ?? 'wifi',
      shuffleOrder: b('shuffle', true),
      probeEveryAutoRun: b('probe_every', false),
    );
  }
}

/// One combination of settings that is run for every image.
class Combo {
  final ExecMode mode;
  final ModelType model;
  final UploadFormat format;
  const Combo(this.mode, this.model, this.format);

  String get key => mode == ExecMode.device
      ? 'device | ${model.name}'
      : '${mode.name} | ${model.name} | ${format == UploadFormat.original ? 'orig' : '224'}';
}

/// Running statistics for one combo.
class ComboStats {
  final List<double> totals = [];
  int correctTop1 = 0, correctTop5 = 0, labelled = 0, errors = 0;
  final Map<Location, int> autoChoices = {};

  double get mean => totals.isEmpty ? 0 : totals.reduce((a, b) => a + b) / totals.length;
  double get p95 => percentile(totals, 95);
  double? get top1 => labelled == 0 ? null : correctTop1 / labelled;
}

double percentile(List<double> xs, double p) {
  if (xs.isEmpty) return 0;
  final s = [...xs]..sort();
  final i = (p / 100 * s.length).ceil() - 1;
  return s[i.clamp(0, s.length - 1)];
}

class BenchmarkProgress {
  final int done, total;
  final String status;
  final Map<String, ComboStats> stats;
  final String csvPath;
  final bool finished;
  const BenchmarkProgress(
      this.done, this.total, this.status, this.stats, this.csvPath, this.finished);
}

/// Runs every combo on every test image, [repetitions] times, and writes one
/// CSV row per run. For each image the combos run back-to-back (in random
/// order if [BenchmarkConfig.shuffleOrder]) so that all locations see the
/// same network conditions.
class BenchmarkRunner {
  final ClassificationEngine engine;
  BenchmarkRunner(this.engine);

  bool _cancelled = false;
  void cancel() => _cancelled = true;

  /// Folder on the phone: `/sdcard/Android/data/<app id>/files`
  /// Push a test set with:  adb push testset /sdcard/Android/data/lk.cmb.mcs4302.offload_classifier/files/
  static Future<Directory> baseDir() async =>
      await getExternalStorageDirectory() ?? await getApplicationDocumentsDirectory();

  static Future<List<TestImage>> loadTestSet() async {
    final dir = Directory('${(await baseDir()).path}/testset');
    final images = <TestImage>[];

    if (await dir.exists()) {
      final manifest = File('${dir.path}/manifest.csv');
      if (await manifest.exists()) {
        // manifest.csv: filename,class_index  (header line optional)
        for (final line in await manifest.readAsLines()) {
          final parts = line.split(',');
          if (parts.length < 2) continue;
          final idx = int.tryParse(parts[1].trim());
          if (idx == null) continue; // header
          final f = File('${dir.path}/${parts[0].trim()}');
          if (await f.exists()) images.add(TestImage(parts[0].trim(), idx, f.readAsBytes));
        }
      } else {
        await for (final e in dir.list()) {
          if (e is File && RegExp(r'\.(jpe?g|png)$', caseSensitive: false).hasMatch(e.path)) {
            images.add(TestImage(e.uri.pathSegments.last, null, e.readAsBytes));
          }
        }
        images.sort((a, b) => a.name.compareTo(b.name));
      }
    }

    if (images.isEmpty) {
      images.add(TestImage('sample.jpg', 653, () async {
        final d = await rootBundle.load('assets/samples/sample.jpg');
        return d.buffer.asUint8List();
      }));
    }
    return images;
  }

  List<Combo> combosFor(BenchmarkConfig c) {
    final combos = <Combo>[];
    for (final model in c.models) {
      for (final mode in c.modes) {
        if (mode == ExecMode.device) {
          combos.add(Combo(mode, model, UploadFormat.original)); // upload format irrelevant
        } else {
          for (final f in c.formats) {
            combos.add(Combo(mode, model, f));
          }
        }
      }
    }
    return combos;
  }

  Stream<BenchmarkProgress> run(BenchmarkConfig c, List<TestImage> allImages) async* {
    _cancelled = false;
    final images = c.maxImages > 0 ? allImages.take(c.maxImages).toList() : allImages;
    final combos = combosFor(c);
    final stats = {for (final k in combos) k.key: ComboStats()};
    final total = c.repetitions * images.length * combos.length;

    final resultsDir = Directory('${(await baseDir()).path}/results');
    await resultsDir.create(recursive: true);
    final stamp = DateTime.now().toIso8601String().replaceAll(RegExp(r'[:.]'), '-').substring(0, 19);
    final label = c.networkLabel.trim().isEmpty ? 'net' : c.networkLabel.trim();
    final file = File('${resultsDir.path}/bench_${label}_$stamp.csv');
    final sink = file.openWrite();
    sink.writeln(_csv([..._prefixHeader, ...ClassificationResult.csvHeader, 'error']));

    // Warm-up: first runs are slower (JIT, caches, TCP connection); not logged.
    if (c.warmupRuns > 0) {
      yield BenchmarkProgress(0, total, 'Warming up...', stats, file.path, false);
      final bytes = await images.first.load();
      for (var w = 0; w < c.warmupRuns && !_cancelled; w++) {
        for (final combo in combos) {
          try {
            await _runOne(combo, bytes, c, forceProbe: w == 0 && combo.mode == ExecMode.auto);
          } catch (_) {}
        }
      }
    }

    var done = 0, runId = 0;
    final rnd = Random(1234);
    try {
      for (var rep = 1; rep <= c.repetitions && !_cancelled; rep++) {
        for (final img in images) {
          if (_cancelled) break;
          final bytes = await img.load();
          final order = [...combos];
          if (c.shuffleOrder) order.shuffle(rnd);

          for (final combo in order) {
            if (_cancelled) break;
            runId++;
            final prefix = [runId, DateTime.now().toIso8601String(), label, rep, img.name,
              img.trueIndex ?? ''];
            final s = stats[combo.key]!;
            try {
              final r = await _runOne(combo, bytes, c, forceProbe: c.probeEveryAutoRun);
              final top1 = img.trueIndex == null ? null : r.classIndex == img.trueIndex;
              final top5 =
                  img.trueIndex == null ? null : r.top5.any((e) => e.index == img.trueIndex);
              s.totals.add(r.totalMs);
              if (img.trueIndex != null) {
                s.labelled++;
                if (top1!) s.correctTop1++;
                if (top5!) s.correctTop5++;
              }
              if (r.decision != null) {
                s.autoChoices.update(r.decision!.choice, (v) => v + 1, ifAbsent: () => 1);
              }
              sink.writeln(_csv([...prefix, _b(top1), _b(top5), ...r.toCsvRow(), '']));
            } catch (e) {
              s.errors++;
              final blank = List<Object?>.filled(ClassificationResult.csvHeader.length, '');
              blank[0] = combo.mode.name;
              blank[2] = combo.model.name;
              blank[3] = combo.format.name;
              sink.writeln(_csv([...prefix, '', '', ...blank, e.toString()]));
            }
            done++;
            yield BenchmarkProgress(done, total, 'Rep $rep · ${img.name} · ${combo.key}', stats,
                file.path, false);
          }
          await sink.flush();
        }
      }
    } finally {
      await sink.flush();
      await sink.close();
      // Marker for scripted runs (experiments/scripts/run_experiments.ps1)
      await File('${resultsDir.path}/LAST_DONE.txt')
          .writeAsString('${_cancelled ? 'cancelled' : 'finished'} ${file.path}\n');
    }
    yield BenchmarkProgress(done, total, _cancelled ? 'Cancelled' : 'Finished', stats, file.path,
        true);
  }

  Future<ClassificationResult> _runOne(Combo combo, Uint8List bytes, BenchmarkConfig c,
          {bool forceProbe = false}) =>
      engine.classify(
          imageBytes: bytes,
          mode: combo.mode,
          model: combo.model,
          format: combo.format,
          forceProbe: forceProbe);

  static const _prefixHeader = [
    'run_id', 'timestamp', 'network', 'rep', 'image', 'true_index', 'correct_top1', 'correct_top5'
  ];

  static String _b(bool? v) => v == null ? '' : (v ? '1' : '0');

  static String _csv(List<Object?> fields) => fields.map((f) {
        final s = f?.toString() ?? '';
        return s.contains(RegExp(r'[",\n]')) ? '"${s.replaceAll('"', '""')}"' : s;
      }).join(',');
}
