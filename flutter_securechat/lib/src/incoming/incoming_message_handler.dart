import 'dart:async';
import 'dart:convert';

import 'package:cryptography/cryptography.dart';

import '../chat/conversation_preview.dart';
import '../crypto/incoming_delivery.dart';
import '../chat/disappearing_timer_notice.dart';
import '../chat/message_interaction_service.dart';
import '../chat/poll_service.dart';
import '../chat/private_chat_control.dart';
import '../contacts/contact_service.dart';
import '../contacts/phone_number_sharing_service.dart';
import '../contacts/profile_name_sharing_service.dart';
import '../core/peer_display_name.dart';
import '../core/signal_message.dart';
import '../groups/group_removals.dart';
import '../groups/private_group_control.dart';
import '../media/attachment_transport.dart';
import '../media/peer_capabilities.dart';
import '../groups/private_group_route.dart';
import '../l10n/service_strings.dart';
import '../media/call_media_key.dart';
import '../media/call_models.dart';
import '../safety/block_list.dart';
import '../services/async_operation_tracker.dart';
import '../services/crypto_service.dart';
import '../services/session_store.dart';
import '../services/signaling_service.dart';
import '../storage/secure_chat_database.dart';
import '../storage/storage_entities.dart';
import 'message_envelope_parser.dart';

class IncomingMessageEvent {
  const IncomingMessageEvent({
    required this.messageId,
    required this.conversationId,
    required this.title,
    required this.preview,
    required this.timestamp,
    required this.isMuted,
    required this.isMention,
    this.isGroupInvitation = false,
    this.customSound,
    this.expiresAt,
  });

  final String messageId;
  final String conversationId;
  final String title;
  final String preview;
  final DateTime timestamp;
  final bool isMuted;
  final bool isMention;
  final bool isGroupInvitation;

  /// Sohbete ozel bildirim sesinin adi; yoksa null ve uygulama genelindeki
  /// ses kullanilir.
  final String? customSound;
  final int? expiresAt;
  bool get expired =>
      expiresAt != null && expiresAt! <= DateTime.now().millisecondsSinceEpoch;
}

/// Cozulmus bir cagri medya anahtarini cagri yoneticisine ulastiran sinir.
///
/// Anahtar bir sohbet mesaji degildir; veritabanina yazilmaz.
typedef CallMediaKeyReceiver =
    Future<void> Function({required String senderId, required String payload});

/// Ek isaretcisini kaydedip mesaj kimligini doner; su an alinamiyorsa `null`
/// ([FileTransferManager.acceptBlobPointer]).
typedef BlobPointerReceiver =
    Future<String?> Function({
      required String senderId,
      required String? groupId,
      required String payload,
    });

class _EncryptedProcessingResult {
  const _EncryptedProcessingResult({
    required this.processed,
    this.messageId,
    this.deliveryReceiptRequired = false,
  });

  const _EncryptedProcessingResult.rejected()
    : processed = false,
      messageId = null,
      deliveryReceiptRequired = false;

  final bool processed;
  final String? messageId;
  final bool deliveryReceiptRequired;
}

class _ProcessedDelivery {
  const _ProcessedDelivery({
    required this.senderId,
    required this.expiresAt,
    this.messageId,
  });

  final String senderId;
  final String? messageId;
  final int expiresAt;
}

class IncomingMessageHandler {
  IncomingMessageHandler({
    required SignalingService signaling,
    required CryptoService crypto,
    required SecureChatDatabase database,
    required SessionStore session,
    ContactIdentityResolver? identityResolver,
    PhoneNumberSharingService? phoneSharing,
    ProfileNameSharingService? profileNames,
    ServiceStrings? strings,
    CallMediaKeyReceiver? applyCallMediaKey,
    this.onMissedCall,
    this.onAttachmentPrefetch,
    BlobPointerReceiver? acceptBlobPointer,
    AsyncOperationFailureHandler? onAsyncFailure,
    Future<void> Function(String conversationId)? onUndecryptableMessage,
  }) : _signaling = signaling,
       _crypto = crypto,
       _database = database,
       _session = session,
       _strings = strings ?? ServiceStrings.fixed('tr'),
       _identityResolver = identityResolver,
       _phoneSharing = phoneSharing,
       _profileNames = profileNames,
       _applyCallMediaKey = applyCallMediaKey,
       _acceptBlobPointer = acceptBlobPointer,
       _onUndecryptableMessage = onUndecryptableMessage,
       _blockList = BlockList(database.cryptoState),
       _operations = AsyncOperationTracker(onFailure: onAsyncFailure);

  final SignalingService _signaling;
  final CryptoService _crypto;
  final SecureChatDatabase _database;
  final SessionStore _session;
  final ServiceStrings _strings;
  final ContactIdentityResolver? _identityResolver;
  final PhoneNumberSharingService? _phoneSharing;
  final ProfileNameSharingService? _profileNames;
  final CallMediaKeyReceiver? _applyCallMediaKey;
  final Future<void> Function(CallLogEntity)? onMissedCall;
  final BlobPointerReceiver? _acceptBlobPointer;
  final void Function(AttachmentPrefetchSignal)? onAttachmentPrefetch;
  final Future<void> Function(String conversationId)? _onUndecryptableMessage;
  final BlockList _blockList;
  final AsyncOperationTracker _operations;
  final _typingController = StreamController<Map<String, bool>>.broadcast();
  final _messageController = StreamController<IncomingMessageEvent>.broadcast();
  final _typing = <String, bool>{};
  final _typingTimers = <String, Timer>{};
  // The server keeps unacknowledged envelopes. This bounded buffer also lets a
  // sender key or group creation unblock the current connection immediately.
  final _waitingForGroup =
      <String, ({String group, EncryptedSignalMessage signal})>{};
  int _waitingChars = 0;

  void _deferGroup(String group, EncryptedSignalMessage signal) {
    final token = signal.deliveryToken;
    if (token == null || _waitingForGroup.containsKey(token)) return;
    _waitingForGroup[token] = (group: group, signal: signal);
    _waitingChars += signal.envelope.length;
    while (_waitingForGroup.length > 64 || _waitingChars > 1024 * 1024) {
      _waitingChars -= _waitingForGroup
          .remove(_waitingForGroup.keys.first)!
          .signal
          .envelope
          .length;
    }
  }

  Future<void> _retryGroup(String group) async {
    final waiting = _waitingForGroup.entries
        .where((item) => item.value.group == group)
        .toList();
    for (final item in waiting) {
      final pending = _waitingForGroup.remove(item.key);
      if (pending != null) _waitingChars -= pending.signal.envelope.length;
    }
    for (final item in waiting) {
      await _encryptedWithTransportAck(item.value.signal);
    }
  }

  var _processedDeliveriesSincePrune = 0;
  StreamSubscription<SignalMessage>? _subscription;
  Future<void> _handleTail = Future<void>.value();
  Future<void>? _closeTask;
  bool _closed = false;

  Stream<Map<String, bool>> get typingStates async* {
    yield Map.unmodifiable(_typing);
    yield* _typingController.stream;
  }

  Stream<IncomingMessageEvent> get acceptedMessages =>
      _messageController.stream;

  void start() {
    if (_closed) throw StateError('Incoming message handler is closed');
    _operations.run(
      'incoming-message.prune-delivery-dedup',
      _pruneProcessedDeliveries(),
    );
    _subscription ??= _signaling.incoming.listen(
      (signal) {
        final operation = _handleTail.then((_) => _handle(signal));
        _handleTail = operation.then<void>((_) {}, onError: (_, _) {});
        _operations.run('incoming-message.handle', operation);
      },
      // Cozulemeyen/gecersiz cerceveler burada hata olarak gelir. onError
      // verilmezse hata islenmemis sayilip root zone'da olumcul crash raporu
      // uretiyor ve kullaniciya da hicbir iz kalmiyordu.
      onError: (Object error, StackTrace stackTrace) {
        if (_closed || _operations.isClosed) return;
        _operations.run(
          'incoming-message.signal-stream',
          Future<void>.error(error, stackTrace),
        );
      },
    );
  }

