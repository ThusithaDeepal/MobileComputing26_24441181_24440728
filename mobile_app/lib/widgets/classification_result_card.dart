import 'package:flutter/material.dart';

import '../models/result.dart';
import '../models/types.dart';

class ClassificationResultCard extends StatelessWidget {
  final ClassificationResult result;
  const ClassificationResultCard({super.key, required this.result});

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
