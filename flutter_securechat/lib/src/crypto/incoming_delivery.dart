import 'dart:convert';

import 'package:crypto/crypto.dart' as hashes;
import 'package:cryptography/cryptography.dart';
import 'package:cryptography/dart.dart';

import '../storage/secure_chat_database.dart';
import '../services/crypto_service.dart';
import 'plaintext_padding.dart';

/// Production ratchets can resume the exact frame after an interrupted delivery.
abstract interface class ResumableMessageCrypto implements CryptoService {
  @override
  Future<String> decryptDirect({
    required String senderId,
    required String envelope,
    IncomingDelivery? delivery,
  });
  @override
  Future<String> decryptGroup({
    required String senderId,
    required String groupId,
    required String envelope,
    IncomingDelivery? delivery,
  });
}

/// Short-lived intermediate results for a reliable delivery. The database stores
/// only sealed bytes. Opening them also requires the original encrypted frame.
class IncomingDelivery {
  IncomingDelivery({
    required this.token,
    required this.retain,
    this.lifetime = retention,
    required String sender,
    required String recipient,
    required String envelope,
  }) : _frame = hashes.sha256
           .convert(
             utf8.encode(
               jsonEncode([
                 'elcim/inbox/v1',
                 token,
                 sender,
                 recipient,
                 envelope,
               ]),
             ),
           )
           .bytes;

  final String token;
  final Duration lifetime;
  final bool Function(String body) retain;
  final List<int> _frame;
  static const prefix = 'incoming-stage:';
  static const retention = Duration(days: 30);
  static final _cipher = DartAesGcm.with256bits();
  String get _id => base64UrlEncode(hashes.sha256.convert(_frame).bytes);
  String _key(bool group) => '$prefix$_id:${group ? "group" : "direct"}';

  List<int> resume(
    ProtocolWrite tx,
    List<int> localKey,
    bool group,
    List<int> Function() decrypt,
  ) {
    if (tx.getState('processed-delivery:$token') != null) {
      throw const DeliveryAlreadyProcessed();
    }
    final key = _key(group);
    final wrapping = SecretKeyData(
      hashes.Hmac(hashes.sha256, localKey).convert(_frame).bytes,
    );
    final aad = utf8.encode(key);
    final saved = tx.getState(key);
    if (saved != null) {
      final record = jsonDecode(saved) as Map;
      if ((record['expiresAt'] as int) <=
          DateTime.now().millisecondsSinceEpoch) {
        throw const FormatException('Cached delivery expired');
      }
      final box = SecretBox.fromConcatenation(
        base64Decode(record['box'] as String),
        nonceLength: _cipher.nonceLength,
        macLength: _cipher.macAlgorithm.macLength,
      );
      return _cipher.decryptSync(box, secretKeyData: wrapping, aad: aad);
    }
    final bytes = decrypt();
    if (!retain(unpadPlaintext(utf8.decode(bytes)))) return bytes;
    final box = _cipher.encryptSync(
      bytes,
      secretKeyData: wrapping,
      nonce: _cipher.newNonce(),
      aad: aad,
    );
    tx.setState(
      key,
      jsonEncode({
        'box': base64Encode(box.concatenation()),
        'expiresAt': DateTime.now().add(lifetime).millisecondsSinceEpoch,
      }),
    );
    return bytes;
  }

  void clear(ProtocolWrite tx) {
    tx.removeState(_key(false));
    tx.removeState(_key(true));
  }
}

class DeliveryAlreadyProcessed implements Exception {
  const DeliveryAlreadyProcessed();
}

class MissingInboundGroupSession extends StateError {
  MissingInboundGroupSession() : super('grup oturumu bilinmiyor');
}
