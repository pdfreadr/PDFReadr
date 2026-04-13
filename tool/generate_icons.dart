import 'dart:io';
import 'package:image/image.dart' as img;

void main() {
  final inputFile = File('assets/icon/app_icon.png');
  final bytes = inputFile.readAsBytesSync();
  final original = img.decodeImage(bytes);

  if (original == null) {
    throw Exception('Could not decode master image.');
  }

  final sizes = [16, 24, 32, 48, 64, 128, 256, 512, 1024];

  for (final size in sizes) {
    final resized = img.copyResize(
      original,
      width: size,
      height: size,
      interpolation: img.Interpolation.cubic,
    );

    final outPath = 'assets/icon/generated/icon_${size}x$size.png';
    File(outPath)
      ..createSync(recursive: true)
      ..writeAsBytesSync(img.encodePng(resized));

    print('Wrote $outPath');
  }
}