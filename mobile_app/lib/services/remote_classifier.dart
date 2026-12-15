import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../models/types.dart';

/// One shared HTTP client, so ping, bandwidth probe and classify reuse
/// the same keep-alive connection (otherwise TCP setup would distort timings).
final Dio dio = Dio(BaseOptions(
  connectTimeout: const Duration(seconds: 10),
  sendTimeout: const Duration(seconds: 90),
  receiveTimeout: const Duration(seconds: 90),
));

class RemoteInference {
  final String label;
  final int classIndex;
  final double confidence;
  final List<Top5Entry> top5;
  final double decodeMs, preprocessMs, inferenceMs, serverTotalMs;
  final double requestMs;
  final int attempts;

  RemoteInference.fromJson(Map<String, dynamic> j, this.requestMs, this.attempts)
      : label = j['label'] as String,
        classIndex = j['class_index'] as int,
        confidence = (j['confidence'] as num).toDouble(),
        top5 = [
          for (final t in j['top5'] as List)
            Top5Entry(t['label'] as String, t['index'] as int, (t['confidence'] as num).toDouble())
        ],
        decodeMs = (j['decode_ms'] as num).toDouble(),
        preprocessMs = (j['preprocess_ms'] as num).toDouble(),
        inferenceMs = (j['inference_ms'] as num).toDouble(),
        serverTotalMs = (j['server_total_ms'] as num).toDouble();
}

/// Sends an image to the edge or cloud FastAPI server.
/// Retries connection errors and 5xx with exponential backoff (W4).
class RemoteClassifier {
  Future<RemoteInference> classify(String baseUrl, Uint8List bytes, ModelType model,
      {int maxAttempts = 3}) async {
    var attempt = 0;
    while (true) {
      attempt++;
      try {
        // Build the whole multipart body before starting the clock and send it
        // as one buffer, so request_ms measures only the network + server,
        // not multipart encoding.
        // Note: after a few seconds idle the keep-alive connection is gone and
        // a new HTTPS connection costs ~1 s through the emulator (DNS + TCP +
        // TLS); back-to-back requests reuse the connection (~200 ms to cloud).
        final form = FormData.fromMap({
          'file': MultipartFile.fromBytes(bytes,
              filename: 'image.jpg', contentType: DioMediaType('image', 'jpeg')),
        });
        final boundary = form.boundary;
        final body = await form.readAsBytes();
        final sw = Stopwatch()..start();
        final r = await dio.post<Map<String, dynamic>>(
          '$baseUrl/classify',
          queryParameters: {'model': model.name},
          data: Stream.fromIterable([body]),
          options: Options(headers: {
            Headers.contentTypeHeader: 'multipart/form-data; boundary=$boundary',
            Headers.contentLengthHeader: body.length,
          }),
        );
        sw.stop();
        return RemoteInference.fromJson(r.data!, sw.elapsedMicroseconds / 1000, attempt);
      } on DioException catch (e) {
        if (attempt >= maxAttempts || !_retryable(e)) rethrow;
        await Future.delayed(Duration(milliseconds: 250 * (1 << (attempt - 1))));
      }
    }
  }

  static bool _retryable(DioException e) =>
      e.type == DioExceptionType.connectionError ||
      e.type == DioExceptionType.connectionTimeout ||
      (e.response?.statusCode ?? 0) >= 500;

  Future<Map<String, dynamic>> health(String baseUrl) async {
    final r = await dio.get<Map<String, dynamic>>('$baseUrl/health',
        options: Options(receiveTimeout: const Duration(seconds: 5)));
    return r.data!;
  }
}
