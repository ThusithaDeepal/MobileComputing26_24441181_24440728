import 'dart:typed_data';

import '../models/result.dart';
import '../models/types.dart';
import 'auto_decider.dart';
import 'image_utils.dart';
import 'local_classifier.dart';
import 'network_probe.dart';
import 'remote_classifier.dart';

/// Runs one classification in the requested mode and measures it.
class ClassificationEngine {
  final LocalClassifier local = LocalClassifier();
  final RemoteClassifier remote = RemoteClassifier();
  final NetworkProbe _probe = NetworkProbe();
  final AutoDecider decider = AutoDecider();

  /// 10.0.2.2 is the host laptop as seen from the Android emulator.
  String edgeUrl = 'http://10.0.2.2:8000';
  /// Render free tier, Singapore region (see render.yaml).
  String cloudUrl = 'https://mc-offload-cloud.onrender.com';

  /// Network estimates are reused for this long, so Auto mode does not
  /// pay the probing cost on every image.
  Duration probeMaxAge = const Duration(seconds: 30);
  NetworkEstimate? edgeNet, cloudNet;

  Future<void> init() => local.load();

  String urlFor(Location l) => l == Location.edge ? edgeUrl : cloudUrl;

  Future<ClassificationResult> classify({
    required Uint8List imageBytes,
    required ExecMode mode,
    required ModelType model,
    required UploadFormat format,
    bool forceProbe = false,
  }) async {
    final total = Stopwatch()..start();
    switch (mode) {
      case ExecMode.device:
        final r = await _runLocal(imageBytes, mode, model, format);
        return r.copyWith(totalMs: _ms(total));
      case ExecMode.edge:
      case ExecMode.cloud:
        final loc = mode == ExecMode.edge ? Location.edge : Location.cloud;
        final payload = await _payload(imageBytes, format);
        final r = await _runRemote(loc, payload, mode, model, format);
        return r.copyWith(totalMs: _ms(total));
      case ExecMode.auto:
        final payload = await _payload(imageBytes, format);
        final probeSw = Stopwatch()..start();
        await _refreshProbes(force: forceProbe);
        final probeMs = _ms(probeSw);
        final decision = decider.decide(
            uploadBytes: payload.bytes.length, model: model, edge: edgeNet, cloud: cloudNet);
        final r = decision.choice == Location.device
            ? await _runLocal(imageBytes, mode, model, format, prepMs: payload.ms)
            : await _runRemote(decision.choice, payload, mode, model, format);
        return r.copyWith(totalMs: _ms(total), probeMs: probeMs, decision: decision);
    }
  }

  /// Probe edge and cloud if the cached estimates are old. An unreachable
  /// server gets no estimate, so Auto mode will not choose it.
  Future<void> _refreshProbes({bool force = false}) async {
    Future<NetworkEstimate?> probeOne(String url, NetworkEstimate? cached) async {
      if (url.isEmpty) return null;
      if (!force && cached != null && cached.isFresh(probeMaxAge)) return cached;
      try {
        return await _probe.probe(url);
      } catch (_) {
        return null;
      }
    }

    final results = await Future.wait([probeOne(edgeUrl, edgeNet), probeOne(cloudUrl, cloudNet)]);
    edgeNet = results[0];
    cloudNet = results[1];
  }

  Future<NetworkEstimate?> probeNow(Location l) async {
    final url = urlFor(l);
    if (url.isEmpty) return null;
    final n = await _probe.probe(url);
    if (l == Location.edge) {
      edgeNet = n;
    } else {
      cloudNet = n;
    }
    return n;
  }

  Future<CompressedImage> _payload(Uint8List original, UploadFormat format) async =>
      format == UploadFormat.compressed
          ? await compressForUpload(original)
          : CompressedImage(original, 0);

  Future<ClassificationResult> _runLocal(
      Uint8List bytes, ExecMode mode, ModelType model, UploadFormat format,
      {double prepMs = 0}) async {
    final sw = Stopwatch()..start();
    final r = await local.classify(bytes, model);
    decider.observeLocal(model, _ms(sw));
    return ClassificationResult(
      mode: mode,
      location: Location.device,
      model: model,
      uploadFormat: format,
      label: r.top5.first.label,
      classIndex: r.classIndex,
      confidence: r.confidence,
      top5: r.top5,
      totalMs: _ms(sw),
      clientPrepMs: prepMs,
      decodeMs: r.decodeMs,
      preprocessMs: r.preprocessMs,
      inferenceMs: r.inferenceMs,
    );
  }

  Future<ClassificationResult> _runRemote(Location loc, CompressedImage payload, ExecMode mode,
      ModelType model, UploadFormat format) async {
    final url = urlFor(loc);
    if (url.isEmpty) throw StateError('No ${loc.name} server URL set (see settings)');
    final r = await remote.classify(url, payload.bytes, model);
    decider.observeServer(loc, model, r.serverTotalMs);
    return ClassificationResult(
      mode: mode,
      location: loc,
      model: model,
      uploadFormat: format,
      label: r.label,
      classIndex: r.classIndex,
      confidence: r.confidence,
      top5: r.top5,
      totalMs: r.requestMs,
      clientPrepMs: payload.ms,
      decodeMs: r.decodeMs,
      preprocessMs: r.preprocessMs,
      inferenceMs: r.inferenceMs,
      serverTotalMs: r.serverTotalMs,
      requestMs: r.requestMs,
      uploadBytes: payload.bytes.length,
      attempts: r.attempts,
    );
  }

  static double _ms(Stopwatch sw) => sw.elapsedMicroseconds / 1000;
}
