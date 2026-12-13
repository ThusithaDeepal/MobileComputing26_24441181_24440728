/// Where the user wants inference to run. [auto] lets the app decide.
enum ExecMode {
  device('On-device'),
  edge('Edge'),
  cloud('Cloud'),
  auto('Auto');

  const ExecMode(this.label);
  final String label;
}

/// Where inference actually ran.
enum Location { device, edge, cloud }

/// MobileNet V1 variant. Same .tflite files on device and server.
enum ModelType {
  float('float32', 'mobilenet_float.tflite'),
  quant('uint8 quant', 'mobilenet_quant.tflite');

  const ModelType(this.label, this.fileName);
  final String label;
  final String fileName;
}

/// What is uploaded when offloading.
enum UploadFormat {
  original('Original'),
  compressed('224px JPEG');

  const UploadFormat(this.label);
  final String label;
}

class Top5Entry {
  final String label;
  final int index;
  final double confidence;
  const Top5Entry(this.label, this.index, this.confidence);
}
