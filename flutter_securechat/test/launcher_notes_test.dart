import 'dart:io';
import 'package:flutter_securechat/src/calls/call_readiness_service.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_securechat/src/app.dart';
import 'package:flutter_securechat/src/domain/send_message_use_case.dart';
import 'package:flutter_securechat/src/security/chat_access_service.dart';
import 'package:flutter_securechat/src/services/app_container.dart';
import 'package:flutter_securechat/src/services/conversation_repository.dart';
import 'package:flutter_securechat/src/services/crypto_service.dart';
import 'package:flutter_securechat/src/services/signaling_service.dart';
import 'package:flutter_securechat/src/storage/secure_chat_database.dart';

import 'support/test_app_container.dart';

class _Denied implements DeviceOwnerAuthenticator {
  int attempts = 0;
  @override
  Future<bool> authenticate(String title) async {
    attempts++;
    return false;
  }
}

void main() {
  testWidgets(
    'launcher notes require authentication before exposing an existing locked chat',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final root = Directory.systemTemp.createTempSync('elcim-launcher-');
      addTearDown(() => root.deleteSync(recursive: true));
      final crypto = LocalAeadCryptoService(SecretKey(List.filled(32, 7)));
      final session = createLoggedInTestSession();
      final signaling = InMemorySignalingService();
      addTearDown(signaling.dispose);
      final db = (await tester.runAsync(
        () => SecureChatDatabase.open(
          file: File('${root.path}/db'),
          crypto: crypto,
        ),
      ))!;
      addTearDown(db.close);
      final sender = SendMessageUseCase(
        database: db,
        signaling: signaling,
        session: session,
        crypto: crypto,
      );
      final repo = StorageConversationRepository(
        db,
        sender: sender,
        session: session,
      );
      await tester.runAsync(() async {
        final notes = await repo.personalNotes('Notes');
        await sender(
          SendMessageRequest(
            conversationId: notes.id,
            content: 'hidden content',
          ),
        );
        await db.conversations.updateLocked(notes.id, true);
      });
      final auth = _Denied();
      final app = AppContainer.testing(
        session: session,
        conversations: repo,
        crypto: crypto,
        signaling: signaling,
        callReadinessRuntime: const AppCallReadinessRuntime(
          service: CallReadinessService(
            platform: NotApplicableCallReadinessPlatform(),
          ),
        ),
        chatAccessRuntime: AppChatAccessRuntime(
          service: ChatAccessService(authenticator: auth),
        ),
      );
      const channel = MethodChannel('com.elcim/shortcuts');
      const share = MethodChannel('com.elcim/share');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => 'notes');
      messenger.setMockMethodCallHandler(share, (_) async => null);
      addTearDown(() {
        messenger.setMockMethodCallHandler(channel, null);
        messenger.setMockMethodCallHandler(share, null);
      });
      await tester.pumpWidget(SecureChatFlutterApp(container: app));
      await messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('available'),
        ),
        (_) {},
      );
      await tester.pumpAndSettle();
      expect(auth.attempts, 1);
      expect(find.byKey(const ValueKey('chat-unlock-action')), findsOneWidget);
      expect(find.text('hidden content'), findsNothing);
      expect(signaling.sentMessages, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
