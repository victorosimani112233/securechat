import '../core/signal_message.dart';
import '../services/crypto_service.dart';

Future<void> checkGroupRecipients(
  CryptoService crypto,
  String groupId,
  String senderId,
  Iterable<String> recipients,
) async {
  if (crypto is GroupRecipientGuard) {
    await (crypto as GroupRecipientGuard).checkGroupRecipients(
      groupId,
      senderId,
      recipients,
    );
  }
}

/// Text and attachments must distribute the same current SenderKey before
/// encrypting group payloads, including the first message after a key reset.
Future<void> distributeGroupSenderKey({
  required CryptoService crypto,
  required String senderId,
  required String groupId,
  required Iterable<String> members,
  required DateTime timestamp,
  required Future<bool> Function(EncryptedSignalMessage signal) send,
}) async {
  // Somut sinif yerine YETENEK sorulur. Somut sinifa bakmak, ikinci bir
  // uygulama geldiginde bu fonksiyonun sessizce hicbir sey yapmadan
  // donmesine yol aciyordu: grup anahtari hic dagitilmaz, hata gorunmez.
  if (crypto is! GroupCryptoService) return;
  final distribution = await crypto.createSenderKeyDistribution(
    groupId: groupId,
    senderId: senderId,
  );
  // Check AFTER obtaining the distribution. A preceding network await can
  // span a removal and the resulting change of the outbound session.
  final recipients = members.toSet()..remove(senderId);
  await checkGroupRecipients(crypto, groupId, senderId, recipients);
  for (final member in recipients) {
    final encrypted = await crypto.encryptDirect(
      recipientId: member,
      plaintext: distribution,
    );
    await checkGroupRecipients(crypto, groupId, senderId, [member]);
    if (!await send(
      EncryptedSignalMessage(
        senderId: senderId,
        recipientId: member,
        timestamp: timestamp,
        envelope: encrypted,
        suppressPush: true,
      ),
    ))
      throw StateError('Group key distribution failed');
  }
}