  /// Waits until every signal already delivered by the socket stream has been
  /// handled in wire order.
  ///
  /// Stream delivery itself is asynchronous, so the first event-loop turn is
  /// intentionally yielded before observing the tail. This gives tests,
  /// foreground catch-up and controlled shutdown a deterministic completion
  /// boundary without relying on timing guesses.
  Future<void> waitForIdle() async {
    if (_closed) return;
    await Future<void>.delayed(Duration.zero);
    while (true) {
      final observedTail = _handleTail;
      await observedTail;
      await Future<void>.delayed(Duration.zero);
      if (identical(observedTail, _handleTail)) return;
    }
  }

  Future<void> close() {
    final active = _closeTask;
    if (active != null) return active;
    _closed = true;
    final operation = _close();
    _closeTask = operation;
    return operation;
  }

  Future<void> _close() async {
    await _subscription?.cancel();
    _waitingForGroup.clear();
    _waitingChars = 0;
    _subscription = null;
    await _operations.close();
    for (final timer in _typingTimers.values) {
      timer.cancel();
    }
    await _typingController.close();
    await _messageController.close();
  }

  Future<void> _handle(
    SignalMessage signal, {
    bool privateChatControl = false,
  }) async {
    switch (signal) {
      case EncryptedSignalMessage():
        await _encryptedWithTransportAck(signal);
      case DeliveryReceiptSignal() when privateChatControl:
        await _receipt(signal);
      case MessageDeleteSignal()
          when privateChatControl &&
              signal is! MessageEditSignal &&
              signal is! MessageReactionSignal &&
              signal is! MessagePinSignal:
        await _delete(signal);
      case MessageEditSignal() when privateChatControl:
        await _edit(signal);
      case MessageReactionSignal() when privateChatControl:
        await _reaction(signal);
      case MessagePinSignal() when privateChatControl:
        await _pin(signal);
      case DisappearingTimerSignal() when privateChatControl:
        await _timer(signal);
      case AttachmentPrefetchSignal() when privateChatControl:
        onAttachmentPrefetch?.call(signal);
      case TypingIndicatorSignal() when privateChatControl:
        await _typingIfAllowed(signal);
      case MissedCallSignal() when privateChatControl:
        await _recordMissedCall(signal);
      case SharedPhoneSignal() when privateChatControl:
        await _phoneSharing?.accept(signal);
      case SharedProfileNameSignal() when privateChatControl:
        await _profileNames?.accept(signal);
      case ViewOnceOpenedSignal() when privateChatControl:
        await _database.messages.markOutgoingViewOnceOpened(
          signal.messageId,
          by: signal.senderId,
        );
      case AdminEncryptedLogSignal():
        await _adminEncryptedLog(signal);
      case GroupNotificationSignal():
        await _groupNotification(signal);
      case SessionResetRequestSignal() when privateChatControl:
        await _sessionResetRequest(signal);
      default:
        break;
    }
  }

  Future<void> _encryptedWithTransportAck(EncryptedSignalMessage signal) async {
    final token = signal.deliveryToken;
    if (token == null) {
      final result = await _encrypted(signal);
      if (result.processed &&
          result.deliveryReceiptRequired &&
          result.messageId != null) {
        await sendDeliveredReceipt(signal.senderId, result.messageId!);
      }
      return;
    }
    if (!_deliveryTokenPattern.hasMatch(token)) return;

    final previous = await _processedDelivery(token);
    if (previous != null) {
      if (previous.senderId != signal.senderId) return;
      final receiptSent = previous.messageId == null
          ? true
          : await sendDeliveredReceipt(signal.senderId, previous.messageId!);
      if (receiptSent) await _sendTransportAck(token);
      return;
    }

    final delivery = IncomingDelivery(
      token: token,
      sender: signal.senderId,
      recipient: signal.recipientId,
      envelope: signal.envelope,
      retain: (body) =>
          !body.startsWith('${CallMediaKey.prefix}:') &&
          !isPrivateChatControl(body) &&
          !isPrivateGroupControl(body),
    );
    final result = await _encrypted(signal, delivery: delivery);
    if (!result.processed) return;
    await _rememberProcessedDelivery(
      delivery: delivery,
      token: token,
      senderId: signal.senderId,
      messageId: result.messageId,
    );
    final receiptSent =
        !result.deliveryReceiptRequired ||
        result.messageId == null ||
        await sendDeliveredReceipt(signal.senderId, result.messageId!);
    if (receiptSent) await _sendTransportAck(token);
  }

  /// HTTP ile gelen ekin isaretcisi. Isaretci kaydedilince teslim makbuzu
  /// gider; gonderen yeniden gondermeyi birakir. Kaydedilemezse mesaj
  /// onaylanmaz ve sunucu sonraki baglantida yeniden teslim eder.
  Future<_EncryptedProcessingResult> _blobPointer(
    EncryptedSignalMessage signal,
    String payload, {
    required String? groupId,
  }) async {
    final receiver = _acceptBlobPointer;
    if (receiver == null) return const _EncryptedProcessingResult.rejected();
    final String? messageId;
    try {
      messageId = await receiver(
        senderId: signal.senderId,
        groupId: groupId,
        payload: payload,
      );
    } on FormatException {
      // Bozuk isaretci bir daha da cozulemez; islenmis sayilir.
      return const _EncryptedProcessingResult(processed: true);
    }
    if (messageId == null) return const _EncryptedProcessingResult.rejected();
    return _EncryptedProcessingResult(
      processed: true,
      messageId: messageId,
      deliveryReceiptRequired: true,
    );
  }

  Future<bool> _sendTransportAck(String token) async {
    final localUserId = _session.userId;
    if (localUserId == null) return false;
    return _signaling.send(
      DeliveryTransportAckSignal(
        senderId: localUserId,
        timestamp: DateTime.now(),
        deliveryToken: token,
      ),
    );
  }

  Future<bool> sendDeliveredReceipt(
    String recipientId,
    String messageId,
  ) async {
    final localUserId = _session.userId;
    if (localUserId == null) return false;
    return sendPrivateChatControl(
      crypto: _crypto,
      signaling: _signaling,
      control: DeliveryReceiptSignal(
        senderId: localUserId,
        recipientId: recipientId,
        timestamp: DateTime.now(),
        messageId: messageId,
        status: 'DELIVERED',
        capabilities: localPeerCapabilities,
      ),
    );
  }

  /// A transport ACK only proves receipt. Notification cleanup requires the
  /// stored delivery to point to an incoming row marked read in this chat.
  Future<bool> isReadDelivery(String conversationId, String token) async {
    if (!_deliveryTokenPattern.hasMatch(token)) return false;
    final receipt = await _processedDelivery(token);
    final id = receipt?.messageId;
    if (receipt == null || id == null) return false;
    final message = await _database.messages.getById(id);
    return message != null &&
        !message.isOutgoing &&
        message.senderId == receipt.senderId &&
        message.conversationId == conversationId &&
        message.status == StorageMessageStatus.read;
  }

  Future<_ProcessedDelivery?> _processedDelivery(String token) async {
    final key = '$_processedDeliveryPrefix$token';
    final encoded = await _database.cryptoState.get(key);
    if (encoded == null) return null;
    try {
      final json = (jsonDecode(encoded) as Map).cast<String, Object?>();
      final expiresAt = (json['expiresAt'] as num?)?.toInt() ?? 0;
      if (expiresAt <= DateTime.now().millisecondsSinceEpoch) {
        await _database.cryptoState.delete(key);
        return null;
      }
      final senderId = json['senderId'] as String?;
      if (senderId == null || senderId.isEmpty) return null;
      return _ProcessedDelivery(
        senderId: senderId,
        messageId: json['messageId'] as String?,
        expiresAt: expiresAt,
      );
    } catch (_) {
      await _database.cryptoState.delete(key);
      return null;
    }
  }

