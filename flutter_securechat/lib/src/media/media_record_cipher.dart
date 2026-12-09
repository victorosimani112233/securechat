import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:ffi/ffi.dart';

typedef _NativeRecord = Int32 Function(Pointer<Uint8>, Size, Uint8);
typedef _Record = int Function(Pointer<Uint8>, int, int);

/// Optional accelerated ChaCha20-Poly1305 for the existing SCMEDIA1 format.
/// Older native libraries use the portable implementation in MediaVault.
class MediaRecordCipher {
  MediaRecordCipher._(this._transform);
  final _Record _transform;
  static final instance = _load();

  static MediaRecordCipher? _load() {
    try {
      final DynamicLibrary library;
      if (Platform.isAndroid || Platform.isLinux) {
        library = DynamicLibrary.open('libsecurechat_crypto.so');
      } else if (Platform.isIOS || Platform.isMacOS) {
        library = DynamicLibrary.process();
      } else {
        return null;
      }
      return MediaRecordCipher._(
        library.lookupFunction<_NativeRecord, _Record>('sc_media_record_v1'),
      );
    } on ArgumentError {
      return null;
    }
  }

  Uint8List transform({
    required List<int> key,
    required List<int> nonce,
    required List<int> aad,
    required List<int> input,
    required bool open,
  }) {
    const prefix = 32 + 12 + 29;
    const tagSize = 16;
    final plainSize = open ? input.length - tagSize : input.length;
    if (key.length != 32 ||
        nonce.length != 12 ||
        aad.length != 29 ||
        plainSize < 0 ||
        plainSize > 16 * 1024 * 1024) {
      throw const FormatException('Invalid media record');
    }
    final size = prefix + plainSize + tagSize;
    final pointer = malloc<Uint8>(size);
    final buffer = pointer.asTypedList(size);
    try {
      buffer
        ..setAll(0, key)
        ..setAll(32, nonce)
        ..setAll(44, aad)
        ..setAll(prefix, input);
      if (_transform(pointer, size, open ? 1 : 0) != 0) {
        if (open) throw SecretBoxAuthenticationError();
        throw StateError('Could not seal media record');
      }
      return buffer.sublist(prefix, open ? prefix + plainSize : size);
    } finally {
      buffer.fillRange(0, size, 0);
      malloc.free(pointer);
    }
  }
}
