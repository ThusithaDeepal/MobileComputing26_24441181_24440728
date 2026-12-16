import 'dart:async';

import 'package:flutter/material.dart';

import '../models/types.dart';
import '../services/benchmark_runner.dart';
import '../services/classification_engine.dart';

class BenchmarkScreen extends StatefulWidget {
  final ClassificationEngine engine;

  /// When set (scripted run), the screen takes this configuration and starts at once.
  final BenchmarkConfig? autoStart;
  const BenchmarkScreen({super.key, required this.engine, this.autoStart});

  @override
  State<BenchmarkScreen> createState() => _BenchmarkScreenState();
}

class _BenchmarkScreenState extends State<BenchmarkScreen> {
  late final BenchmarkRunner _runner = BenchmarkRunner(widget.engine);

  final _label = TextEditingController(text: 'wifi');
  final Set<ExecMode> _modes = {ExecMode.device, ExecMode.edge};
  final Set<ModelType> _models = {ModelType.float, ModelType.quant};
  final Set<UploadFormat> _formats = {UploadFormat.original};
  int _reps = 3;
  int _warmup = 2;
  int _maxImages = 0;
  bool _shuffle = true;
  bool _probeEvery = false;

  List<TestImage>? _images;
  String _folder = '';
  StreamSubscription<BenchmarkProgress>? _sub;
  BenchmarkProgress? _progress;

  bool get _running => _sub != null;

  @override
  void initState() {
    super.initState();
    final c = widget.autoStart;
    if (c != null) {
      _label.text = c.networkLabel;
      _modes
        ..clear()
        ..addAll(c.modes);
      _models
        ..clear()
        ..addAll(c.models);
      _formats
        ..clear()
        ..addAll(c.formats);
      _reps = c.repetitions;
      _warmup = c.warmupRuns;
      _maxImages = c.maxImages;
      _shuffle = c.shuffleOrder;
      _probeEvery = c.probeEveryAutoRun;
    }
    _reload().then((_) {
      if (c != null && mounted) _start();
    });
  }

  Future<void> _reload() async {
    final imgs = await BenchmarkRunner.loadTestSet();
    final dir = await BenchmarkRunner.baseDir();
    if (mounted) {
      setState(() {
        _images = imgs;
        _folder = dir.path;
      });
    }
  }

  BenchmarkConfig get _config => BenchmarkConfig(
        modes: _modes,
        models: _models,
        formats: _formats,
        repetitions: _reps,
        warmupRuns: _warmup,
        maxImages: _maxImages,
        networkLabel: _label.text,
        shuffleOrder: _shuffle,
        probeEveryAutoRun: _probeEvery,
      );

  int get _plannedRuns {
    final n = _images == null
        ? 0
        : (_maxImages > 0 && _maxImages < _images!.length ? _maxImages : _images!.length);
    return _reps * n * _runner.combosFor(_config).length;
  }

  void _start() {
    if (_images == null || _plannedRuns == 0) return;
    _sub = _runner.run(_config, _images!).listen(
      (p) => setState(() => _progress = p),
      onError: (e) => setState(() => _sub = null),
      onDone: () => setState(() => _sub = null),
    );
    setState(() {});
  }

