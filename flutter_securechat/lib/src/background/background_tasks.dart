import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:workmanager/workmanager.dart';

import 'background_run_guard.dart';
import '../core/delivery_clock.dart';
import '../auth/access_token_expiry.dart';
import '../auth/auth_api.dart';
import '../auth/session_token_refresher.dart';
import '../chat/private_chat_control.dart';
import '../config/app_config.dart';
import '../contacts/contact_service.dart';
import '../contacts/phone_number_sharing_service.dart';
import '../contacts/directory_token_cache.dart';
import '../contacts/private_contact_discovery.dart';
import '../contacts/profile_name_sharing_service.dart';
import '../core/signal_message.dart';
import '../crypto/vodozemac/olm_pre_key_bundle_api.dart';
import '../crypto/vodozemac/olm_pre_key_publisher.dart';
import '../crypto/vodozemac/securechat_crypto_ffi.dart';
import '../crypto/vodozemac/vodozemac_crypto_service.dart';
import '../crypto/vodozemac/vodozemac_migration.dart';
import '../crypto/vodozemac/vodozemac_protocol_store.dart';
import '../domain/send_message_use_case.dart';
import '../groups/private_group_call_routes.dart';
import '../incoming/incoming_message_handler.dart';
import '../l10n/service_strings.dart';
import '../notifications/ios_sound_policy.dart';
import '../media/file_transfer_manager.dart';
import '../media/media_message_service.dart';
import '../media/media_vault.dart';
import '../media/peer_capabilities.dart';
import '../network/network_monitor.dart';
import '../network/network_resilience.dart';
import '../network/pinned_web_socket.dart';
import '../network/tls_pinning.dart';
import '../notifications/message_notification_service.dart';
import '../services/app_resource_scope.dart';
import '../services/async_operation_tracker.dart';
import '../services/crypto_service.dart';
import '../crypto/group_sender_key_distribution.dart';
import '../services/key_material_store.dart';
import '../services/session_store.dart';
import '../services/signaling_service.dart';
import '../storage/secure_chat_database.dart';
import '../storage/storage_entities.dart';
import '../storage/storage_management_service.dart';
import 'background_scheduler.dart';
import 'scheduled_message_service.dart';
import '../media/attachment_transport.dart';

typedef BackgroundTaskExecutor =
    Future<bool> Function(String task, Map<String, dynamic>? input);

BackgroundTaskExecutor? backgroundTaskExecutorOverride;

@pragma('vm:entry-point')
void secureChatBackgroundCallbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    final override = backgroundTaskExecutorOverride;
    if (override != null) return override(task, inputData);
    if (!Platform.isAndroid && !Platform.isIOS) return true;
    // FCM arka plan motoruyla ayni anda ayni veritabanini ve kuyrugu
    // islememek icin siraya girer; sira gelmezse WorkManager yeniden dener.
    final result = await BackgroundRunGuard.run(() async {
      final runtime = await SecureChatBackgroundRuntime.open(
        executingPlanId:
            task == WorkmanagerBackgroundScheduler.scheduledMessageTask
            ? (inputData?['planId'] as String?)
            : null,
      );
      try {
        return await runtime.execute(task, inputData);
      } finally {
        await runtime.close();
      }
    });
    return result ?? false;
  });
}

class SecureChatBackgroundRuntime {
  SecureChatBackgroundRuntime._({
    required this.database,
    required this.signaling,
    required this.scheduledMessages,
    required this.timerUpdates,
    required this.senderKeyRotation,
    required this.stuckRecovery,
    required this.session,
    required this.incomingMessages,
    required this.mediaReceiver,
    required this.notifications,
    required this.preKeyPublisher,
    required this.outbox,
    required this.refreshAccessToken,
    required AppResourceScope resources,
  }) : _resources = resources;

  final SecureChatDatabase database;
  final SignalingService signaling;
  final ScheduledMessageService scheduledMessages;
  final PendingTimerUpdateService timerUpdates;
  final SenderKeyRotationService senderKeyRotation;
  final StuckMessageRecovery stuckRecovery;
  final SessionStore session;
  final IncomingMessageHandler incomingMessages;
  final BackgroundMediaReceiver mediaReceiver;
  final MessageNotificationCoordinator notifications;
  final OlmPreKeyPublisher preKeyPublisher;
  final OfflineMessageQueue outbox;

