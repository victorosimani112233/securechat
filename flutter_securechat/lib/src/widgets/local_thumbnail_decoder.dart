import 'dart:math' as math;
import 'dart:ui' as ui;

/// İlk kareyi en-boy oranını koruyarak çözer. Çağıran, tamponu ve aldığı
/// görüntüyü serbest bırakır. Görüntü Flutter'ın ortak önbelleğine eklenmez.
Future<ui.Image> decodeLocalThumbnail(
  ui.ImmutableBuffer buffer, {
  required int maxDimension,
}) async {
  final descriptor = await ui.ImageDescriptor.encoded(buffer);
  try {
    final scale = math.min(
      1.0,
      maxDimension / math.max(descriptor.width, descriptor.height),
    );
    final codec = await descriptor.instantiateCodec(
      targetWidth: math.max(1, (descriptor.width * scale).round()),
      targetHeight: math.max(1, (descriptor.height * scale).round()),
    );
    try {
      return (await codec.getNextFrame()).image;
    } finally {
      codec.dispose();
    }
  } finally {
    descriptor.dispose();
  }
}
