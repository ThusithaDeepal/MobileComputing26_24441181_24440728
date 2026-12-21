import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

typedef SelectedImage = ({Uint8List bytes, String name});

/// Keep the original bytes so upload compression remains a separate choice.
class ImageService {
  final _picker = ImagePicker();

  Future<SelectedImage> loadSample() async {
    final data = await rootBundle.load('assets/samples/sample.jpg');
    return (bytes: Uint8List.sublistView(data), name: 'sample.jpg');
  }

  Future<SelectedImage?> fromGallery() => _pick(ImageSource.gallery);

  Future<SelectedImage?> fromCamera() => _pick(ImageSource.camera);

  Future<SelectedImage?> _pick(ImageSource source) async {
    final file = await _picker.pickImage(source: source);
    if (file == null) return null;
    return (bytes: await file.readAsBytes(), name: file.name);
  }
}