  /// Saklanan access token olduysa yenileyip kalici hale getirir.
  /// Bu isolate'in tek token tazeleme yolu.
  final Future<String?> Function() refreshAccessToken;
  final AppResourceScope _resources;
  bool _closed = false;

  static Future<SecureChatBackgroundRuntime> open({
    String? executingPlanId,
    bool systemShowsNotification = false,
  }) async {
    final resources = AppResourceScope();
    var bootstrapComplete = false;
    try {
      WidgetsFlutterBinding.ensureInitialized();
      final support = await getApplicationSupportDirectory();
      final keyBytes = await PlatformKeyMaterialStore().readOrCreateMasterKey();
      final storageCrypto = LocalAeadCryptoService(SecretKey(keyBytes));
      final session = await PersistentSessionStore.open(
        file: File('${support.path}/session.securejson'),
        crypto: storageCrypto,
      );
      resources.register('background-session', session.close);
      final database = await SecureChatDatabase.open(
        file: File('${support.path}/securechat_storage.securejson'),
        crypto: storageCrypto,
      );
      resources.register('background-database', database.close);
      final config = AppConfig.current;
      config.validateNetworkSecurity();
      final httpClients = SecureHttpClientFactory(
        TlsPinPolicy.fromConfig(config),
      );
      resources.register('background-http-clients', httpClients.close);
      final signaling = WebSocketSignalingService(
        httpClient: httpClients.create(),
        webSocketConnector: PinnedWebSocketConnector(httpClients.policy),
        callCapable: false,
      );
      resources.register('background-signaling', signaling.dispose);
      final outbox = OfflineMessageQueue(
        database: database,
        signaling: signaling,
        onAsyncFailure: (operation, error, stackTrace) async {
          _logBackgroundFailure('BG-OUTBOX', operation, error, stackTrace);
        },
      )..start();
      resources.register('background-outbox', outbox.close);
      // Access token TTL'i bir saat, bu isolate ise 15 dakikada bir kosuyor.
      // Yenileme yolu olmadigi surece cihaz bir saatten uzun arka planda
      // kaldiktan sonra buradaki HER istek 401 aliyordu: prekey yenileme,
      // WebSocket baglantisi ve onun arkasindaki timer flush / zamanli mesaj
      // / giden kuyruk drenaji sessizce atlaniyordu.
      final authApi = AuthApi(
        baseUrl: config.apiBaseUrl,
        client: httpClients.create(),
      );
      // Yenileme isolate'ler arasi sirali kosar; bkz.
      // `SessionStore.withRefreshLock`. Kilitsiz halinde on plan ve arka
      // plan ayni anda yenileyip birbirinin token'ini kalici olarak
      // oldurebiliyordu.
      // 401'de oturum kalici olarak "suresi doldu" isaretlenir; on plan
      // acildiginda giris ekrani gosterilir (QA 2026-10-12 R1).
      // Cihaz anahtari yolu icin Olm kimligi; asagida kurulur (QA R3).
      late final OlmPreKeyPublisher preKeyPublisher;
      Future<String?> refreshAccessToken() => refreshSessionTokens(
        session: session,
        api: authApi,
        deviceKey: preKeyPublisher,
      );

      // Gecis ON PLANDA da kosuyor; burada da yoklanmasi gerekiyor cunku
      // arka plan gorevi uygulama hic acilmadan tetiklenebilir. Isaret
      // yazilmissa bu cagri bos geciyor.
      await VodozemacMigration(database).runIfNeeded();
      final vodozemacStore = VodozemacProtocolStore(
        database: database,
        crypto: SecureChatCrypto.open(),
        pickleKey: await VodozemacProtocolStore.derivePickleKey(keyBytes),
      );
      preKeyPublisher = OlmPreKeyPublisher(
        database: database,
        store: vodozemacStore,
        apiBaseUrl: Uri.parse(config.apiBaseUrl),
        httpClient: httpClients.create(),
        accessTokenProvider: () async => session.accessToken,
        // Access token 1 saat gecerli, bu gorev 15 dakikada bir uyaniyor.
        // Yenileme yolu olmadan token bayatladiginda anahtar yayini
        // sessizce olurdu.
        refreshAccessToken: refreshAccessToken,
      );
      final padding = paddingPolicies(database, () => session.userId);
      final crypto = VodozemacCryptoService(
        database: database,
        store: vodozemacStore,
        padDirectFor: padding.direct,
        padGroupFor: padding.group,
        preKeyBundles: HttpOlmPreKeyBundleProvider(
          apiBaseUrl: Uri.parse(config.apiBaseUrl),
          httpClient: httpClients.create(),
          accessTokenProvider: () async => session.accessToken,
          refreshAccessToken: refreshAccessToken,
        ),
      );
      final contactIdentityResolver = ContactIdentityResolver(
        database: database,
      );
      final phoneSharing = PhoneNumberSharingService(
        session: session,
        crypto: crypto,
        signaling: signaling,
        database: database,
        discovery: PrivateContactDiscoveryApi(
          baseUrl: config.apiBaseUrl,
          client: httpClients.create(),
          tokenCache: StoredDirectoryTokenCache(database.cryptoState),
        ),
        onAsyncFailure: (operation, error, stackTrace) async {
          _logBackgroundFailure('BG-PHONE', operation, error, stackTrace);
        },
      );
      final profileNames = ProfileNameSharingService(
        session: session,
        crypto: crypto,
        signaling: signaling,
        database: database,
        onAsyncFailure: (operation, error, stackTrace) async {
          _logBackgroundFailure('BG-PROFILE', operation, error, stackTrace);
        },
      );
      final serviceStrings = ServiceStrings(
        languageCode: () async => session.languagePreference,
      );
      // Medya alicisi asagida kurulur; o ana kadar gelen isaretci onaylanmaz.
      FileTransferManager? blobReceiver;
      final notificationPresenter = PluginLocalNotificationPresenter(
        badgeMessageCounts: Platform.isAndroid
            ? database.badgeMessageCounts
            : null,
        strings: serviceStrings,
        showNotificationContent: () => session.showNotificationContent,
      );
      if (Platform.isIOS) {
        final policy = IosSoundPolicy(session);
        // Resources close in reverse order, after the incoming queues have drained.
        resources.register(
          'background-icon-badge',
          () => policy.syncBadge(database.iosBadgeSnapshot()),
        );
      }
      resources.register(
        'background-notification-presenter',
        notificationPresenter.dispose,
      );
      final incomingMessages = IncomingMessageHandler(
        signaling: signaling,
        crypto: crypto,
        database: database,
        session: session,
        strings: serviceStrings,
        onMissedCall: notificationPresenter.showRecoveredMissedCall,
        identityResolver: contactIdentityResolver,
        phoneSharing: phoneSharing,
        profileNames: profileNames,
        acceptBlobPointer:
            ({
              required String senderId,
              required String? groupId,
              required String payload,
            }) async => blobReceiver?.acceptBlobPointer(
              senderId: senderId,
              groupId: groupId,
              payload: payload,
            ),
        onAsyncFailure: (operation, error, stackTrace) async {
          _logBackgroundFailure('BG-INCOMING', operation, error, stackTrace);
        },
      )..start();
      resources.register(
        'background-incoming-messages',
        incomingMessages.close,
      );
      final networkMonitor = SystemNetworkMonitor();
      resources.register('background-network-monitor', networkMonitor.dispose);
      await networkMonitor.start();
      final mediaReceiver = BackgroundMediaReceiver(
        database: database,
        signaling: signaling,
        crypto: crypto,
        metadataCrypto: storageCrypto,
        session: session,
        mediaDirectory: Directory('${support.path}/media'),
        mediaKeyBytes: await storageCrypto.deriveMediaKeyBytes(),
        beforeReceive: incomingMessages.waitForIdle,
        sendDeliveredReceipt: incomingMessages.sendDeliveredReceipt,
        networkKindProvider: networkMonitor,
        identityResolver: contactIdentityResolver,
        strings: serviceStrings,
        onAsyncFailure: (operation, error, stackTrace) async {
          _logBackgroundFailure('BG-MEDIA', operation, error, stackTrace);
        },
        attachments: HttpAttachmentTransport(
          baseUri: Uri.parse(config.apiBaseUrl),
          client: httpClients.create(),
          currentAccount: () => session.userId,
          accessToken: () async => session.accessToken,
          refreshAccessToken: refreshAccessToken,
        ),
      );
      blobReceiver = mediaReceiver.transfers;
      resources.register('background-media-receiver', mediaReceiver.close);
      final notifications = MessageNotificationCoordinator(
        incomingMessages: incomingMessages.acceptedMessages,
        mediaMessages: mediaReceiver.messages.acceptedMessages,
        session: session,
        presenter: notificationPresenter,
        systemShowsMessageAlert: systemShowsNotification,
        unreadCounts: database.conversations.unreadCounts,
        isUnreadIncoming: database.messages.isUnreadIncoming,
        onAsyncFailure: (operation, error, stackTrace) async {
          _logBackgroundFailure('BG-NOTIF', operation, error, stackTrace);
        },
      );
      await notifications.start();
      // A background isolate never has a visible conversation. Leaving the
      // coordinator in its foreground default would make notifications silent.
      notifications.setAppForeground(false);
      resources.register('background-notifications', notifications.close);
      // Reverse disposal order: stop chunks and finish media commits while the
      // notification subscriber and its presenter are still available.
      resources.register(
        'background-reception-drain',
        () => closeBackgroundReception(
          signaling: signaling,
          incomingMessages: incomingMessages,
          mediaReceiver: mediaReceiver,
          notifications: notifications,
        ),
      );
      final sender = SendMessageUseCase(
        database: database,
        signaling: signaling,
        session: session,
        crypto: crypto,
        reliableQueue: outbox,
        phoneSharing: phoneSharing,
        profileNames: profileNames,
        onAsyncFailure: (operation, error, stackTrace) async {
          _logBackgroundFailure('BG-SEND', operation, error, stackTrace);
        },
      );
      final scheduler = WorkmanagerBackgroundScheduler(
        callbackDispatcher: secureChatBackgroundCallbackDispatcher,
        executingPlanId: executingPlanId,
      );
      final runtime = SecureChatBackgroundRuntime._(
        database: database,
        signaling: signaling,
        scheduledMessages: ScheduledMessageService(
          dao: database.scheduledMessages,
          sender: sender,
          signaling: signaling,
          session: session,
          scheduler: scheduler,
        ),
        timerUpdates: PendingTimerUpdateService(
          dao: database.pendingTimerUpdates,
          signaling: signaling,
          session: session,
          crypto: crypto,
        ),
        senderKeyRotation: SenderKeyRotationService(
          database: database,
          crypto: crypto,
          signaling: signaling,
          session: session,
        ),
        stuckRecovery: StuckMessageRecovery(
          database,
          hasPendingAttachment:
              mediaReceiver.transfers.hasPendingOutgoingAttachment,
        ),
        session: session,
        incomingMessages: incomingMessages,
        mediaReceiver: mediaReceiver,
        notifications: notifications,
        preKeyPublisher: preKeyPublisher,
        outbox: outbox,
        refreshAccessToken: refreshAccessToken,
        resources: resources,
      );
      bootstrapComplete = true;
      return runtime;
    } finally {
      if (!bootstrapComplete) await resources.dispose();
    }
  }

