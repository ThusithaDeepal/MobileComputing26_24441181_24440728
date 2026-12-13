import 'package:flutter/material.dart';

import '../models/types.dart';
import '../services/classification_engine.dart';

/// Bottom sheet to set edge/cloud URLs, check health and probe the network.
Future<void> showSettingsSheet(BuildContext context, ClassificationEngine engine) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    builder: (_) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: _SettingsSheet(engine: engine),
    ),
  );
}

class _SettingsSheet extends StatefulWidget {
  final ClassificationEngine engine;
  const _SettingsSheet({required this.engine});

  @override
  State<_SettingsSheet> createState() => _SettingsSheetState();
}

class _SettingsSheetState extends State<_SettingsSheet> {
  late final _edge = TextEditingController(text: widget.engine.edgeUrl);
  late final _cloud = TextEditingController(text: widget.engine.cloudUrl);
  final Map<Location, String> _status = {};

  void _save() {
    String clean(String s) => s.trim().replaceAll(RegExp(r'/+$'), '');
    widget.engine.edgeUrl = clean(_edge.text);
    widget.engine.cloudUrl = clean(_cloud.text);
    widget.engine.edgeNet = null;
    widget.engine.cloudNet = null;
  }

  Future<void> _test(Location l) async {
    _save();
    setState(() => _status[l] = 'testing...');
    try {
      final h = await widget.engine.remote.health(widget.engine.urlFor(l));
      final n = await widget.engine.probeNow(l);
      setState(() => _status[l] = 'OK (${h['role']})  ·  RTT ${n!.rttMs.toStringAsFixed(0)} ms'
          '  ·  up ${n.uplinkMbps.toStringAsFixed(1)} Mbps');
    } catch (e) {
      setState(() => _status[l] = 'Failed: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget field(Location l, TextEditingController c, String hint) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Expanded(
                child: TextField(
                  controller: c,
                  decoration: InputDecoration(
                      labelText: '${l.name[0].toUpperCase()}${l.name.substring(1)} server URL',
                      hintText: hint),
                  keyboardType: TextInputType.url,
                  onSubmitted: (_) => _save(),
                ),
              ),
              TextButton(onPressed: () => _test(l), child: const Text('Test')),
            ]),
            if (_status[l] != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(_status[l]!, style: Theme.of(context).textTheme.bodySmall),
              ),
            const SizedBox(height: 12),
          ],
        );

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Servers', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            field(Location.edge, _edge, 'http://10.0.2.2:8000'),
            field(Location.cloud, _cloud, 'https://your-app.onrender.com'),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton(
                onPressed: () {
                  _save();
                  Navigator.pop(context);
                },
                child: const Text('Save'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
