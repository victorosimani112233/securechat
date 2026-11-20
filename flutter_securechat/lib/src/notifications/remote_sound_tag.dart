import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

/// Only private, randomly generated group IDs can be used as matching secrets.
/// Direct messages carry random padding of the same size. A new delivery ID
/// makes the tag unlinkable across messages and recipients.
String remoteSoundTag(
  String deliveryId, {
  String? group,
  bool mention = false,
}) {
  final bytes = base64Url.decode(base64Url.normalize(deliveryId));
  final random = Random.secure();
  final tag =
      group != null && RegExp(r'^group-[A-Za-z0-9_-]{32}$').hasMatch(group)
      ? Hmac(
          sha256,
          sha256.convert(utf8.encode(group)).bytes,
        ).convert([mention ? 1 : 0, ...bytes]).bytes
      : List<int>.generate(32, (_) => random.nextInt(256));
  return base64UrlEncode(tag).replaceAll('=', '');
}