  Future<bool> execute(String task, Map<String, dynamic>? input) async {
    if (_closed) throw StateError('Background runtime is closed');
    await _ensureFreshAccessToken();
    if (task == WorkmanagerBackgroundScheduler.pushDrainTask) {
      if (!await _connect()) return false;
      await _drainUntilIdle();
      return true;
    }
    if (task == WorkmanagerBackgroundScheduler.scheduledMessageTask) {
      final id = input?['planId'] as String?;
      if (id == null) return false;
      final plan = await database.scheduledMessages.getById(id);
      if (plan == null || !plan.isEnabled) return true;
      // Refresh server time before deciding whether a worker fired early.
      if (!await _connect()) return false;
      final processed = await processScheduledBackgroundPlan(
        planId: id,
        dao: database.scheduledMessages,
        service: scheduledMessages,
      );
      await _drainOutgoing();
      return processed;
    }
    if (task == WorkmanagerBackgroundScheduler.senderKeyRotationTask) {
      if (!await _connect()) return false;
      return senderKeyRotation.rotateAll();
    }
    if (task == WorkmanagerBackgroundScheduler.maintenanceTask ||
        task == Workmanager.iOSBackgroundTask) {
      final connected = await _connect();
      await database.messages.deleteExpiredMessages(
        DeliveryClock.now().millisecondsSinceEpoch,
      );
      await stuckRecovery.recoverStuckMessages();
      await preKeyPublisher.publishIfNeeded();
      if (connected) {
        await timerUpdates.flush();
        await scheduledMessages.processDue();
        await _drainOutgoing();
      }
      return true;
    }
    return true;
  }

