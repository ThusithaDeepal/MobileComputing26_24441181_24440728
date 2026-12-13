import 'dart:isolate';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Result of compressing an image before upload (experiment E3).
class CompressedImage {
  final Uint8List bytes;
  final double ms;
  const CompressedImage(this.bytes, this.ms);
}

/// Resize to [size]x[size] and re-encode as JPEG. Runs in a background isolate
/// so the UI thread is not blocked (W5: keep heavy work off the main thread).
Future<CompressedImage> compressForUpload(Uint8List original,
    {int size = 224, int quality = 85}) {
  return Isolate.run(() {
    final sw = Stopwatch()..start();
    final decoded = img.decodeImage(original);
    if (decoded == null) throw const FormatException('Could not decode image');
    final oriented = img.bakeOrientation(decoded);
    final resized = img.copyResize(oriented,
        width: size, height: size, interpolation: img.Interpolation.average);
    final jpg = Uint8List.fromList(img.encodeJpg(resized, quality: quality));
    return CompressedImage(jpg, sw.elapsedMicroseconds / 1000);
  });
}
