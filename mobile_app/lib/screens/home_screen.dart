import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../models/result.dart';
import '../models/types.dart';
import '../services/benchmark_runner.dart';
import '../services/classification_engine.dart';
import 'benchmark_screen.dart';
import 'settings_sheet.dart';

class HomeScreen extends StatefulWidget {
  final ClassificationEngine engine;
  const HomeScreen({super.key, required this.engine});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _picker = ImagePicker();

  bool _loading = true;
  String? _loadError;
  bool _busy = false;

  Uint8List? _image;
  String _imageName = '';
  ExecMode _mode = ExecMode.device;
  ModelType _model = ModelType.float;
  UploadFormat _format = UploadFormat.original;

  ClassificationResult? _result;
  String? _error;

  ClassificationEngine get engine => widget.engine;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    try {
      await engine.init();
      await _loadSample();
    } catch (e) {
      _loadError = '$e';
    }
    if (mounted) setState(() => _loading = false);
    if (_loadError == null) await _maybeStartScriptedBenchmark();
  }

  /// Scripted experiments start the app with intent extras (see MainActivity.kt
  /// and experiments/scripts/run_experiments.ps1).
  Future<void> _maybeStartScriptedBenchmark() async {
    Map<String, String> args;
    try {
      args = (await const MethodChannel('launch_args').invokeMapMethod<String, String>('get')) ??
          {};
    } catch (_) {
      return;
    }
    if (args['bench'] != '1' || !mounted) return;
    if (args['edge_url'] != null) engine.edgeUrl = args['edge_url']!;
    if (args['cloud_url'] != null) engine.cloudUrl = args['cloud_url']!;
    Navigator.push(
        context,
        MaterialPageRoute(
            builder: (_) =>
                BenchmarkScreen(engine: engine, autoStart: BenchmarkConfig.fromArgs(args))));
  }

  Future<void> _loadSample() async {
    final data = await rootBundle.load('assets/samples/sample.jpg');
    setState(() {
      _image = data.buffer.asUint8List();
      _imageName = 'sample.jpg';
      _result = null;
    });
  }

  Future<void> _pick(ImageSource source) async {
    final file = await _picker.pickImage(source: source);
    if (file == null) return;
    final bytes = await file.readAsBytes();
    setState(() {
      _image = bytes;
      _imageName = file.name;
      _result = null;
      _error = null;
    });
  }

  Future<void> _classify() async {
    if (_image == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await engine.classify(
          imageBytes: _image!, mode: _mode, model: _model, format: _format);
      setState(() => _result = r);
    } on DioException catch (e) {
      setState(() => _error = 'Network error: ${e.message ?? e.type.name}');
    } catch (e) {
      setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Offload Classifier'),
        actions: [
          IconButton(
            tooltip: 'Benchmark',
            icon: const Icon(Icons.speed),
            onPressed: _loading || _loadError != null
                ? null
                : () => Navigator.push(context,
                    MaterialPageRoute(builder: (_) => BenchmarkScreen(engine: engine))),
          ),
          IconButton(
            tooltip: 'Servers',
            icon: const Icon(Icons.dns_outlined),
            onPressed: () => showSettingsSheet(context, engine),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _loadError != null
              ? Center(child: Text('Could not load models:\n$_loadError'))
              : _body(context),
    );
  }

  Widget _body(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _imageCard(),
        const SizedBox(height: 16),
        _label('Where to run'),
        SegmentedButton<ExecMode>(
          segments: [
            for (final m in ExecMode.values) ButtonSegment(value: m, label: Text(m.label))
          ],
          selected: {_mode},
          onSelectionChanged: (s) => setState(() => _mode = s.first),
        ),
        const SizedBox(height: 12),
        _label('Model'),
        SegmentedButton<ModelType>(
          segments: [
            for (final m in ModelType.values)
              ButtonSegment(
                value: m,
                label: Text(
                    '${m.label} (${((engine.local.modelSizeBytes[m] ?? 0) / 1e6).toStringAsFixed(1)} MB)'),
              )
          ],
          selected: {_model},
          onSelectionChanged: (s) => setState(() => _model = s.first),
        ),
        const SizedBox(height: 12),
        _label('Upload (when offloading)'),
        SegmentedButton<UploadFormat>(
          segments: [
            for (final f in UploadFormat.values) ButtonSegment(value: f, label: Text(f.label))
          ],
          selected: {_format},
          onSelectionChanged: _mode == ExecMode.device
              ? null
              : (s) => setState(() => _format = s.first),
        ),
        const SizedBox(height: 20),
        FilledButton.icon(
          onPressed: _busy || _image == null ? null : _classify,
          icon: _busy
              ? const SizedBox(
                  width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.play_arrow),
          label: Text(_busy ? 'Classifying...' : 'Classify'),
        ),
        const SizedBox(height: 16),
        if (_error != null)
          Card(
            color: Theme.of(context).colorScheme.errorContainer,
            child: Padding(padding: const EdgeInsets.all(12), child: Text(_error!)),
          ),
        if (_result != null) _ResultCard(result: _result!),
      ],
    );
  }

  Widget _label(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(text, style: Theme.of(context).textTheme.labelLarge),
      );

  Widget _imageCard() {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          SizedBox(
            height: 220,
            width: double.infinity,
            child: _image == null
                ? const Center(child: Text('No image'))
                : Image.memory(_image!, fit: BoxFit.contain),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    _image == null
                        ? ''
                        : '$_imageName  ·  ${(_image!.length / 1024).toStringAsFixed(0)} KB',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                IconButton(
                    tooltip: 'Sample',
                    onPressed: _busy ? null : _loadSample,
                    icon: const Icon(Icons.image_outlined)),
                IconButton(
                    tooltip: 'Gallery',
                    onPressed: _busy ? null : () => _pick(ImageSource.gallery),
                    icon: const Icon(Icons.photo_library_outlined)),
                IconButton(
                    tooltip: 'Camera',
                    onPressed: _busy ? null : () => _pick(ImageSource.camera),
                    icon: const Icon(Icons.photo_camera_outlined)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ResultCard extends StatelessWidget {
  final ClassificationResult result;
  const _ResultCard({required this.result});

  @override
  Widget build(BuildContext context) {
    final r = result;
    final t = Theme.of(context).textTheme;
    String ms(double? v) => v == null ? '-' : '${v.toStringAsFixed(1)} ms';

    final rows = <(String, String)>[
      ('Ran on', '${r.location.name.toUpperCase()}${r.mode == ExecMode.auto ? '  (Auto)' : ''}'),
      ('Model', r.model.label),
      ('Total time', ms(r.totalMs)),
      ('Inference', ms(r.inferenceMs)),
      ('Decode + preprocess', ms(r.decodeMs + r.preprocessMs)),
      if (r.location != Location.device) ...[
        ('Server total', ms(r.serverTotalMs)),
        ('Network', ms(r.networkMs)),
        ('Uploaded', '${(r.uploadBytes / 1024).toStringAsFixed(1)} KB'),
        if (r.attempts > 1) ('Attempts', '${r.attempts}'),
      ],
      if (r.clientPrepMs > 0) ('Compression', ms(r.clientPrepMs)),
      if (r.probeMs > 0) ('Network probe', ms(r.probeMs)),
    ];

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(r.label, style: t.headlineSmall),
            Text('${(r.confidence * 100).toStringAsFixed(1)} % confidence',
                style: t.bodyMedium),
            const Divider(height: 24),
            for (final (k, v) in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(children: [
                  Expanded(child: Text(k, style: t.bodyMedium)),
                  Text(v, style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
                ]),
              ),
            if (r.decision != null) ...[
              const Divider(height: 24),
              Text('Auto decision (predicted)', style: t.labelLarge),
              const SizedBox(height: 4),
              Text(r.decision!.explanation, style: t.bodySmall),
            ],
            const Divider(height: 24),
            Text('Top 5', style: t.labelLarge),
            for (final e in r.top5)
              Text('${(e.confidence * 100).toStringAsFixed(1)} %  ${e.label}', style: t.bodySmall),
          ],
        ),
      ),
    );
  }
}
