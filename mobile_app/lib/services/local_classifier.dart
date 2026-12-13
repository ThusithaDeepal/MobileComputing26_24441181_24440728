import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:tflite_flutter/tflite_flutter.dart';

import '../models/types.dart';

/// Output of one on-device inference.
class LocalInference {
  final int classIndex;
  final double confidence;
  final List<Top5Entry> top5;
  final double decodeMs;
  final double preprocessMs;
  final double inferenceMs;
  const LocalInference(this.classIndex, this.confidence, this.top5, this.decodeMs,
      this.preprocessMs, this.inferenceMs);
}

/// Runs MobileNet with TFLite on the device.
///
/// Preprocessing matches the server (backend/app/classifier.py):
///   apply EXIF orientation -> resize to 224x224 RGB ->
///   float32: (p - 127.5) / 127.5      uint8: raw pixels
///
/// Decoding, preprocessing and inference run in a background isolate
/// that reuses the interpreter loaded on the main isolate (by address).
class LocalClassifier {
  final Map<ModelType, Interpreter> _interpreters = {};
  final Map<ModelType, int> modelSizeBytes = {};
  late final List<String> labels;
  final int threads;

  LocalClassifier({this.threads = 4});

  Future<void> load() async {
    final raw = await rootBundle.loadString('assets/models/labels.txt');
    labels = raw
        .split('\n')
        .where((l) => l.trim().isNotEmpty)
        .map((l) => l.contains(':') ? l.substring(l.indexOf(':') + 1).trim() : l.trim())
        .toList();

    for (final m in ModelType.values) {
      final data = await rootBundle.load('assets/models/${m.fileName}');
      modelSizeBytes[m] = data.lengthInBytes;
      final options = InterpreterOptions()..threads = threads;
      _interpreters[m] = Interpreter.fromBuffer(data.buffer.asUint8List(), options: options);
    }
  }

  Future<LocalInference> classify(Uint8List imageBytes, ModelType model) async {
    final interp = _interpreters[model]!;
    final inT = interp.getInputTensor(0);
    final outT = interp.getOutputTensor(0);
    final job = _Job(
      address: interp.address,
      bytes: imageBytes,
      height: inT.shape[1],
      width: inT.shape[2],
      quantInput: inT.type == TensorType.uint8,
      quantOutput: outT.type == TensorType.uint8,
      numClasses: outT.shape.last,
      outScale: outT.params.scale,
      outZeroPoint: outT.params.zeroPoint,
    );
    final r = await Isolate.run(() => _runJob(job));

    final top5 = [
      for (final i in r.top5) Top5Entry(i < labels.length ? labels[i] : '#$i', i, r.scores[i])
    ];
    return LocalInference(r.top5.first, r.scores[r.top5.first], top5, r.decodeMs,
        r.preprocessMs, r.inferenceMs);
  }

  void dispose() {
    for (final i in _interpreters.values) {
      i.close();
    }
  }
}

class _Job {
  final int address;
  final Uint8List bytes;
  final int height, width, numClasses, outZeroPoint;
  final bool quantInput, quantOutput;
  final double outScale;
  const _Job({
    required this.address,
    required this.bytes,
    required this.height,
    required this.width,
    required this.quantInput,
    required this.quantOutput,
    required this.numClasses,
    required this.outScale,
    required this.outZeroPoint,
  });
}

class _JobResult {
  final List<double> scores;
  final List<int> top5;
  final double decodeMs, preprocessMs, inferenceMs;
  const _JobResult(this.scores, this.top5, this.decodeMs, this.preprocessMs, this.inferenceMs);
}

/// Runs inside a background isolate.
_JobResult _runJob(_Job job) {
  final sw = Stopwatch()..start();

  // 1. Decode
  final decoded = img.decodeImage(job.bytes);
  if (decoded == null) throw const FormatException('Could not decode image');
  final image = img.bakeOrientation(decoded);
  final decodeMs = sw.elapsedMicroseconds / 1000;
  sw.reset();

  // 2. Resize + convert to tensor
  final resized = img.copyResize(image,
      width: job.width,
      height: job.height,
      interpolation:
          image.width > job.width ? img.Interpolation.average : img.Interpolation.linear);
  final n = job.width * job.height * 3;
  final Object input;
  if (job.quantInput) {
    final buf = Uint8List(n);
    var k = 0;
    for (final p in resized) {
      buf[k++] = p.r.toInt();
      buf[k++] = p.g.toInt();
      buf[k++] = p.b.toInt();
    }
    input = buf;
  } else {
    final buf = Float32List(n);
    var k = 0;
    for (final p in resized) {
      buf[k++] = (p.r - 127.5) / 127.5;
      buf[k++] = (p.g - 127.5) / 127.5;
      buf[k++] = (p.b - 127.5) / 127.5;
    }
    input = buf.buffer.asUint8List();
  }
  final preprocessMs = sw.elapsedMicroseconds / 1000;
  sw.reset();

  // 3. Inference
  final interp = Interpreter.fromAddress(job.address, allocated: true);
  final List<double> scores;
  if (job.quantOutput) {
    final out = [List<int>.filled(job.numClasses, 0)];
    interp.run(input, out);
    scores = [for (final v in out[0]) (v - job.outZeroPoint) * job.outScale];
  } else {
    final out = [List<double>.filled(job.numClasses, 0)];
    interp.run(input, out);
    scores = out[0];
  }
  final inferenceMs = sw.elapsedMicroseconds / 1000;

  final idx = List<int>.generate(scores.length, (i) => i)
    ..sort((a, b) => scores[b].compareTo(scores[a]));
  return _JobResult(scores, idx.take(5).toList(), decodeMs, preprocessMs, inferenceMs);
}
