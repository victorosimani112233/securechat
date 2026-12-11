part of 'file_transfer_manager.dart';

/// Bir aktarımın sıra dışı veya yeniden başlatma sonrası gelen parçalarını diskte birleştirir.
class _IncomingChunkFiles {
  _IncomingChunkFiles(this._root, String transferId, this._vault)
    : directory = Directory('${_root.path}/incoming_parts/$transferId');

  final Directory _root;
  final Directory directory;
  final MediaVault? _vault;

  File _part(int index) => File('${directory.path}/$index.part');

  Future<_TransferMetadata?> mergeMetadata(
    FileTransferSignal signal,
    LocalAeadCryptoService cipher,
  ) async {
    await directory.create(recursive: true);
    final file = File('${directory.path}/metadata.secure');
    final incoming = _TransferMetadata.fromSignal(signal);
    var merged = incoming;
    if (await file.exists()) {
      final plaintext = await cipher.decryptStorageJson(
        await file.readAsString(),
      );
      final previous = _TransferMetadata.fromJson(
        jsonDecode(plaintext) as Map<String, Object?>,
      );
      if (!previous.matches(incoming)) return null;
      merged = previous.mergeSignal(signal);
    }
    await file.writeAsString(
      await cipher.encryptStorageJson(jsonEncode(merged.toJson())),
      flush: true,
    );
    return merged;
  }

  Future<void> write(int index, Uint8List bytes) async {
    final vault = _vault;
    await _part(index).writeAsBytes(
      vault == null ? bytes : await vault.sealBytes(bytes),
      flush: true,
    );
  }

  Future<(List<File>, int)> received(int totalChunks) async {
    final files = <File>[];
    var bytes = 0;
    for (var index = 0; index < totalChunks; index++) {
      final file = _part(index);
      if (!await file.exists()) continue;
      files.add(file);
      final length = await file.length();
      bytes += _vault == null ? length : MediaVault.plaintextLength(length);
    }
    return (files, bytes);
  }

  Future<File> assemble(List<File> orderedParts, String fileName) async {
    final received = Directory('${_root.path}/received_files');
    await received.create(recursive: true);
    final output = File(
      '${received.path}/${DateTime.now().millisecondsSinceEpoch}_$fileName',
    );
    final vault = _vault;
    if (vault != null) {
      await vault.sealSealedParts(orderedParts, output);
    } else {
      final sink = output.openWrite(mode: FileMode.writeOnly);
      try {
        for (final part in orderedParts) {
          await sink.addStream(part.openRead());
        }
      } finally {
        await sink.close();
      }
    }
    return output;
  }
}
