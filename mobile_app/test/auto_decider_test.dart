import 'package:flutter_test/flutter_test.dart';
import 'package:offload_classifier/models/types.dart';
import 'package:offload_classifier/services/auto_decider.dart';
import 'package:offload_classifier/services/network_probe.dart';

/// Checks the Lecture 10 time model used by Auto mode.
void main() {
  NetworkEstimate net(double rttMs, double mbps) =>
      NetworkEstimate(rttMs, mbps, 0, DateTime.now());

  test('fast edge network -> offload to edge', () {
    final d = AutoDecider()
      ..observeLocal(ModelType.float, 300)
      ..observeServer(Location.edge, ModelType.float, 20);
    // 60 KB at 50 Mbps = 9.8 ms upload + 20 ms server + 5 ms RTT = ~35 ms < 300 ms
    final r = d.decide(uploadBytes: 60000, model: ModelType.float, edge: net(5, 50));
    expect(r.choice, Location.edge);
    expect(r.predictedMs[Location.edge], closeTo(34.6, 0.5));
  });

  test('slow network -> stay on device', () {
    final d = AutoDecider()
      ..observeLocal(ModelType.float, 300)
      ..observeServer(Location.cloud, ModelType.float, 20);
    // 2 MB at 0.4 Mbps = 40 s upload -> local is faster
    final r = d.decide(uploadBytes: 2000000, model: ModelType.float, cloud: net(300, 0.4));
    expect(r.choice, Location.device);
  });

  test('no reachable server -> device', () {
    final r = AutoDecider().decide(uploadBytes: 1000, model: ModelType.quant);
    expect(r.choice, Location.device);
  });
}