  /// Her task calismasinin basinda token'i bir kez tazeler.
  ///
  /// Tek tek tuketicilere yenileme eklemek yerine buradan tazelenir: boylece
  /// `preKeyMaintenance`, `HttpPreKeyBundleProvider` ve `_connect` ayni taze
  /// token'i `session.accessToken` uzerinden okur.
  Future<void> _ensureFreshAccessToken() async {
    if (!session.isLoggedIn) return;
    // Jeton daha uzun sure gecerliyse ag istegi ve refresh donmesi olmaz.
    if (!accessTokenNeedsRefresh(session.accessToken)) return;
    try {
      await refreshAccessToken();
    } catch (error, stackTrace) {
      // Gecici hata (ag, 503): eldeki token ile devam edilir. Sunucunun
      // kalici reddi (401) hata degil; `refreshSessionTokens` oturumu
      // "suresi doldu" isaretler ve sonraki adimlar giris yapilmamis gibi
      // atlanir.
      _logBackgroundFailure('BG-AUTH', 'refreshAccessToken', error, stackTrace);
    }
  }

  Future<bool> _connect() async {
    if (signaling.currentStatus.isConnected) return true;
    final userId = session.userId;
    final token = session.accessToken;
    if (userId == null || token == null || token.isEmpty) return false;
    try {
      await signaling.connect(
        userId: userId,
        url: AppConfig.current.signalingUrl,
        accessToken: token,
        tokenProvider: () async => session.accessToken,
        refreshToken: refreshAccessToken,
      );
      return signaling.ensureConnected(timeout: const Duration(seconds: 8));
    } catch (_) {
      return false;
    }
  }

