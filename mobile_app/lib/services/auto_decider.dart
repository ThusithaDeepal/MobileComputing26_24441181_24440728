import '../models/types.dart';
import 'network_probe.dart';

/// Result of an Auto-mode decision, kept for experiment E5.
class AutoDecision {
  final Location choice;
  final Map<Location, double> predictedMs;
  final NetworkEstimate? edge;
  final NetworkEstimate? cloud;
  const AutoDecision(this.choice, this.predictedMs, this.edge, this.cloud);

  String get explanation {
    String f(Location l) =>
        predictedMs[l] == null ? 'n/a' : '${predictedMs[l]!.toStringAsFixed(0)} ms';
    return 'device ${f(Location.device)} | edge ${f(Location.edge)} | cloud ${f(Location.cloud)}';
  }
}

/// Lecture 10 time model for offloading:
///
///   T_local   = observed on-device time (decode + preprocess + inference)
///   T_offload = T_upload + T_server + RTT,   T_upload = image_bits / uplink_bandwidth
///
///   offload  iff  T_offload < T_local; among servers pick the smallest T_offload.
///
/// T_local and T_server are learned from previous runs (exponential moving
/// average), starting from rough defaults until real measurements exist.
class AutoDecider {
  static const _alpha = 0.3; // EWMA weight of the newest observation
  final Map<ModelType, double> _local = {ModelType.float: 200, ModelType.quant: 100};
  final Map<String, double> _server = {};

  double localEstimate(ModelType m) => _local[m]!;
  double serverEstimate(Location l, ModelType m) => _server['${l.name}|${m.name}'] ?? 30;

  void observeLocal(ModelType m, double ms) => _local[m] = _ewma(_local[m], ms);

  void observeServer(Location l, ModelType m, double ms) {
    final k = '${l.name}|${m.name}';
    _server[k] = _ewma(_server[k], ms);
  }

  static double _ewma(double? old, double x) => old == null ? x : _alpha * x + (1 - _alpha) * old;

  AutoDecision decide({
    required int uploadBytes,
    required ModelType model,
    NetworkEstimate? edge,
    NetworkEstimate? cloud,
  }) {
    final pred = <Location, double>{Location.device: localEstimate(model)};

    double offload(Location l, NetworkEstimate n) {
      final tUpload = uploadBytes * 8 / (n.uplinkMbps * 1e6) * 1000;
      return tUpload + serverEstimate(l, model) + n.rttMs;
    }

    if (edge != null) pred[Location.edge] = offload(Location.edge, edge);
    if (cloud != null) pred[Location.cloud] = offload(Location.cloud, cloud);

    final choice = pred.entries.reduce((a, b) => b.value < a.value ? b : a).key;
    return AutoDecision(choice, pred, edge, cloud);
  }
}