  Future<void> _rememberProcessedDelivery({
    required IncomingDelivery delivery,
    required String token,
    required String senderId,
    required String? messageId,
  }) async {
    if (await _database.cryptoState.get('$_processedDeliveryPrefix$token') ==
        null) {
      await _database.writeProtocol(
        (tx) => _completeDelivery(tx, delivery, senderId, messageId),
      );
    }
    _processedDeliveriesSincePrune++;
    if (_processedDeliveriesSincePrune >= 128) {
      _processedDeliveriesSincePrune = 0;
      await _pruneProcessedDeliveries();
    }
  }

  void _completeDelivery(
    ProtocolWrite tx,
    IncomingDelivery delivery,
    String senderId,
    String? messageId,
  ) {
    tx.setState(
      '$_processedDeliveryPrefix${delivery.token}',
      jsonEncode({
        'senderId': senderId,
        if (messageId != null) 'messageId': messageId,
        'expiresAt': DateTime.now()
            .add(_processedDeliveryRetention)
            .millisecondsSinceEpoch,
      }),
    );
    delivery.clear(tx);
  }

  Future<void> _pruneProcessedDeliveries() async {
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final entry in (await _database.cryptoState.getByPrefix(
      IncomingDelivery.prefix,
    )).entries) {
      if (((jsonDecode(entry.value) as Map)['expiresAt'] as int) <= now) {
        await _database.cryptoState.delete(entry.key);
      }
    }
    final entries = await _database.cryptoState.getByPrefix(
      _processedDeliveryPrefix,
    );
    final retained = <MapEntry<String, int>>[];
    for (final entry in entries.entries) {
      try {
        final json = (jsonDecode(entry.value) as Map).cast<String, Object?>();
        final expiresAt = (json['expiresAt'] as num?)?.toInt() ?? 0;
        if (expiresAt <= now) {
          await _database.cryptoState.delete(entry.key);
        } else {
          retained.add(MapEntry(entry.key, expiresAt));
        }
      } catch (_) {
        await _database.cryptoState.delete(entry.key);
      }
    }
    if (retained.length <= _maxProcessedDeliveries) return;
    retained.sort((a, b) => a.value.compareTo(b.value));
    for (final entry in retained.take(
      retained.length - _maxProcessedDeliveries,
    )) {
      await _database.cryptoState.delete(entry.key);
    }
  }

  static const _processedDeliveryPrefix = 'processed-delivery:';
  static const _processedDeliveryRetention =
      SecureChatDatabase.processedDeliveryRetention;
  static const _maxProcessedDeliveries = 50000;
  static final _deliveryTokenPattern = RegExp(r'^[A-Za-z0-9_-]{43}$');

  /// Cozulemeyen bir zarfin ardindan calisir.
  ///
  /// Iki is yapar: (1) hatayi sahipli async sinirina vererek teshis kaydina
  /// dusurur, (2) oturum kullanilamaz durumdaysa karsi tarafla YENI bir
  /// oturum acar ve bu oturumla sifreli `session_reset_request` gonderir.
  /// Karsi taraf PreKey mesajini cozunce yeni oturumu en yeni sayar ve
  /// cevaplarini onunla sifreler; baglanti onun bir sey yapmasina gerek
  /// kalmadan onarilir. Ikinci adim olmadan karsi taraf bizim cozemedigimiz
  /// oturumla sifrelemeye devam eder ve sohbet kalici olarak olur.
  Future<void> _recoverFromDecryptFailure(
    EncryptedSignalMessage signal,
    Object error,
    StackTrace stackTrace, {
    required String conversationId,
  }) async {
    // Kullanici mesajin dustugunu GORMELI. Aksi halde gonderen "gonderdim",
    // alan "gelmedi" der ve kimse kaybi fark etmez.
    // A live-only silent control (typing or a speculative attachment hint)
    // has no chat message to recover or display. Still diagnose and repair
    // the session below so the following durable message can be decrypted.
    final silentControl =
        signal.liveOnly &&
        signal.suppressPush &&
        signal.soundTag == null &&
        signal.deliveryToken == null &&
        signal.deliveryId == null;
    if (!silentControl) await _onUndecryptableMessage?.call(conversationId);
    if (!_closed && !_operations.isClosed) {
      _operations.run(
        'incoming-message.decrypt',
        Future<void>.error(error, stackTrace),
      );
    }
    if (error is! SignalSessionUnusableException) return;
    final peerId = error.peerId;
    final localUserId = _session.userId;
    if (localUserId == null || peerId == localUserId) return;
    // Ayni anda gelen bir yigin eski cerceve her biri icin yeni oturum
    // acip karsinin tek kullanimlik anahtarlarini tuketmesin.
    final now = DateTime.now();
    final last = _sessionResetSentAt[peerId];
    if (last != null && now.difference(last) < sessionResetInterval) return;
    _sessionResetSentAt[peerId] = now;
    // Yerel oturumlar SILINMEZ: cozulemeyen zarf bozuk ya da silinmis eski bir
    // oturuma ait olabilir ve saglam konusmayi koparirdi (QA 2026-10-13 T16).
    // Yeni oturum var olanlarin yanina eklenir.
    if (_crypto case final PeerSessionRecovery recovery) {
      // Onarimin KENDISI basarisiz olabilir: kimlik degisimi onay
      // bekliyorsa `openFreshSession` firlatir, karsi tarafin bundle'i
      // yoksa `false` doner. Ikisi de sessizce yutuluyordu; sonuc, oturum
      // onarilamazken hicbir iz birakmayan bir sohbet oldu ve teshis
      // saatlerce baska yerde arandi (2026-11-04). Firlayan hata ayrica
      // buradan cagirana kacip teslim dongusunu kesiyordu.
      Object? failure;
      StackTrace failureTrace = StackTrace.current;
      try {
        if (!await recovery.openFreshSession(peerId)) {
          failure = StateError('no fresh session for $peerId');
        }
      } catch (error, stackTrace) {
        failure = error;
        failureTrace = stackTrace;
      }
      if (failure != null) {
        if (!_closed && !_operations.isClosed) {
          _operations.run(
            'incoming-message.session-recovery',
            Future<void>.error(failure, failureTrace),
          );
        }
        return;
      }
    }
    // Duz `session_reset_request` sunucuda reddedilir (gizlilik: kontrol
    // cerceveleri yalniz CHATCTRL:v2 icinde tasinir); istek hic ulasmiyordu
    // (QA 2026-10-13 T14).
    await sendPrivateChatControl(
      crypto: _crypto,
      signaling: _signaling,
      control: SessionResetRequestSignal(
        senderId: localUserId,
        recipientId: peerId,
        timestamp: now,
        reason: 'undecryptable-envelope',
      ),
    );
  }

  /// Ayni peer icin iki oturum onarimi arasindaki en kisa sure.
  static const sessionResetInterval = Duration(minutes: 1);
  final _sessionResetSentAt = <String, DateTime>{};

  /// Karsi taraf bizden gelen bir mesaji cozemedi ve yeni bir oturumla bu
  /// istegi gonderdi. Istek o yeni oturumla geldigi icin oturum zaten en yeni
  /// olarak saklandi ve sonraki gonderimler onu kullanir; yerel oturum
  /// SILINMEZ (silmek az once kurulan saglam oturumu da atardi).
  Future<void> _sessionResetRequest(SessionResetRequestSignal signal) async {
    final localUserId = _session.userId;
    if (localUserId == null || localUserId != signal.recipientId) return;
    // Karsi taraf yerel durumunu kaybetmis olabilir; paylasilan ad yeniden
    // gonderilsin (QA 2026-10-13 T12).
    await _profileNames?.forgetSentTo(signal.senderId);
  }

  /// Karsi tarafin gonderdigi zaman damgasini makul bir pencereye kirpar.
  ///
  /// Mesaj siralamasi bu damgaya dayaniyor. Kirpilmazsa kotu niyetli bir peer
  /// cok ileri tarihli bir damga gondererek mesajini sohbet listesinin ve
  /// konusmanin tepesine KALICI olarak sabitleyebilir; ayni sekilde cok geri
  /// tarihli damga mesaji gecmise gomer.
  ///
  /// Ileri yonde kucuk bir tolerans birakilir cunku iki cihazin saati birkac
  /// dakika kayabilir. Geri yonde kirpma yapilmaz: eski bir mesajin gecikmeli
  /// teslimi mesrudur.
  static const peerClockTolerance = Duration(minutes: 5);

  int _boundedTimestamp(DateTime peerTimestamp) {
    final now = DateTime.now();
    final ceiling = now.add(peerClockTolerance);
    return peerTimestamp.isAfter(ceiling)
        ? now.millisecondsSinceEpoch
        : peerTimestamp.millisecondsSinceEpoch;
  }

  Future<_EncryptedProcessingResult> _encrypted(
    EncryptedSignalMessage signal, {
    IncomingDelivery? delivery,
  }) async {
    String plaintext;
    final crypto = _crypto;
    Future<String> decryptGroup(String group, String envelope) =>
        crypto is ResumableMessageCrypto
        ? crypto.decryptGroup(
            senderId: signal.senderId,
            groupId: group,
            envelope: envelope,
            delivery: delivery,
          )
        : crypto.decryptGroup(
            senderId: signal.senderId,
            groupId: group,
            envelope: envelope,
          );
    String conversationId = signal.senderId;
    var isGroup = false;
    try {
      if (signal.envelope.startsWith('GROUPMETA:v1:') ||
          signal.envelope.startsWith('GROUPSK:v1:') ||
          signal.envelope.startsWith('GROUPSK:v2:')) {
        final groupId = await _localGroupId(signal.envelope);
        if (groupId == null) return const _EncryptedProcessingResult.rejected();
        conversationId = groupId;
        isGroup = true;
        plaintext = await decryptGroup(groupId, signal.envelope);
      } else {
        final peer = directDecryptionPeer(
          envelope: signal.envelope,
          authenticatedSenderId: signal.senderId,
          localRecipientId: signal.recipientId,
        );
        plaintext = crypto is ResumableMessageCrypto
            ? await crypto.decryptDirect(
                senderId: peer,
                envelope: signal.envelope,
                delivery: delivery,
              )
            : await crypto.decryptDirect(
                senderId: peer,
                envelope: signal.envelope,
              );
        if (isPrivateGroupRoute(plaintext)) {
          final route = await decodePrivateGroupRoute(plaintext);
          final group = await _database.conversations.getById(route.groupId);
          final members = _csv(group?.groupMembers);
          if (group == null) {
            _deferGroup(route.groupId, signal);
            return const _EncryptedProcessingResult.rejected();
          }
          if (!group.isGroup ||
              !members.contains(signal.senderId) ||
              !members.contains(_session.userId)) {
            return const _EncryptedProcessingResult.rejected();
          }
          conversationId = route.groupId;
          isGroup = true;
          plaintext = await decryptGroup(route.groupId, route.groupEnvelope);
        }
      }
    } on MissingInboundGroupSession catch (error, stackTrace) {
      if (delivery != null) {
        _deferGroup(conversationId, signal);
      } else {
        await _recoverFromDecryptFailure(
          signal,
          error,
          stackTrace,
          conversationId: conversationId,
        );
      }
      return const _EncryptedProcessingResult.rejected();
    } on DeliveryAlreadyProcessed {
      return const _EncryptedProcessingResult.rejected();
    } catch (error, stackTrace) {
      // Onceden burada sessiz `return` vardi: cozulemeyen her mesaj hicbir iz
      // birakmadan dusuyordu (ne log, ne teshis kaydi, ne kullanici uyarisi).
      // Artik hata teshis sinirina gidiyor ve oturum bozuksa kurtarma
      // baslatiliyor.
      await _recoverFromDecryptFailure(
        signal,
        error,
        stackTrace,
        conversationId: conversationId,
      );
      // Hicbir oturumla cozulemeyen zarf bir daha da cozulemez: islenmis
      // sayilir ve sunucuya onaylanir. Onaylanmazsa her yeniden baglantida
      // tekrar teslim ediliyor, her seferinde yeni bir "cozulemedi" ve oturum
      // sifirlama tetikliyordu (QA 2026-10-13 T16). Kimlik degisikligi gibi
      // onaydan sonra cozulebilecek hatalar onaylanmaz.
      if (error is SignalSessionUnusableException) {
        return const _EncryptedProcessingResult(processed: true);
      }
      return const _EncryptedProcessingResult.rejected();
    }
    // Cagri medya anahtari mesaj degildir: sohbete yazilmaz, dogrudan cagri
    // yoneticisine gider. Yalniz bize gonderilmis ve authenticated bir
    // zarftan cikmis olabilir.
    if (plaintext.startsWith('${CallMediaKey.prefix}:')) {
      final localUserId = _session.userId;
      if (localUserId == null || localUserId != signal.recipientId) {
        return const _EncryptedProcessingResult.rejected();
      }
      final receiver = _applyCallMediaKey;
      if (receiver == null) return const _EncryptedProcessingResult.rejected();
      await receiver(senderId: signal.senderId, payload: plaintext);
      return const _EncryptedProcessingResult(processed: true);
    }
    if (isPrivateGroupControl(plaintext)) {
      final localUserId = _session.userId;
      if (localUserId == null || localUserId != signal.recipientId) {
        return const _EncryptedProcessingResult.rejected();
      }
      try {
        final control = await decodePrivateGroupControl(
          plaintext: plaintext,
          authenticatedSenderId: signal.senderId,
          localRecipientId: localUserId,
        );
        if (control.action == privateGroupCallPreparationAction) {
          await _preparePrivateGroupCall(control);
          return const _EncryptedProcessingResult(processed: true);
        }
        await _groupNotification(
          control,
          announceInvitation: control.isInvitation,
        );
        await _retryGroup(control.groupId);
      } catch (_) {
        // Malformed, mis-bound or unauthenticated control data is fail-closed.
        return const _EncryptedProcessingResult.rejected();
      }
      return const _EncryptedProcessingResult(processed: true);
    }
    // Engellenen kisi: oturum, sender key ve grup kontrolu yukarida islendi
    // ki engel kalkinca sohbet kirik kalmasin. Gorunur icerik, tepki,
    // duzenleme, yaziyor ve okundu bilgisi burada atilir. Teslim makbuzu
    // gonderilmez; karsi taraf mesajin ulastigini gormez.
    if (await _blockList.isBlocked(signal.senderId)) {
      return const _EncryptedProcessingResult(processed: true);
    }
    if (isPrivateChatControl(plaintext)) {
      final localUserId = _session.userId;
      if (isGroup ||
          localUserId == null ||
          localUserId != signal.recipientId ||
          signal.senderId == localUserId) {
        return const _EncryptedProcessingResult.rejected();
      }
      try {
        final control = decodePrivateChatControl(
          plaintext: plaintext,
          authenticatedSenderId: signal.senderId,
          localRecipientId: localUserId,
        );
        await _handle(control, privateChatControl: true);
      } catch (_) {
        // Kimlige baglanamayan veya bozuk kontrol verisi fail-closed yutulur.
        return const _EncryptedProcessingResult.rejected();
      }
      return const _EncryptedProcessingResult(processed: true);
    }
    if (plaintext.startsWith('SKDM:')) {
      final groupId = _distributionGroup(plaintext);
      if (groupId == null) return const _EncryptedProcessingResult.rejected();
      final group = await _database.conversations.getById(groupId);
      if (group == null) {
        _deferGroup(groupId, signal);
        return const _EncryptedProcessingResult.rejected();
      }
      final members = _csv(group.groupMembers);
      if (!group.isGroup ||
          !members.contains(signal.senderId) ||
          !members.contains(_session.userId)) {
        return const _EncryptedProcessingResult.rejected();
      }
      if (!await _acceptSenderKey(signal.senderId, plaintext))
        return const _EncryptedProcessingResult.rejected();
      await _retryGroup(groupId);
      return const _EncryptedProcessingResult(processed: true);
    }
    if (plaintext.startsWith(blobPointerPrefix)) {
      return _blobPointer(
        signal,
        plaintext.substring(blobPointerPrefix.length),
        groupId: isGroup ? conversationId : null,
      );
    }
    final parsed = parseMessageEnvelope(plaintext);
    if (parsed.pollVote != null) {
      return _applyPollVote(
        parsed.pollVote!,
        signal.senderId,
        conversationId,
        delivery,
      );
    }
    final messageId =
        parsed.messageId ??
        '${signal.timestamp.microsecondsSinceEpoch}-${signal.senderId.hashCode.abs()}';
    final processed = _EncryptedProcessingResult(
      processed: true,
      messageId: parsed.messageId,
      deliveryReceiptRequired: parsed.messageId != null,
    );
    final identity = isGroup
        ? null
        : await _identityResolver?.resolve(signal.senderId);
    final conversation = await _database.conversations.getById(conversationId);
    final target =
        conversation ??
        ConversationEntity(
          id: conversationId,
          peerId: conversationId,
          // Ic kimlik ad olarak saklanmaz; gosterim katmani "Bilinmeyen
          // kisi" der (QA 2026-10-12 Bulgu 3).
          peerName: isGroup
              ? conversationId
              : isOpaquePeerName(
                  identity?.displayName ?? '',
                  peerId: signal.senderId,
                )
              ? await ProfileNameSharingService.storedLabel(
                      _database,
                      signal.senderId,
                    ) ??
                    ''
              : identity!.displayName,
          peerPhone: identity?.phoneNumber ?? '',
          isGroup: isGroup,
          groupMembers: isGroup ? signal.senderId : null,
        );
    final timestamp = _boundedTimestamp(signal.timestamp);
    final stored = await _database.messages.receive(
      MessageEntity(
        id: messageId,
        conversationId: conversationId,
        senderId: signal.senderId,
        content: parsed.content,
        contentType: parsed.contentType,
        timestamp: timestamp,
        status: StorageMessageStatus.delivered,
        replyToId: parsed.replyToId,
        isOutgoing: false,
        expiresAt: parsed.absoluteExpiresAt,
        isViewOnce: parsed.isViewOnce,
      ),
      conversation: target,
      preview: conversationPreview(
        content: parsed.content,
        contentType: parsed.contentType,
        isViewOnce: parsed.isViewOnce,
      ),
      onDurable: delivery == null
          ? null
          : (tx) => _completeDelivery(
              tx,
              delivery,
              signal.senderId,
              parsed.messageId,
            ),
    );
    if (stored == IncomingMessageWrite.conflict)
      return const _EncryptedProcessingResult.rejected();
    if (stored == IncomingMessageWrite.duplicate && delivery == null) {
      return const _EncryptedProcessingResult(processed: true);
    }
    if (stored == IncomingMessageWrite.duplicate ||
        stored == IncomingMessageWrite.expired)
      return processed;
    final storedConversation = await _database.conversations.getById(
      conversationId,
    );
    final isMention = parsed.mentionedUserIds.contains(_session.userId);
    final title = isGroup
        ? '${await _groupMemberName(signal.senderId)} (${storedConversation?.peerName ?? conversationId})'
        : peerDisplayName(
            storedConversation?.peerName ?? '',
            peerId: signal.senderId,
            phone: storedConversation?.peerPhone ?? '',
            unknown: (await _strings.load()).unknown_contact,
          );
    _messageController.add(
      IncomingMessageEvent(
        messageId: messageId,
        conversationId: conversationId,
        title: title,
        preview: _notificationPreview(parsed),
        timestamp: signal.timestamp,
        isMuted: storedConversation?.isMuted == true,
        isMention: isMention,
        customSound: storedConversation?.customNotificationUri,
        expiresAt: parsed.absoluteExpiresAt,
      ),
    );
    return processed;
  }

  Future<void> _receipt(DeliveryReceiptSignal signal) async {
    final localUserId = _session.userId;
    if (localUserId == null) return;
    // Makbuz uctan uca sifreli ve gonderen kimligi dogrulanmis; bildirdigi
    // yetenekler (HTTP ile ek alma) kaydedilir.
    await PeerCapabilities(
      _database.cryptoState,
    ).record(signal.senderId, signal.capabilities);
    final next = switch (signal.status.toUpperCase()) {
      'READ' =>
        _session.shareReadReceipts
            ? StorageMessageStatus.read
            : StorageMessageStatus.delivered,
      'DELIVERED' => StorageMessageStatus.delivered,
      _ => null,
    };
    if (next == null) return;
    final accepted = await _database.messages.recordDeliveryReceipt(
      signal.messageId,
      recipientId: signal.senderId,
      status: next,
      localUserId: localUserId,
    );
    if (!accepted) return;
    await _database.pendingSignals.deleteDelivered(
      signal.messageId,
      signal.senderId,
    );
  }

  Future<void> _delete(MessageDeleteSignal signal) async {
    final message = await _database.messages.getById(signal.messageId);
    final conversation = message == null
        ? null
        : await _database.conversations.getById(message.conversationId);
    if (message == null ||
        message.senderId != signal.senderId ||
        !_senderAllowed(conversation, signal.senderId)) {
      return;
    }
    await _database.messages.updateContent(
      signal.messageId,
      'Bu mesaj silindi',
      StorageMessageContentType.deleted,
    );
  }

  Future<void> _edit(MessageEditSignal signal) async {
    final content = signal.newContent.trim();
    final message = await _database.messages.getById(signal.messageId);
    final conversation = message == null
        ? null
        : await _database.conversations.getById(message.conversationId);
    if (message == null ||
        message.senderId != signal.senderId ||
        message.contentType != StorageMessageContentType.text ||
        content.isEmpty ||
        content.length > 10000 ||
        !_senderAllowed(conversation, signal.senderId)) {
      return;
    }
    await _database.messages.updateContentEdited(
      signal.messageId,
      content,
      _boundedTimestamp(signal.timestamp),
      jsonEncode([message.content]),
    );
  }

  Future<void> _reaction(MessageReactionSignal signal) async {
    final message = await _database.messages.getById(signal.messageId);
    final conversation = message == null
        ? null
        : await _database.conversations.getById(message.conversationId);
    if (message == null ||
        !isValidMessageReaction(signal.emoji) ||
        !_senderAllowed(conversation, signal.senderId)) {
      return;
    }
    await _database.messages.applyReaction(
      signal.messageId,
      userId: signal.senderId,
      emoji: signal.emoji,
      remove: signal.remove,
    );
  }

  Future<void> _pin(MessagePinSignal signal) async {
    final message = await _database.messages.getById(signal.messageId);
    final conversation = message == null
        ? null
        : await _database.conversations.getById(message.conversationId);
    if (message == null ||
        conversation == null ||
        !_senderAllowed(conversation, signal.senderId)) {
      return;
    }
    if (conversation.isGroup) {
      final admins = _csv(conversation.groupAdmins);
      if (!admins.contains(signal.senderId) ||
          (signal.groupId != null && signal.groupId != conversation.id)) {
        return;
      }
    }
    // The DAO rejects a different live pin atomically, including local races.
    await _database.messages.updatePinned(
      signal.messageId,
      signal.isPinned,
      signal.pinnedAt?.millisecondsSinceEpoch,
    );
  }

  Future<void> _timer(DisappearingTimerSignal signal) async {
    // Gonderen birebir sohbette KENDI sohbet kimligini (yani bizim userId'mizi)
    // yollar; bizdeki sohbet gonderenin kimligiyle bulunur. Eskiden alinan
    // kimlikle aranip hic bulunamiyor ve ayar sessizce dusuyordu (QA
    // 2026-10-13 T18). Grup kimligi her iki tarafta aynidir.
    final named = signal.conversationId.isEmpty
        ? null
        : await _database.conversations.getById(signal.conversationId);
    final conversation = named != null && named.isGroup
        ? named
        : await _database.conversations.getByPeerId(signal.senderId);
    if (conversation == null ||
        !_allowedTimerDurations.contains(signal.durationMs) ||
        !_senderAllowed(conversation, signal.senderId)) {
      return;
    }
    final conversationId = conversation.id;
    await _database.conversations.updateDisappearingDuration(
      conversationId,
      signal.durationMs,
    );
    final timestamp = _boundedTimestamp(signal.timestamp);
    final l10n = await _strings.load();
    final content = remoteDisappearingTimerNotice(
      l10n,
      sender: conversation.isGroup
          ? await _groupMemberName(signal.senderId)
          : await _memberName(signal.senderId),
      durationMs: signal.durationMs,
    );
    final rawId =
        '$conversationId:${signal.senderId}:${signal.durationMs}:'
        '${signal.timestamp.microsecondsSinceEpoch}';
    final messageId = base64UrlEncode(
      (await Sha256().hash(utf8.encode('disappearing-timer:$rawId'))).bytes,
    );
    if (await _database.messages.getById(messageId) == null) {
      await _database.messages.insert(
        MessageEntity(
          id: messageId,
          conversationId: conversationId,
          senderId: 'SYSTEM',
          content: content,
          contentType: StorageMessageContentType.system,
          timestamp: timestamp,
          status: StorageMessageStatus.delivered,
          isOutgoing: false,
        ),
      );
      await _database.conversations.updateLastMessageById(
        conversationId,
        content,
        timestamp,
        type: StorageMessageContentType.system,
        outgoing: false,
        status: StorageMessageStatus.delivered,
      );
    }
    if (signal.durationMs > 0) {
      final now = DateTime.now().millisecondsSinceEpoch;
      await _database.messages.applyRetroactiveExpiry(
        conversationId,
        signal.durationMs,
        now - 60000,
        now,
      );
    }
  }

  Future<void> _recordMissedCall(MissedCallSignal signal) async {
    final logId = incomingDirectCallLogId(signal.senderId, signal.callId);
    if (logId == null ||
        (signal.callType != 'VOICE' && signal.callType != 'VIDEO')) {
      return;
    }
    final now = DateTime.now();
    final entry = CallLogEntity(
      id: logId,
      peerId: signal.senderId,
      peerName: await _memberName(signal.senderId),
      callType: signal.callType,
      direction: 'INCOMING',
      status: 'MISSED',
      timestamp: (signal.timestamp.isAfter(now) ? now : signal.timestamp)
          .millisecondsSinceEpoch,
      duration: 0,
    );
    final notify = onMissedCall;
    if (notify == null) {
      await _database.callLogs.insertIfAbsent(entry);
    } else {
      await _database.callLogs.notifyMissedOnce(
        logId,
        () => notify(entry),
        recovered: entry,
      );
    }
  }

  Future<void> _typingIfAllowed(TypingIndicatorSignal signal) async {
    final conversation = await _database.conversations.getByPeerId(
      signal.senderId,
    );
    if (conversation == null ||
        conversation.isGroup ||
        !_senderAllowed(conversation, signal.senderId)) {
      return;
    }
    // A legacy sender may have queued this encrypted control while offline.
    final age = DateTime.now().difference(signal.timestamp);
    const lifetime = Duration(seconds: 10);
    if (age >= lifetime || age < -lifetime) return;
    _typingSignal(signal, age.isNegative ? lifetime : lifetime - age);
  }

  bool _senderAllowed(
    ConversationEntity? conversation,
    String authenticatedSenderId,
  ) {
    final localUserId = _session.userId;
    if (conversation == null ||
        localUserId == null ||
        authenticatedSenderId.isEmpty ||
        authenticatedSenderId == localUserId) {
      return false;
    }
    if (!conversation.isGroup) {
      return conversation.peerId == authenticatedSenderId;
    }
    final members = _csv(conversation.groupMembers);
    return members.contains(localUserId) &&
        members.contains(authenticatedSenderId);
  }

  void _typingSignal(TypingIndicatorSignal signal, Duration remaining) {
    _typingTimers.remove(signal.senderId)?.cancel();
    if (signal.isTyping) {
      _typing[signal.senderId] = true;
      _typingTimers[signal.senderId] = Timer(remaining, () {
        if (_closed) return;
        _typing.remove(signal.senderId);
        _typingController.add(Map.unmodifiable(_typing));
      });
    } else {
      _typing.remove(signal.senderId);
    }
    _typingController.add(Map.unmodifiable(_typing));
  }

  Future<void> _adminEncryptedLog(AdminEncryptedLogSignal signal) async {
    final localUserId = _session.userId;
    if (localUserId == null) return;
    final envelope = signal.adminPayloads[localUserId];
    if (envelope == null) return;
    try {
      final plaintext = await _crypto.decryptDirect(
        senderId: directDecryptionPeer(
          envelope: envelope,
          authenticatedSenderId: signal.senderId,
          localRecipientId: localUserId,
        ),
        envelope: envelope,
      );
      final decoded = jsonDecode(plaintext);
      if (decoded is! Map) return;
      final payload = decoded.cast<String, Object?>();
      final groupId = payload['groupId'];
      final protectedToken = payload['groupToken'];
      final routeNonce = payload['routeNonce'];
      if (groupId is! String ||
          groupId.isEmpty ||
          protectedToken is! String ||
          routeNonce is! String ||
          routeNonce != signal.groupId ||
          !isOpaqueGroupRoutingToken(routeNonce) ||
          await groupRoutingToken(groupId) != protectedToken) {
        return;
      }
      final digest = base64UrlEncode(
        (await Sha256().hash(utf8.encode('$groupId:$plaintext'))).bytes,
      );
      await _database.exportLogs.insert(
        ExportLogEntity(
          id: digest,
          groupId: groupId,
          actorUserId: payload['actorUserId'] as String? ?? signal.senderId,
          actorDisplayName:
              payload['actorDisplayName'] as String? ?? signal.senderId,
          eventType: payload['eventType'] as String? ?? signal.eventType,
          timestamp:
              (payload['timestamp'] as num?)?.toInt() ??
              _boundedTimestamp(signal.timestamp),
          messageCount: (payload['messageCount'] as num?)?.toInt() ?? 0,
          firstMsgTs: (payload['firstMsgTs'] as num?)?.toInt(),
          lastMsgTs: (payload['lastMsgTs'] as num?)?.toInt(),
        ),
      );
    } catch (_) {
      // Non-recipient and malformed audit payloads are intentionally silent.
    }
  }

  Future<void> _groupNotification(
    GroupNotificationSignal signal, {
    bool announceInvitation = false,
  }) async {
    final localUserId = _session.userId;
    final group = await _database.conversations.getById(signal.groupId);
    if (signal.action == 'CREATE') {
      if (group == null) {
        if (localUserId == null ||
            !signal.groupMembers.contains(localUserId) ||
            !signal.groupMembers.contains(signal.senderId)) {
          return;
        }
        final timestamp = _boundedTimestamp(signal.timestamp);
        await _database.conversations.insertIfAbsent(
          ConversationEntity(
            id: signal.groupId,
            peerId: signal.groupId,
            peerName: signal.groupName,
            peerPhone: '',
            lastMessage:
                '${await _groupMemberName(signal.senderId)} grubu oluşturdu',
            lastMessageTimestamp: timestamp,
            isGroup: true,
            groupMembers: signal.groupMembers.join(','),
            groupAdmins: signal.senderId,
            groupDescription: _groupDescription(signal.description),
            groupPhoto: acceptedGroupPhotoBase64(signal.photo),
          ),
        );
      } else {
        final members = _csv(group.groupMembers);
        final storedAdmins = _csv(group.groupAdmins);
        final admins = storedAdmins.isEmpty && members.isNotEmpty
            ? <String>{members.first}
            : storedAdmins;
        if (!admins.contains(signal.senderId)) return;
        // Cikarilan uye eski listeyle geri eklenmez (bkz. GroupRemovals).
        final removed = await GroupRemovals(
          _database.cryptoState,
        ).removedFrom(signal.groupId);
        await _database.conversations.updateGroupMembers(
          signal.groupId,
          {
            ..._csv(group.groupMembers),
            ...signal.groupMembers.where((id) => !removed.contains(id)),
          }.join(','),
        );
        // Yeniden eklenen uye ayrildigi surede degisen bilgiyi de alir.
        if (signal.description != null) {
          await _database.conversations.updateGroupDescription(
            signal.groupId,
            _groupDescription(signal.description),
          );
        }
        if (signal.photo != null) {
          await _database.conversations.updateGroupPhoto(
            signal.groupId,
            acceptedGroupPhotoBase64(signal.photo),
          );
        }
      }
      if (announceInvitation &&
          localUserId != null &&
          signal.senderId != localUserId &&
          signal.groupMembers.contains(localUserId) &&
          !await _blockList.isBlocked(signal.senderId) &&
          await _database.conversations.claimGroupInvitation(
            signal.groupId,
            localUserId,
          )) {
        _messageController.add(
          IncomingMessageEvent(
            messageId: 'group-created:${signal.groupId}',
            conversationId: signal.groupId,
            title: signal.groupName,
            preview: (await _strings.load()).group_added_notification,
            timestamp: signal.timestamp,
            isMuted: group?.isMuted ?? false,
            isMention: false,
            isGroupInvitation: true,
            customSound: group?.customNotificationUri,
          ),
        );
      }
      return;
    }
    if (group == null || !group.isGroup) return;
    final members = _csv(group.groupMembers);
    final admins = _csv(group.groupAdmins);
    final effectiveAdmins = admins.isEmpty && members.isNotEmpty
        ? <String>{members.first}
        : admins;
    const privileged = {
      'ADD_MEMBER',
      'REMOVE_MEMBER',
      'UPDATE_ADMIN',
      'UPDATE_NAME',
      'UPDATE_DESCRIPTION',
      'UPDATE_PHOTO',
      'UPDATE_EXPORT_POLICY',
      'SET_READ_ONLY',
    };
    if (privileged.contains(signal.action) &&
        !effectiveAdmins.contains(signal.senderId)) {
      return;
    }
    final target = signal.targetMemberId;
    switch (signal.action) {
      case 'ADD_MEMBER':
        final removals = GroupRemovals(_database.cryptoState);
        if (target != null) await removals.clear(signal.groupId, target);
        final removed = await removals.removedFrom(signal.groupId);
        await _database.conversations.updateGroupMembers(
          signal.groupId,
          signal.groupMembers.where((id) => !removed.contains(id)).join(','),
        );
        if (target != null) {
          await _systemMessage(
            signal,
            '${await _groupMemberName(signal.senderId)}, '
            '${await _groupMemberName(target)} adlı kişiyi gruba ekledi',
          );
        }
      case 'REMOVE_MEMBER':
        if (target == null) return;
        await _database.conversations.updateGroupMembers(
          signal.groupId,
          signal.groupMembers.join(','),
        );
        if (admins.contains(target)) {
          await _database.conversations.updateGroupAdmins(
            signal.groupId,
            admins.where((id) => id != target).join(','),
          );
        }
        if (target == localUserId) {
          await _database.conversations.updateArchived(signal.groupId, true);
          await _systemMessage(signal, 'Bu gruptan çıkarıldınız');
        } else {
          await _systemMessage(
            signal,
            '${await _groupMemberName(signal.senderId)}, '
            '${await _groupMemberName(target)} adlı kişiyi gruptan çıkardı',
          );
          await _database.senderKeys.deleteAllForGroup(signal.groupId);
          await GroupRemovals(
            _database.cryptoState,
          ).record(signal.groupId, target);
          await _rotateOwnGroupKey(signal.groupId);
        }
      case 'LEAVE_GROUP':
        if (!members.contains(signal.senderId)) return;
        final updated = members.where((id) => id != signal.senderId).toList();
        await _database.conversations.updateGroupMembers(
          signal.groupId,
          updated.join(','),
        );
        await _database.conversations.updateGroupAdmins(
          signal.groupId,
          admins.where((id) => id != signal.senderId).join(','),
        );
        await _database.senderKeys.deleteAllForGroup(signal.groupId);
        await GroupRemovals(
          _database.cryptoState,
        ).record(signal.groupId, signal.senderId);
        await _rotateOwnGroupKey(signal.groupId);
        await _systemMessage(
          signal,
          '${await _groupMemberName(signal.senderId)} gruptan ayrıldı',
        );
      case 'UPDATE_ADMIN':
        if (target == null || !members.contains(target)) return;
        await _database.conversations.updateGroupAdmins(
          signal.groupId,
          {...admins, target}.join(','),
        );
        await _systemMessage(
          signal,
          '${await _groupMemberName(signal.senderId)}, '
          '${await _groupMemberName(target)} adlı kişiyi yönetici yaptı',
        );
      case 'UPDATE_NAME':
        if (signal.groupName.trim().isEmpty) return;
        final previous = group.peerName;
        await _database.conversations.updatePeerName(
          signal.groupId,
          signal.groupName.trim(),
        );
        await _systemMessage(
          signal,
          '${await _groupMemberName(signal.senderId)} grup adını '
          '“$previous” → “${signal.groupName.trim()}” olarak değiştirdi',
        );
      case 'UPDATE_DESCRIPTION':
        final description = signal.description;
        if (description == null ||
            description.length > maxGroupDescriptionLength) {
          return;
        }
        await _database.conversations.updateGroupDescription(
          signal.groupId,
          _groupDescription(description),
        );
        await _systemMessage(
          signal,
          description.trim().isEmpty
              ? '${await _groupMemberName(signal.senderId)} grup açıklamasını kaldırdı'
              : '${await _groupMemberName(signal.senderId)} grup açıklamasını değiştirdi',
        );
      case 'UPDATE_PHOTO':
        final photo = signal.photo;
        if (photo == null) return;
        final accepted = acceptedGroupPhotoBase64(photo);
        if (photo.isNotEmpty && accepted == null) return;
        await _database.conversations.updateGroupPhoto(
          signal.groupId,
          accepted,
        );
        await _systemMessage(
          signal,
          accepted == null
              ? '${await _groupMemberName(signal.senderId)} grup fotoğrafını kaldırdı'
              : '${await _groupMemberName(signal.senderId)} grup fotoğrafını değiştirdi',
        );
      case 'UPDATE_EXPORT_POLICY':
        final enabled = _strictBool(target);
        if (enabled == null) return;
        await _database.conversations.updateExportEnabled(
          signal.groupId,
          enabled,
        );
        await _systemMessage(
          signal,
          '${await _groupMemberName(signal.senderId)} sohbet dışa aktarmayı '
          '${enabled ? 'açtı' : 'kapattı'}',
        );
      case 'SET_READ_ONLY':
        final enabled = _strictBool(target);
        if (enabled == null) return;
        await _database.conversations.updateReadOnly(signal.groupId, enabled);
        await _systemMessage(
          signal,
          enabled
              ? '${await _groupMemberName(signal.senderId)} grubu duyuru kanalına çevirdi'
              : '${await _groupMemberName(signal.senderId)} duyuru kanalı ayarını kapattı',
        );
      default:
        return;
    }
  }

  static String? _groupDescription(String? value) {
    final clean = value?.trim() ?? '';
    if (clean.isEmpty || clean.length > maxGroupDescriptionLength) return null;
    return clean;
  }

  Future<void> _preparePrivateGroupCall(GroupNotificationSignal control) async {
    final localUserId = _session.userId;
    final routingToken = control.targetMemberId;
    if (localUserId == null ||
        routingToken == null ||
        !isOpaqueGroupRoutingToken(routingToken)) {
      return;
    }
    var group = await _database.conversations.getById(control.groupId);
    if (group == null) {
      await _groupNotification(
        GroupNotificationSignal(
          senderId: control.senderId,
          recipientId: control.recipientId,
          timestamp: control.timestamp,
          groupId: control.groupId,
          groupName: control.groupName,
          action: 'CREATE',
          groupMembers: control.groupMembers,
        ),
      );
      group = await _database.conversations.getById(control.groupId);
    }
    final members = _csv(group?.groupMembers);
    if (group == null ||
        !group.isGroup ||
        !members.contains(localUserId) ||
        !members.contains(control.senderId)) {
      return;
    }
    final expiresAt = control.timestamp.add(const Duration(hours: 4));
    if (!expiresAt.isAfter(DateTime.now())) return;
    const prefix = 'private-group-call-route:';
    for (final entry in (await _database.cryptoState.getByPrefix(
      prefix,
    )).entries) {
      try {
        final value = jsonDecode(entry.value) as Map<String, Object?>;
        final expiry = (value['expiresAt'] as num?)?.toInt() ?? 0;
        if (expiry <= DateTime.now().millisecondsSinceEpoch) {
          await _database.cryptoState.delete(entry.key);
        }
      } catch (_) {
        await _database.cryptoState.delete(entry.key);
      }
    }
    await _database.cryptoState.put(
      privateGroupCallRouteStateKey(routingToken),
      jsonEncode(<String, Object?>{
        'groupId': control.groupId,
        'expiresAt': expiresAt.millisecondsSinceEpoch,
      }),
    );
  }

  /// Birebir sistem satirlarinda gonderenin adi. Ham kullanici kimligi
  /// asla yazilmaz: rehber adi, sohbet basligi, paylasilan "~Ad", yoksa
  /// "Bilinmeyen kisi" (cihaz testi 2026-10-13: B'de sure satirinda UUID
  /// gorundu).
  Future<String> _memberName(String userId) async {
    final local = await _database.contacts.getById(userId);
    if (local?.displayName.isNotEmpty == true) return local!.displayName;
    final resolved = await _identityResolver?.resolveDisplayName(userId);
    if (resolved != null && !isOpaquePeerName(resolved, peerId: userId)) {
      return resolved;
    }
    final conversation = await _database.conversations.getByPeerId(userId);
    final title = conversation?.peerName ?? '';
    if (!isOpaquePeerName(title, peerId: userId)) return title;
    return await ProfileNameSharingService.storedLabel(_database, userId) ??
        (await _strings.load()).unknown_contact;
  }

  Future<String> _groupMemberName(String userId) async {
    if (userId == _session.userId) return (await _strings.load()).you;
    final resolver =
        _identityResolver ?? ContactIdentityResolver(database: _database);
    final identity = await resolver.resolve(userId);
    final name = identity.displayName.trim();
    if (name.isNotEmpty && name != userId) return name;
    final phone = identity.phoneNumber.trim();
    return phone.isNotEmpty
        ? phone
        : (await _strings.load()).group_unknown_member;
  }

  Future<void> _systemMessage(
    GroupNotificationSignal signal,
    String content,
  ) async {
    final rawId =
        '${signal.groupId}:${signal.action}:'
        '${signal.timestamp.microsecondsSinceEpoch}:${signal.targetMemberId ?? ''}';
    final id = base64UrlEncode((await Sha256().hash(utf8.encode(rawId))).bytes);
    if (await _database.messages.getById(id) != null) return;
    await _database.messages.insert(
      MessageEntity(
        id: id,
        conversationId: signal.groupId,
        senderId: 'SYSTEM',
        content: content,
        contentType: StorageMessageContentType.system,
        timestamp: _boundedTimestamp(signal.timestamp),
        status: StorageMessageStatus.delivered,
        isOutgoing: false,
      ),
    );
    await _database.conversations.updateLastMessageById(
      signal.groupId,
      content,
      _boundedTimestamp(signal.timestamp),
    );
  }

  /// Uye ayrildiginda ya da cikarildiginda kendi giden grup oturumumuz
  /// yenilenir: sonraki mesaj yeni anahtarla gider ve yeni anahtar yalniz
  /// kalan uyelere dagitilir. Eski oturum silinmezse ayrilan uye eski
  /// anahtarla yeni mesajlari cozmeye devam ederdi.
  Future<void> _rotateOwnGroupKey(String groupId) async {
    final localUserId = _session.userId;
    if (localUserId == null) return;
    if (_crypto case final GroupCryptoService group) {
      await group.resetLocalSenderKey(groupId, localUserId);
    }
  }

  /// Grup anahtari yalniz yerelde bilinen bir grupta, gonderen ve biz uye
  /// iken kabul edilir. Aksi halde grupta olmayan biri (ya da cikarilmis bir
  /// uye) kendi anahtarini dagitip mesajlarini gruba sokabilirdi.
  String? _distributionGroup(String plaintext) {
    final prefix = plaintext.startsWith('SKDM:v2:') ? 'SKDM:v2:' : 'SKDM:';
    final end = plaintext.indexOf(':', prefix.length);
    return end > prefix.length ? plaintext.substring(prefix.length, end) : null;
  }

  Future<bool> _acceptSenderKey(String senderId, String plaintext) async {
    final signalCrypto = _crypto;
    if (signalCrypto is GroupCryptoService) {
      try {
        await signalCrypto.processSenderKeyDistribution(
          senderId: senderId,
          plaintext: plaintext,
        );
      } catch (error, stackTrace) {
        // Sessiz yutulursa o gondericinin grup mesajlari KALICI olarak
        // cozulemez hale gelir ve hicbir iz kalmaz: 1:1 oturum kurtarmasi
        // sender key'i geri getirmez, yeniden isteme mekanizmasi da yoktur.
        _reportSenderKeyFailure(error, stackTrace);
        return false;
      }
      return true;
    }
    final parts = plaintext.split(':');
    if (parts.length != 3) return false;
    try {
      final key = base64Decode(parts[2]);
      if (key.length != 32) return false;
      await _database.senderKeys.put(
        SenderKeyEntity(
          groupId: parts[1],
          senderId: senderId,
          deviceId: 1,
          record: key,
          updatedAt: DateTime.now().millisecondsSinceEpoch,
        ),
      );
    } catch (error, stackTrace) {
      _reportSenderKeyFailure(error, stackTrace);
      return false;
    }
    return true;
  }

  void _reportSenderKeyFailure(Object error, StackTrace stackTrace) {
    if (_closed || _operations.isClosed) return;
    _operations.run(
      'incoming-message.sender-key',
      Future<void>.error(error, stackTrace),
    );
  }

  Future<_EncryptedProcessingResult> _applyPollVote(
    PollVoteReference vote,
    String senderId,
    String conversationId,
    IncomingDelivery? delivery,
  ) => _database.writeProtocol((tx) {
    // Another engine may have completed this delivery after decryption.
    if (delivery != null &&
        tx.getState('$_processedDeliveryPrefix${delivery.token}') != null) {
      return const _EncryptedProcessingResult.rejected();
    }
    tx.updatePollContent(
      vote.pollMessageId,
      conversationId: conversationId,
      update: (conversation, content) {
        if (!_senderAllowed(conversation, senderId)) return null;
        try {
          return PollData.parse(
            content,
          ).toggleVote(senderId, vote.optionIndex).encode();
        } on FormatException {
          return null;
        } on TypeError {
          // Older or malformed stored poll JSON may have the wrong field types.
          return null;
        }
      },
    );
    if (delivery != null) _completeDelivery(tx, delivery, senderId, null);
    return const _EncryptedProcessingResult(processed: true);
  });

  Future<String?> _localGroupId(String envelope) async {
    if (envelope.startsWith('GROUPSK:v1:')) {
      final parts = envelope.split(':');
      return parts.length == 5 && parts[2].isNotEmpty ? parts[2] : null;
    }
    final routingToken = groupRoutingTokenFromEnvelope(envelope);
    if (routingToken == null) return null;
    for (final group in await _database.conversations.getAllGroups()) {
      final candidate = await groupRoutingToken(group.id);
      if (candidate == routingToken) return group.id;
    }
    return null;
  }
}

String _notificationPreview(ParsedMessageEnvelope parsed) =>
    conversationPreview(
      content: parsed.content,
      isViewOnce: parsed.isViewOnce,
      contentType: parsed.contentType,
    );

Set<String> _csv(String? value) =>
    value?.split(',').where((id) => id.isNotEmpty).toSet() ?? <String>{};

const _allowedTimerDurations = <int>{
  0,
  60 * 60 * 1000,
  24 * 60 * 60 * 1000,
  7 * 24 * 60 * 60 * 1000,
  30 * 24 * 60 * 60 * 1000,
};

bool? _strictBool(String? value) => switch (value?.toLowerCase()) {
  'true' => true,
  'false' => false,
  _ => null,
};