  Future<void> _drainOutgoing() async {
    final flushed = await outbox.flushEnqueuedSignals();
    // Makbuz yalniz bu turda bir sey gonderildiyse beklenir. Hic makbuz
    // vermeyen eski kayitlar her calismada 5 saniye bekletiyordu.
    final pending = flushed.sent == 0
        ? await outbox.getPendingCount()
        : await waitForBackgroundOutboxReceipts(
            outbox: outbox,
            signaling: signaling,
          );
    await incomingMessages.waitForIdle();
    await mediaReceiver.messages.waitForIdle();
    await notifications.waitForIdle();
    // Local enqueue and a bounded wait are not remote delivery confirmation.
    if (pending > 0) debugPrint('BG-OUTBOX pending=$pending');
  }

  Future<void> _drainUntilIdle({
    Duration idleFor = const Duration(seconds: 3),
    Duration maxWait = const Duration(seconds: 25),
  }) async {
    await waitForBackgroundDrainIdle(
      signaling.incoming,
      transferActivity: mediaReceiver.transfers.activity,
      hasActiveTransfers: () => mediaReceiver.transfers.hasActiveTransfers,
      idleFor: idleFor,
      maxWait: maxWait,
    );
    // An accepted-message event is emitted after persistence but before every
    // listener has necessarily finished. Drain both owned async pipelines so
    // runtime teardown cannot cancel notification presentation in flight.
    await closeBackgroundReception(
      signaling: signaling,
      incomingMessages: incomingMessages,
      mediaReceiver: mediaReceiver,
      notifications: notifications,
    );
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _resources.dispose();
  }
}

Future<void> closeBackgroundReception({
  required SignalingService signaling,
  required IncomingMessageHandler incomingMessages,
  required BackgroundMediaReceiver mediaReceiver,
  required MessageNotificationCoordinator notifications,
}) async {
  // Finish receipts for frames already accepted while the socket can still write.
  try {
    await incomingMessages.waitForIdle();
    await incomingMessages.close();
  } finally {
    try {
      await mediaReceiver.close();
    } finally {
      try {
        await signaling.disconnect();
      } finally {
        await notifications.waitForIdle();
      }
    }
  }
}

