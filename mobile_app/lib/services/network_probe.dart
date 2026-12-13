import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'remote_classifier.dart';

/// Measured network condition towards one server.
class NetworkEstimate {
  final double rttMs;
  final double uplinkMbps;
  final double probeMs; // how long the probe itself took
  final DateTime at;
  const NetworkEstimate(this.rttMs, this.uplinkMbps, this.probeMs, this.at);

  bool isFresh(Duration maxAge) => DateTime.now().difference(at) < maxAge;
}

/// Active probing used by Auto mode:
///  RTT    = median of [pings] small GET /ping requests (first one discarded: connection setup)
///  uplink = blob bits / (upload time - RTT - server time)
class NetworkProbe {
  Future<NetworkEstimate> probe(String baseUrl,
      {int pings = 5, int blobBytes = 128 * 1024}) async {
    final total = Stopwatch()..start();
    final opts = Options(receiveTimeout: const Duration(seconds: 10));

    await dio.get('$baseUrl/ping', options: opts); // warm-up: opens the connection
    final rtts = <double>[];
    for (var i = 0; i < pings; i++) {
      final sw = Stopwatch()..start();
      await dio.get('$baseUrl/ping', options: opts);
      rtts.add(sw.elapsedMicroseconds / 1000);
    }
    rtts.sort();
    final rtt = rtts[rtts.length ~/ 2];

    final blob = Uint8List(blobBytes);
    final rnd = Random(42);
    for (var i = 0; i < blob.length; i++) {
      blob[i] = rnd.nextInt(256); // random bytes: not compressible
    }
    final sw = Stopwatch()..start();
    final r = await dio.post<Map<String, dynamic>>(
      '$baseUrl/bandwidth',
      data: Stream.fromIterable([blob]),
      options: Options(headers: {
        Headers.contentLengthHeader: blob.length,
        Headers.contentTypeHeader: 'application/octet-stream',
      }),
    );
    final elapsed = sw.elapsedMicroseconds / 1000;
    final serverMs = (r.data?['server_ms'] as num?)?.toDouble() ?? 0;
    final uploadMs = max(elapsed - rtt - serverMs, 1.0);
    final mbps = blob.length * 8 / (uploadMs / 1000) / 1e6;

    return NetworkEstimate(rtt, mbps, total.elapsedMicroseconds / 1000, DateTime.now());
  }
}
