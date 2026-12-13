import 'types.dart';
import '../services/auto_decider.dart';

/// One classification, with all timings needed for the experiments.
/// All times are milliseconds measured with Stopwatch on the phone,
/// except server* fields which the server reports.
class ClassificationResult {
  final ExecMode mode;
  final Location location;
  final ModelType model;
  final UploadFormat uploadFormat;

  final String label;
  final int classIndex;
  final double confidence;
  final List<Top5Entry> top5;

  /// Button press -> result shown (includes probing in Auto mode).
  final double totalMs;

  /// Device-side work before sending (compression), 0 for originals.
  final double clientPrepMs;

  /// Network probe time (Auto mode only).
  final double probeMs;

  // Inference stages (device or server, depending on [location])
  final double decodeMs;
  final double preprocessMs;
  final double inferenceMs;

  // Offloading only
  final double? serverTotalMs;
  final double? requestMs; // HTTP request round trip of the successful attempt
  final int uploadBytes;
  final int attempts;

  final AutoDecision? decision;

  const ClassificationResult({
    required this.mode,
    required this.location,
    required this.model,
    required this.uploadFormat,
    required this.label,
    required this.classIndex,
    required this.confidence,
    required this.top5,
    required this.totalMs,
    this.clientPrepMs = 0,
    this.probeMs = 0,
    required this.decodeMs,
    required this.preprocessMs,
    required this.inferenceMs,
    this.serverTotalMs,
    this.requestMs,
    this.uploadBytes = 0,
    this.attempts = 1,
    this.decision,
  });

  /// Network part of an offloaded request = request time - server processing.
  double? get networkMs =>
      (requestMs != null && serverTotalMs != null) ? requestMs! - serverTotalMs! : null;

  ClassificationResult copyWith({double? totalMs, double? probeMs, AutoDecision? decision}) =>
      ClassificationResult(
        mode: mode,
        location: location,
        model: model,
        uploadFormat: uploadFormat,
        label: label,
        classIndex: classIndex,
        confidence: confidence,
        top5: top5,
        totalMs: totalMs ?? this.totalMs,
        clientPrepMs: clientPrepMs,
        probeMs: probeMs ?? this.probeMs,
        decodeMs: decodeMs,
        preprocessMs: preprocessMs,
        inferenceMs: inferenceMs,
        serverTotalMs: serverTotalMs,
        requestMs: requestMs,
        uploadBytes: uploadBytes,
        attempts: attempts,
        decision: decision ?? this.decision,
      );

  static const csvHeader = [
    'mode', 'location', 'model', 'upload_format', 'label', 'class_index', 'confidence',
    'total_ms', 'client_prep_ms', 'probe_ms', 'decode_ms', 'preprocess_ms', 'inference_ms',
    'server_total_ms', 'request_ms', 'network_ms', 'upload_bytes', 'attempts',
    'auto_choice', 'pred_device_ms', 'pred_edge_ms', 'pred_cloud_ms',
    'edge_rtt_ms', 'edge_mbps', 'cloud_rtt_ms', 'cloud_mbps',
  ];

  List<Object?> toCsvRow() {
    String f(double? v) => v == null ? '' : v.toStringAsFixed(2);
    final d = decision;
    return [
      mode.name, location.name, model.name, uploadFormat.name, label, classIndex,
      confidence.toStringAsFixed(4),
      f(totalMs), f(clientPrepMs), f(probeMs), f(decodeMs), f(preprocessMs), f(inferenceMs),
      f(serverTotalMs), f(requestMs), f(networkMs), uploadBytes, attempts,
      d?.choice.name ?? '', f(d?.predictedMs[Location.device]),
      f(d?.predictedMs[Location.edge]), f(d?.predictedMs[Location.cloud]),
      f(d?.edge?.rttMs), f(d?.edge?.uplinkMbps), f(d?.cloud?.rttMs), f(d?.cloud?.uplinkMbps),
    ];
  }
}