/// The background receive pipeline shares the foreground wire format and
/// encrypted partial-file store. Close producers before their persistence sink.
class BackgroundMediaReceiver {
  BackgroundMediaReceiver({
    required SecureChatDatabase database,
    required SignalingService signaling,
    required CryptoService crypto,
    required LocalAeadCryptoService metadataCrypto,
    required SessionStore session,
    required Directory mediaDirectory,
    required Future<void> Function() beforeReceive,
    Future<bool> Function(String, String)? sendDeliveredReceipt,
    required NetworkKindProvider networkKindProvider,
    List<int>? mediaKeyBytes,
    ContactIdentityResolver? identityResolver,
    ServiceStrings? strings,
    AsyncOperationFailureHandler? onAsyncFailure,
    AttachmentTransport? attachments,
  }) {
    // On planla ayni anahtar: arka planda alinan dosya da diske sifreli
    // yazilir (QA 2026-10-12 Bulgu 11).
    final vault = mediaKeyBytes == null
        ? null
        : MediaVault(keyBytes: mediaKeyBytes, mediaDirectory: mediaDirectory);
    transfers = FileTransferManager(
      signaling: signaling,
      currentAccount: () => session.userId,
      crypto: crypto,
      metadataCrypto: metadataCrypto,
      filesDirectory: mediaDirectory,
      groupRoutingResolver: PrivateGroupCallRoutes(database, session).resolve,
      beforeReceive: beforeReceive,
      onAsyncFailure: onAsyncFailure,
      vault: vault,
      // Arka planda yalniz alma: push ile uyanan surec HTTP ile gelen eki
      // indirir.
      attachments: attachments,
    );
    messages = MediaMessageService(
      database: database,
      transfers: transfers,
      sendDeliveredReceipt: sendDeliveredReceipt,
      session: session,
      localMediaDirectory: mediaDirectory,
      storageManagement: StorageManagementService(
        database,
        mediaDirectory: mediaDirectory,
        vault: vault,
      ),
      vault: vault,
      networkKindProvider: networkKindProvider,
      identityResolver: identityResolver,
      strings: strings,
      onAsyncFailure: onAsyncFailure,
    )..start();
  }

  late final FileTransferManager transfers;
  late final MediaMessageService messages;
  Future<void>? _closeTask;

  Future<void> close() => _closeTask ??= _close();

  Future<void> _close() async {
    try {
      await transfers.dispose();
    } finally {
      await messages.close();
    }
  }
}

/// Obsolete work is complete, not a retryable send failure. Foreground execution
/// or a user edit may remove/disable the plan before Workmanager invokes it.
Future<bool> processScheduledBackgroundPlan({
  required String planId,
  required ScheduledMessageDao dao,
  required ScheduledMessageService service,
}) async {
  final plan = await dao.getById(planId);
  if (plan == null || !plan.isEnabled) return true;
  return service.processPlan(planId, onlyWhenDue: true);
}

/// Observes persisted receipts, including commits from another runtime. A
/// timeout/disconnect leaves ciphertext available for the next outbox flush.
Future<int> waitForBackgroundOutboxReceipts({
  required OfflineMessageQueue outbox,
  required SignalingService signaling,
  Duration maxWait = const Duration(seconds: 5),
  Duration pollInterval = const Duration(milliseconds: 100),
}) async {
  if (maxWait.isNegative || pollInterval <= Duration.zero) {
    throw ArgumentError('Invalid outbox receipt wait duration');
  }
  final elapsed = Stopwatch()..start();
  while (true) {
    final pending = await outbox.getPendingCount();
    final remaining = maxWait - elapsed.elapsed;
    if (pending == 0 ||
        !signaling.currentStatus.isConnected ||
        remaining <= Duration.zero) {
      return pending;
    }
    await Future<void>.delayed(
      remaining < pollInterval ? remaining : pollInterval,
    );
  }
}

/// A worker can commit a scheduled send while the main socket stays connected.
/// History is committed after its outbox entries; only new history snapshots
/// trigger a flush, not the receipt/attempt writes made by that flush itself.
class ScheduledOutboxRecovery {
  ScheduledOutboxRecovery({
    required ScheduledMessageDao scheduledMessages,
    required OfflineMessageQueue outbox,
    required SignalingService signaling,
    AsyncOperationFailureHandler? onAsyncFailure,
  }) : _operations = AsyncOperationTracker(onFailure: onAsyncFailure) {
    _subscription = scheduledMessages
        .watchHistory()
        .map((history) => history.map((entry) => entry.id).toList())
        .distinct((previous, next) => listEquals(previous, next))
        .listen(
          (_) {
            if (signaling.currentStatus.isConnected) {
              _operations.run(
                'scheduled-outbox.flush',
                outbox.flushEnqueuedSignals(),
              );
            }
          },
          onError: (Object error, StackTrace stackTrace) {
            _operations.run(
              'scheduled-outbox.history',
              Future<void>.error(error, stackTrace),
            );
          },
        );
  }