  @override
  void dispose() {
    _runner.cancel();
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Benchmark')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _testSetCard(t),
          const SizedBox(height: 12),
          TextField(
            controller: _label,
            enabled: !_running,
            decoration: const InputDecoration(
              labelText: 'Network condition label',
              helperText: 'Match the emulator setting, e.g. wifi, 4g, 3g, poor',
            ),
          ),
          const SizedBox(height: 12),
          _chips<ExecMode>('Modes', ExecMode.values, _modes, (m) => m.label),
          _chips<ModelType>('Models', ModelType.values, _models, (m) => m.label),
          _chips<UploadFormat>('Upload formats (edge/cloud/auto)', UploadFormat.values, _formats,
              (f) => f.label),
          _counter('Repetitions', _reps, 1, 50, (v) => _reps = v),
          _counter('Warm-up runs (not logged)', _warmup, 0, 10, (v) => _warmup = v),
          _counter('Max images (0 = all)', _maxImages, 0, 1000, (v) => _maxImages = v, step: 10),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Shuffle order per image'),
            value: _shuffle,
            onChanged: _running ? null : (v) => setState(() => _shuffle = v),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Re-probe network on every Auto run'),
            subtitle: const Text('Off = reuse the estimate for 30 s'),
            value: _probeEvery,
            onChanged: _running ? null : (v) => setState(() => _probeEvery = v),
          ),
          const SizedBox(height: 8),
          _running
              ? OutlinedButton.icon(
                  onPressed: _runner.cancel,
                  icon: const Icon(Icons.stop),
                  label: const Text('Stop'))
              : FilledButton.icon(
                  onPressed: _plannedRuns == 0 ? null : _start,
                  icon: const Icon(Icons.speed),
                  label: Text('Run $_plannedRuns classifications')),
          const SizedBox(height: 16),
          if (_progress != null) _progressCard(t, _progress!),
        ],
      ),
    );
  }

  Widget _testSetCard(TextTheme t) {
    final imgs = _images;
    final labelled = imgs?.where((i) => i.trueIndex != null).length ?? 0;
    return Card(
      child: ListTile(
        title: Text(imgs == null ? 'Loading test set...' : 'Test set: ${imgs.length} images'
            ' ($labelled labelled)'),
        subtitle: Text('Folder: $_folder/testset\nResults: $_folder/results'),
        isThreeLine: true,
        trailing: IconButton(
            onPressed: _running ? null : _reload, icon: const Icon(Icons.refresh)),
      ),
    );
  }

  Widget _chips<T>(String title, List<T> values, Set<T> selected, String Function(T) label) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.labelLarge),
          Wrap(spacing: 8, children: [
            for (final v in values)
              FilterChip(
                label: Text(label(v)),
                selected: selected.contains(v),
                onSelected: _running
                    ? null
                    : (on) => setState(() => on ? selected.add(v) : selected.remove(v)),
              ),
          ]),
        ],
      ),
    );
  }

  Widget _counter(String title, int value, int min, int max, void Function(int) set,
      {int step = 1}) {
    return Row(children: [
      Expanded(child: Text(title)),
      IconButton(
          onPressed: _running || value <= min
              ? null
              : () => setState(() => set((value - step).clamp(min, max))),
          icon: const Icon(Icons.remove_circle_outline)),
      SizedBox(width: 40, child: Text('$value', textAlign: TextAlign.center)),
      IconButton(
          onPressed: _running || value >= max
              ? null
              : () => setState(() => set((value + step).clamp(min, max))),
          icon: const Icon(Icons.add_circle_outline)),
    ]);
  }

  Widget _progressCard(TextTheme t, BenchmarkProgress p) {
    String ms(double v) => v.toStringAsFixed(0);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            LinearProgressIndicator(value: p.total == 0 ? null : p.done / p.total),
            const SizedBox(height: 6),
            Text('${p.done} / ${p.total}  ·  ${p.status}', style: t.bodySmall),
            const SizedBox(height: 8),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                columnSpacing: 16,
                headingRowHeight: 32,
                dataRowMinHeight: 28,
                dataRowMaxHeight: 40,
                columns: const [
                  DataColumn(label: Text('Combo')),
                  DataColumn(label: Text('n'), numeric: true),
                  DataColumn(label: Text('Mean ms'), numeric: true),
                  DataColumn(label: Text('p95 ms'), numeric: true),
                  DataColumn(label: Text('Top-1'), numeric: true),
                  DataColumn(label: Text('Err'), numeric: true),
                ],
                rows: [
                  for (final e in p.stats.entries)
                    DataRow(cells: [
                      DataCell(Text(e.key +
                          (e.value.autoChoices.isEmpty
                              ? ''
                              : '\n→ ${e.value.autoChoices.entries.map((c) => '${c.key.name} ${c.value}').join(', ')}'))),
                      DataCell(Text('${e.value.totals.length}')),
                      DataCell(Text(ms(e.value.mean))),
                      DataCell(Text(ms(e.value.p95))),
                      DataCell(Text(e.value.top1 == null
                          ? '-'
                          : '${(e.value.top1! * 100).toStringAsFixed(0)}%')),
                      DataCell(Text('${e.value.errors}')),
                    ]),
                ],
              ),
            ),
            const SizedBox(height: 8),
            SelectableText('CSV: ${p.csvPath}', style: t.bodySmall),
          ],
        ),
      ),
    );
  }
}