  final AsyncOperationTracker _operations;
  late final StreamSubscription<List<String>> _subscription;
  Future<void>? _closeTask;

  Future<void> close() => _closeTask ??= _close();

  Future<void> _close() async {
    await _subscription.cancel();
    await _operations.close();
  }
}

void _logBackgroundFailure(
  String scope,
  String operation,
  Object error,
  StackTrace stackTrace,
) {
  debugPrint('$scope FAIL [$operation]: $error');
  debugPrintStack(label: '$scope STACK [$operation]', stackTrace: stackTrace);
}

/// Waits for a quiet period after the server queue starts draining.
///
/// The hard cap keeps the FCM background callback bounded even if messages
/// continue arriving. Exposed for deterministic timing tests.
Future<void> waitForBackgroundDrainIdle(
  Stream<Object?> activity, {
  Stream<bool>? transferActivity,
  bool Function()? hasActiveTransfers,
  Duration idleFor = const Duration(seconds: 3),
  Duration maxWait = const Duration(seconds: 25),
}) async {
  final done = Completer<void>();
  Timer? idle;

  void restartIdleWindow() {
    idle?.cancel();
    idle = Timer(idleFor, () {
      if (hasActiveTransfers?.call() == true) {
        restartIdleWindow();
        return;
      }
      if (!done.isCompleted) done.complete();
    });
  }

  final subscription = activity.listen((_) => restartIdleWindow());
  final transferSubscription = transferActivity?.listen(
    (_) => restartIdleWindow(),
  );
  restartIdleWindow();
  final cap = Timer(maxWait, () {
    if (!done.isCompleted) done.complete();
  });
  try {
    await done.future;
  } finally {
    idle?.cancel();
    cap.cancel();
    await subscription.cancel();
    await transferSubscription?.cancel();
  }
}

class PendingTimerUpdateService {
  PendingTimerUpdateService({
    required PendingTimerUpdateDao dao,
    required SignalingService signaling,
    required SessionStore session,
    required CryptoService crypto,
  }) : _dao = dao,
       _signaling = signaling,
       _session = session,
       _crypto = crypto;

  final PendingTimerUpdateDao _dao;
  final SignalingService _signaling;
  final SessionStore _session;
  final CryptoService _crypto;

  Future<void> sendOrQueue({
    required String targetUserId,
    required String conversationId,
    required int durationMs,
  }) async {
    if (_session.userId == null) return;
    if (!await _send(targetUserId, conversationId, durationMs)) {
      await _dao.insert(
        PendingTimerUpdateEntity(
          id: '${DateTime.now().microsecondsSinceEpoch}-$targetUserId',
          conversationId: conversationId,
          targetUserId: targetUserId,
          duration: durationMs,
        ),
      );
    }
  }

  Future<int> flush() async {
    var sent = 0;
    for (final entry in await _dao.getAll()) {
      if (!await _send(
        entry.targetUserId,
        entry.conversationId,
        entry.duration,
      )) {
        break;
      }
      await _dao.deleteById(entry.id);
      sent++;
    }
    return sent;
  }

  Future<bool> _send(String target, String conversation, int duration) async {
    final senderId = _session.userId;
    if (senderId == null || !_signaling.currentStatus.isConnected) return false;
    return sendPrivateChatControl(
      crypto: _crypto,
      signaling: _signaling,
      control: DisappearingTimerSignal(
        senderId: senderId,
        recipientId: target,
        timestamp: DateTime.now(),
        durationMs: duration,
        conversationId: conversation,
      ),
    );
  }
}

class SenderKeyRotationService {
  /// [store] ve [random] BILEREK kaldirildi.
  ///
  /// Ikisi de yalniz ham rastgele anahtar ureten ve onu libsignal
  /// deposuna yazan eski dala hizmet ediyordu. O dal Megolm'un hic
  /// okumadigi bir yere yaziyordu; kaldirildi, bagimliliklari da gitti.
  SenderKeyRotationService({
    required SecureChatDatabase database,
    required CryptoService crypto,
    required SignalingService signaling,
    required SessionStore session,
  }) : _database = database,
       _crypto = crypto,
       _signaling = signaling,
       _session = session;

  final SecureChatDatabase _database;
  final CryptoService _crypto;
  final SignalingService _signaling;
  final SessionStore _session;

  Future<bool> rotateAll() async {
    var allSucceeded = true;
    for (final group in await _database.conversations.getAllGroups()) {
      if (!await rotate(group.id)) allSucceeded = false;
    }
    return allSucceeded;
  }

  Future<bool> rotate(String groupId) async {
    final senderId = _session.userId;
    final group = await _database.conversations.getById(groupId);
    if (senderId == null || group == null || !group.isGroup) return false;
    final members = _members(group.groupMembers, senderId);
    final stateKey = 'pending_sender_key_rotation:$groupId:$senderId';
    final existing = await _database.cryptoState.get(stateKey);
    final signalCrypto = _crypto;
    final pending = existing == null
        ? await _newPendingKey(signalCrypto, groupId, senderId)
        : _PendingSenderKey.decode(existing);
    await _database.cryptoState.put(stateKey, pending.encode());

    for (final member in members) {
      if (pending.delivered.contains(member)) continue;
      // Dagitim zarfi her iki uygulamada da `createSenderKeyDistribution`
      // ciktisi; ham anahtar gonderen bir yol YOK. Eskiden somut sinifa
      // bakan bir kosul vardi ve vodozemac devreye girdiginde ham rastgele
      // bir anahtari `SKDM:$groupId:...` olarak gonderiyordu — alici
      // tarafta import patliyor, hata yalniz diagnostics'e dusuyordu.
      final payload = utf8.decode(pending.key);
      try {
        final envelope = await _crypto.encryptDirect(
          recipientId: member,
          plaintext: payload,
        );
        await checkGroupRecipients(_crypto, groupId, senderId, [member]);
        final sent = await _signaling.send(
          EncryptedSignalMessage(
            senderId: senderId,
            recipientId: member,
            timestamp: DateTime.now(),
            envelope: envelope,
            suppressPush: true,
          ),
        );
        if (!sent) return false;
        pending.delivered.add(member);
        await _database.cryptoState.put(stateKey, pending.encode());
      } catch (_) {
        return false;
      }
    }
    await _database.cryptoState.delete(stateKey);
    return true;
  }

  Future<_PendingSenderKey> _newPendingKey(
    CryptoService crypto,
    String groupId,
    String senderId,
  ) async {
    // Yetenek somut sinif yerine arayuzle sorulur. Eski hali
    // `is SignalProtocolCryptoService` idi ve vodozemac devreye girdiginde
    // sessizce ham rastgele bir anahtar uretiyordu: gonderen tarafta
    // dagitilmamis bir Megolm anahtari, alici tarafta basarisiz import.
    if (crypto is! GroupCryptoService) {
      // Sessizce ise yaramaz bir anahtar uretmek yerine acikca basarisiz
      // olunur; bu yolun butun hatasi zaten sessiz kalmasiydi.
      throw StateError(
        'Grup gonderen anahtari rotasyonu grup kriptosu gerektirir',
      );
    }
    await crypto.resetLocalSenderKey(groupId, senderId);
    final distribution = await crypto.createSenderKeyDistribution(
      groupId: groupId,
      senderId: senderId,
    );
    return _PendingSenderKey(
      key: utf8.encode(distribution),
      delivered: <String>{},
    );
  }
}

class _PendingSenderKey {
  _PendingSenderKey({required this.key, required this.delivered});

  final List<int> key;
  final Set<String> delivered;

  String encode() =>
      jsonEncode({'key': base64Encode(key), 'delivered': delivered.toList()});

  factory _PendingSenderKey.decode(String raw) {
    final json = jsonDecode(raw) as Map<String, dynamic>;
    return _PendingSenderKey(
      key: base64Decode(json['key'] as String),
      delivered: (json['delivered'] as List<dynamic>? ?? const [])
          .whereType<String>()
          .toSet(),
    );
  }
}

List<String> _members(String? csv, String localUserId) => csv == null
    ? const []
    : csv
          .split(',')
          .map((member) => member.trim())
          .where((member) => member.isNotEmpty && member != localUserId)
          .toSet()
          .toList(growable: false);
