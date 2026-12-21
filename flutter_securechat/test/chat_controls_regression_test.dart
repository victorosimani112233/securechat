import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_securechat/src/app.dart';

import 'package:flutter/material.dart';
import 'package:flutter_securechat/src/chat/chat_activity_service.dart';
import 'package:flutter_securechat/src/chat/chat_info_service.dart';
import 'package:flutter_securechat/src/chat/message_forwarding_service.dart';
import 'package:flutter_securechat/src/chat/message_interaction_service.dart';
import 'package:flutter_securechat/src/chat/poll_service.dart';
import 'package:flutter_securechat/src/core/models.dart';
import 'package:flutter_securechat/src/domain/send_message_use_case.dart';
import 'package:flutter_securechat/src/features/chat/chat_screen.dart';
import 'package:flutter_securechat/src/features/calls/call_screen.dart';
import 'package:flutter_securechat/src/media/call_models.dart';
import 'package:flutter_securechat/src/l10n/generated/app_localizations.dart';
import 'package:flutter_securechat/src/calls/call_history_service.dart';
import 'package:flutter_securechat/src/media/call_manager.dart';
import 'package:flutter_securechat/src/media/file_transfer_manager.dart';
import 'package:flutter_securechat/src/media/local_file_actions.dart';
import 'package:flutter_securechat/src/media/media_attachment.dart';
import 'package:flutter_securechat/src/media/media_message_service.dart';
import 'package:flutter_securechat/src/media/voice_note_service.dart';
import 'package:flutter_securechat/src/services/app_container.dart';
import 'package:flutter_securechat/src/services/conversation_repository.dart';
import 'package:flutter_securechat/src/theme/secure_chat_theme.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/test_app_container.dart';

import 'package:flutter_securechat/src/features/calls/call_history_screen.dart';
import 'package:flutter_securechat/src/features/contacts/contacts_screen.dart';

void main() {
  testWidgets('launcher shortcuts open the requested page once after resume', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = createWidgetTestContainer();
    final messenger = tester.binding.defaultBinaryMessenger;
    const channel = MethodChannel('com.elcim/shortcuts');
    const shares = MethodChannel('com.elcim/share');
    final lookup = Completer<String?>();
    messenger.setMockMethodCallHandler(shares, (_) => lookup.future);
    addTearDown(() => messenger.setMockMethodCallHandler(shares, null));
    String? pending;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'consume');
      final action = pending;
      pending = null;
      return action;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(SecureChatFlutterApp(container: container));
    await tester.pumpAndSettle();
    for (final action in ['chat', 'calls']) {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      pending = action;
      await messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('available'),
        ),
        (_) {},
      );
      await tester.pump();
      final page = action == 'chat'
          ? find.byWidgetPredicate((w) => w is ContactsScreen && w.newChat)
          : find.byWidgetPredicate(
              (w) => w is CallHistoryScreen && !w.embedded,
            );
      expect(page, findsNothing);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      if (!lookup.isCompleted) lookup.complete(null);
      await tester.pumpAndSettle();
      expect(pending, isNull);
      expect(page, findsOneWidget, reason: action);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(page, findsNothing);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final submit in [false, true]) {
    testWidgets(
      'system share reaches the selected chat only on confirm: $submit',
      (tester) async {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        final root = Directory.systemTemp.createTempSync(
          'elcim-incoming-share-',
        );
        addTearDown(() => root.deleteSync(recursive: true));
        final batch = Directory('${root.path}/ready-test')..createSync();
        File('${batch.path}/0').writeAsStringSync('test document');
        File(
          '${batch.path}/items.json',
        ).writeAsStringSync('[{"name":"shared.pdf","mime":"application/pdf"}]');
        const channel = MethodChannel('com.elcim/share');
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(channel, (_) async => root.path);
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        final messages = _SharedMessages();
        final transfers = _FakeFileTransfers(initial: []);
        addTearDown(transfers.close);
        final container = createWidgetTestContainer(
          mediaRuntime: AppMediaRuntime(
            calls: _DummyCallManager(),
            callHistory: _DummyCallHistory(null),
            mediaSelection: _DummyMediaSelection(),
            mediaMessages: messages,
            fileTransfers: transfers,
            voiceNotes: _DummyVoiceNotes(),
            localFiles: _DummyLocalFiles(),
          ),
        );
        await tester.pumpWidget(SecureChatFlutterApp(container: container));
        await tester.pumpAndSettle();
        Future<void> pumpUntil(bool Function() done) async {
          for (var i = 0; i < 100 && !done(); i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 12)),
            );
            await tester.pumpAndSettle();
          }
        }

        final target = find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Ayse Demir'),
        );
        await pumpUntil(() => target.evaluate().isNotEmpty);
        expect(target, findsOneWidget);
        await tester.tap(target);
        await pumpUntil(
          () => find.byKey(const Key('media-send')).evaluate().isNotEmpty,
        );
        expect(find.byKey(const Key('media-send')), findsOneWidget);
        expect(messages.sent, isEmpty);
        if (submit) {
          await tester.tap(find.byKey(const Key('media-send')));
        } else {
          await tester.binding.handlePopRoute();
        }
        await pumpUntil(() => !batch.existsSync());
        expect(messages.sent, submit ? ['peer-ayse/shared.pdf'] : isEmpty);
        expect(batch.existsSync(), isFalse);
        if (submit) {
          // A second Android intent can arrive while the first chat is still open.
          final next = Directory('${root.path}/ready-second')..createSync();
          File('${next.path}/0').writeAsStringSync('second document');
          File('${next.path}/items.json').writeAsStringSync(
            '[{"name":"second.pdf","mime":"application/pdf"}]',
          );
          await messenger.handlePlatformMessage(
            channel.name,
            const StandardMethodCodec().encodeMethodCall(
              const MethodCall('ready'),
            ),
            (_) {},
          );
          await pumpUntil(() => target.evaluate().isNotEmpty);
          expect(target, findsOneWidget);
          await tester.binding.handlePopRoute();
          await pumpUntil(() => !next.existsSync());
          expect(next.existsSync(), isFalse);
          expect(messages.sent, ['peer-ayse/shared.pdf']);
        }
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
      },
    );
  }

  for (final outcome in [
    SendMessageOutcome.sent,
    SendMessageOutcome.deliveryFailed,
  ]) {
    testWidgets('poll composer only shows feedback on failure: $outcome', (
      tester,
    ) async {
      final polls = _Polls(outcome);
      await _open(tester, polls: polls);
      await tester.tap(find.byIcon(Icons.attach_file));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Anket'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('poll-question')), 'Oylama');
      await tester.enterText(
        find.byKey(const Key('poll-create-option-0')),
        'A',
      );
      await tester.enterText(
        find.byKey(const Key('poll-create-option-1')),
        'B',
      );
      await tester.pump();
      final create = find.widgetWithText(FilledButton, 'Oluştur');
      await tester.ensureVisible(create);
      await tester.tap(create);
      await tester.pumpAndSettle();
      expect(polls.created?.question, 'Oylama');
      expect(find.byKey(const Key('poll-question')), findsNothing);
      expect(
        find.byType(SnackBar),
        outcome == SendMessageOutcome.sent ? findsNothing : findsOneWidget,
      );
    });
  }
  testWidgets(
    'quick reactions preserve white heart without an emoji keyboard',
    (tester) async {
      final interactions = _Interactions();
      await _open(tester, interactions: interactions);
      await tester.longPress(find.text('Message 0'));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.add_reaction_outlined), findsNothing);
      expect(find.byKey(const ValueKey('reaction-emoji-input')), findsNothing);
      for (final emoji in allowedMessageReactions) {
        expect(find.byKey(ValueKey('message-reaction-$emoji')), findsOneWidget);
      }
      await tester.tap(find.byKey(const ValueKey('message-reaction-🤍')));
      await tester.pumpAndSettle();
      expect(interactions.reactions, [('m0', '🤍')]);
      expect(tester.testTextInput.isVisible, isFalse);
    },
  );

  testWidgets('a group member can jump to a pin but cannot change it', (
    tester,
  ) async {
    await _open(tester, group: true, groupAdmins: ['peer'], pinned: true);
    expect(find.byKey(const ValueKey('chat-pinned-message')), findsOneWidget);
    expect(find.byTooltip('Sabitlemeyi kaldır'), findsNothing);
    await tester.longPress(find.text('Message 0').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('message-action-pin')), findsNothing);
  });

  for (final group in [false, true]) {
    testWidgets('reaction counts only appear in groups, group=$group', (
      tester,
    ) async {
      await _open(tester, group: group, reactions: '{"🤍":["me","peer"]}');
      expect(find.text(group ? '🤍 2' : '🤍'), findsOneWidget);
      expect(find.text(group ? '🤍' : '🤍 2'), findsNothing);
    });

    testWidgets(
      'pin is visible above reply and acts on the selected message, group=$group',
      (tester) async {
        final interactions = _Interactions();
        await _open(tester, group: group, count: 2, interactions: interactions);
        await tester.longPress(find.text('Message 1'));
        await tester.pumpAndSettle();
        final pin = find.text('Mesajı sabitle');
        expect(pin.hitTestable(), findsOneWidget);
        expect(
          tester.getTopLeft(pin).dy,
          lessThan(tester.getTopLeft(find.byIcon(Icons.reply)).dy),
        );
        await tester.tap(pin);
        await tester.pumpAndSettle();
        expect(interactions.pins, [('m1', true)]);
      },
    );

    testWidgets(
      'a pinned bubble has an indicator and banner unpins it, group=$group',
      (tester) async {
        final interactions = _Interactions();
        await _open(
          tester,
          group: group,
          pinned: true,
          interactions: interactions,
        );
        expect(find.byIcon(Icons.push_pin_rounded), findsOneWidget);
        await tester.tap(find.byTooltip('Sabitlemeyi kaldır'));
        await tester.pumpAndSettle();
        expect(interactions.pins, [('m0', false)]);
      },
    );

    testWidgets('existing pin hides another pin action, group=$group', (
      tester,
    ) async {
      await _open(tester, group: group, pinned: true, count: 2);
      await tester.longPress(find.text('Message 1'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('message-action-pin')), findsNothing);
      Navigator.of(
        tester.element(find.byKey(const ValueKey('message-action-list'))),
      ).pop();
      await tester.pumpAndSettle();
      await tester.longPress(find.text('Message 0').last);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('message-action-pin')), findsOneWidget);
      expect(find.text('Sabitlemeyi kaldır'), findsOneWidget);
    });
  }

  for (final method in ['button', 'outside', 'drag']) {
    testWidgets('iOS composer dismisses by $method without losing draft', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      await _open(tester, count: 30, platform: TargetPlatform.iOS);
      final composer = find.byKey(const ValueKey('chat-message-composer'));
      await tester.enterText(composer, 'Draft stays here');
      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      await tester.pumpAndSettle();
      final editable = tester.widget<EditableText>(
        find.byType(EditableText).last,
      );
      expect(editable.focusNode.hasFocus, isTrue);
      expect(
        find.byKey(const ValueKey('chat-dismiss-keyboard')),
        findsOneWidget,
      );
      if (method == 'button') {
        await tester.tap(find.byKey(const ValueKey('chat-dismiss-keyboard')));
      } else if (method == 'outside') {
        await tester.tapAt(
          tester.getTopLeft(find.byKey(const ValueKey('chat-message-list'))) +
              const Offset(5, 5),
        );
      } else {
        await tester.drag(
          find.byKey(const ValueKey('chat-message-list')),
          const Offset(0, 90),
        );
      }
      await tester.pumpAndSettle();
      expect(editable.focusNode.hasFocus, isFalse);
      expect(tester.testTextInput.isVisible, isFalse);
      expect(
        tester.widget<TextField>(composer).controller!.text,
        'Draft stays here',
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'forwarding closes dialog and selection bar immediately while upload runs',
    (tester) async {
      final pendingForward = Completer<List<ForwardMessageOutcome>>();
      final forwardService = _ForwardService(pendingForward.future);
      await _open(tester, forwardService: forwardService);

      await tester.longPress(find.text('Message 0'));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.forward_outlined));
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.send_outlined), findsOneWidget);
      await tester.tap(find.byIcon(Icons.send_outlined));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('forward-conversation-search')),
        findsOneWidget,
      );
      await tester.tap(find.text('Test conversation').last);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('forward-conversation-search')),
        findsNothing,
      );
      expect(find.byIcon(Icons.send_outlined), findsNothing);
      expect(forwardService.calls, 1);

      pendingForward.complete(const [ForwardMessageOutcome.sent]);
      await tester.pumpAndSettle();
      expect(forwardService.calls, 1);
      expect(find.text('1 mesaj iletildi.'), findsOneWidget);
    },
  );

  testWidgets(
    'opening chat and jumping down reach calls after the last message',
    (tester) async {
      final calls = [for (var i = 0; i < 16; i++) _call(i, CallType.voice)];
      await _open(tester, count: 40, callHistory: Stream.value(calls));
      final list = find.byKey(const ValueKey('chat-message-list'));
      final position = tester
          .widget<CustomScrollView>(list)
          .controller!
          .position;
      final last = find.byKey(const ValueKey('chat-call-call-15'));
      void expectAtEnd() {
        expect(
          position.extentAfter,
          lessThan(1),
          reason: 'Trailing space after the viewport',
        );
        expect(last, findsOneWidget);
        expect(
          tester.getTopLeft(last).dy,
          greaterThanOrEqualTo(tester.getTopLeft(list).dy),
        );
        expect(
          tester.getBottomLeft(last).dy,
          lessThanOrEqualTo(tester.getBottomLeft(list).dy),
        );
      }

      expectAtEnd();
      await tester.drag(list, const Offset(0, 1000));
      await tester.pumpAndSettle();
      expect(position.extentAfter, greaterThan(100));
      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();
      expectAtEnd();
      await tester.drag(list, const Offset(0, 1000));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('chat-message-composer')));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      expectAtEnd();
    },
  );

  testWidgets(
    'a late call snapshot follows the timeline only while reading the end',
    (tester) async {
      final stream = StreamController<List<CallHistoryEntry>>.broadcast();
      addTearDown(stream.close);
      final calls = [for (var i = 0; i < 10; i++) _call(i, CallType.voice)];
      await _open(tester, count: 40, callHistory: stream.stream);
      expect(find.text('Message 39'), findsOneWidget);
      stream.add(calls);
      await tester.pumpAndSettle();
      final list = find.byKey(const ValueKey('chat-message-list'));
      final position = tester
          .widget<CustomScrollView>(list)
          .controller!
          .position;
      expect(position.extentAfter, lessThan(1));
      expect(find.byKey(const ValueKey('chat-call-call-9')), findsOneWidget);
      await tester.drag(list, const Offset(0, 1000));
      await tester.pumpAndSettle();
      final readingAt = position.pixels;
      stream.add([...calls.skip(1), _call(10, CallType.video)]);
      await tester.pumpAndSettle();
      expect(position.pixels, closeTo(readingAt, 1));
      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();
      expect(position.extentAfter, lessThan(1));
      expect(find.byKey(const ValueKey('chat-call-call-10')), findsOneWidget);
    },
  );

  testWidgets('a missed call in a group the user left cannot be returned', (
    tester,
  ) async {
    await _open(
      tester,
      count: 0,
      group: true,
      groupMembers: const ['peer'],
      callHistory: Stream.value([_call(0, CallType.voice)]),
    );
    final button = tester.widget<IconButton>(
      find.widgetWithIcon(IconButton, Icons.phone_callback_outlined),
    );
    expect(button.onPressed, isNull);
  });

  for (final type in [CallType.voice, CallType.video]) {
    testWidgets(
      'a missed ${type.name} call can be returned from a calls-only chat',
      (tester) async {
        final group = type == CallType.video;
        CallRouteArguments? started;
        await _open(
          tester,
          count: 0,
          group: group,
          callHistory: Stream.value([
            _call(0, type, status: CallHistoryStatus.completed),
            _call(1, type, direction: CallDirection.outgoing),
            _call(2, type),
          ]),
          onCallStart: (args) => started = args,
        );
        final callback = find.byTooltip('Geri ara');
        expect(callback, findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('chat-call-call-2')),
            matching: callback,
          ),
          findsOneWidget,
        );
        await tester.tap(callback);
        await tester.pumpAndSettle();
        expect(started?.peerId, group ? 'group' : 'peer');
        expect(started?.callType, type);
        expect(started?.isGroupCall, group);
      },
    );
  }

  testWidgets(
    'incoming file download shows circular progress immediately when opening chat and clears on completion',
    (tester) async {
      final transfers = _FakeFileTransfers(
        initial: const [
          TransferProgress(
            transferId: 'bp-1',
            chunksTransferred: 0,
            totalChunks: 1,
            bytesTransferred: 50,
            totalBytes: 100,
            incoming: true,
            conversationId: 'peer',
            fileName: 'elcim.apk',
          ),
        ],
      );
      addTearDown(transfers.close);
      await _open(tester, fileTransfers: transfers);

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('elcim.apk'), findsOneWidget);
      expect(find.text('Dosya indiriliyor… 50%'), findsOneWidget);

      transfers.emit(const []);
      await tester.pumpAndSettle();
      expect(find.byType(CircularProgressIndicator), findsNothing);
    },
  );
}

CallHistoryEntry _call(
  int i,
  CallType type, {
  CallHistoryStatus status = CallHistoryStatus.missed,
  CallDirection direction = CallDirection.incoming,
}) => CallHistoryEntry(
  id: 'call-$i',
  peerId: 'peer',
  peerName: 'Test conversation',
  callType: type,
  direction: direction,
  status: status,
  timestamp: DateTime.now().add(Duration(minutes: i)),
  duration: Duration.zero,
);

Future<void> _open(
  WidgetTester tester, {
  bool group = false,
  List<String>? groupMembers,
  List<String>? groupAdmins,
  bool pinned = false,
  String? reactions,
  int count = 1,
  TargetPlatform platform = TargetPlatform.android,
  _Interactions? interactions,
  _Polls? polls,
  _ForwardService? forwardService,
  _FakeFileTransfers? fileTransfers,
  Stream<List<CallHistoryEntry>>? callHistory,
  ValueChanged<CallRouteArguments>? onCallStart,
}) async {
  final base = createWidgetTestContainer();
  final conversation = Conversation(
    id: group ? 'group' : 'peer',
    peerId: group ? 'group' : 'peer',
    peerName: 'Test conversation',
    peerPhone: '',
    isGroup: group,
    groupMembers: groupMembers ?? (group ? ['me', 'peer'] : []),
    groupAdmins: groupAdmins ?? (group ? ['me'] : []),
  );
  final repository = InMemoryConversationRepository(
    conversations: [conversation],
    messages: {
      conversation.id: [
        for (var i = 0; i < count; i++)
          LocalMessage(
            id: 'm$i',
            conversationId: conversation.id,
            peerId: conversation.peerId,
            senderId: 'peer',
            content: 'Message $i',
            contentType: MessageContentType.text,
            timestamp: DateTime.now().subtract(Duration(minutes: count - i)),
            status: MessageStatus.delivered,
            isOutgoing: false,
            isPinned: pinned && i == 0,
            reactions: i == 0 ? reactions : null,
          ),
      ],
    },
  );
  final transfers = fileTransfers ?? _FakeFileTransfers(initial: []);
  if (fileTransfers == null) addTearDown(transfers.close);
  final container = AppContainer.testing(
    session: base.session,
    conversations: repository,
    crypto: base.crypto,
    signaling: base.signaling,
    chatAccessRuntime: base.chatAccessRuntime,
    callReadinessRuntime: base.callReadinessRuntime,
    forwardRuntime: forwardService == null
        ? null
        : AppForwardRuntime(service: forwardService),
    mediaRuntime: fileTransfers == null && callHistory == null
        ? null
        : AppMediaRuntime(
            calls: _DummyCallManager(),
            fileTransfers: transfers,
            callHistory: _DummyCallHistory(callHistory),
            mediaSelection: _DummyMediaSelection(),
            mediaMessages: _DummyMediaMessages(),
            voiceNotes: _DummyVoiceNotes(),
            localFiles: _DummyLocalFiles(),
          ),
    chatInfoRuntime: interactions == null && polls == null
        ? null
        : AppChatInfoRuntime(
            service: _Info(),
            polls: polls ?? _Polls(),
            interactions: interactions ?? _Interactions(),
            activity: _Activity(),
          ),
  );
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox());
  });
  await tester.pumpWidget(
    AppContainerScope(
      container: container,
      child: MaterialApp(
        theme: SecureChatTheme.light().copyWith(platform: platform),
        locale: const Locale('tr'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        routes: {
          '/calls': (context) {
            onCallStart?.call(
              ModalRoute.of(context)!.settings.arguments as CallRouteArguments,
            );
            return const Scaffold();
          },
        },
        onGenerateRoute: (_) => MaterialPageRoute<void>(
          settings: RouteSettings(arguments: conversation),
          builder: (_) => const ChatScreen(),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

class _Interactions implements MessageInteractionService {
  final pins = <(String, bool)>[];

  @override
  Future<bool> setPinned(String id, bool value) async {
    pins.add((id, value));
    return true;
  }

  final reactions = <(String, String)>[];
  @override
  Future<bool> toggleReaction(String messageId, String emoji) async {
    reactions.add((messageId, emoji));
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Info implements ChatInfoService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Polls implements PollService {
  _Polls([this.outcome = SendMessageOutcome.sent]);

  final SendMessageOutcome outcome;
  PollData? created;

  @override
  Future<SendMessageOutcome> create(
    String conversationId,
    PollData poll,
  ) async {
    created = poll;
    return outcome;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Activity implements ChatActivityService {
  @override
  Future<void> stopTyping() async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ForwardService implements MessageForwardingService {
  _ForwardService(this.result);
  final Future<List<ForwardMessageOutcome>> result;
  int calls = 0;

  @override
  Future<List<ForwardMessageOutcome>> forwardAll({
    required Iterable<LocalMessage> sources,
    required Conversation target,
  }) {
    calls++;
    return result;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeFileTransfers implements FileTransferManager {
  _FakeFileTransfers({required List<TransferProgress> initial})
    : _current = initial;

  List<TransferProgress> _current;
  final _controller = StreamController<List<TransferProgress>>.broadcast();

  void emit(List<TransferProgress> next) {
    _current = next;
    _controller.add(next);
  }

  Future<void> close() => _controller.close();

  @override
  List<TransferProgress> activeTransfersFor(String conversationId) => _current
      .where((item) => item.conversationId == conversationId)
      .toList(growable: false);

  @override
  Stream<List<TransferProgress>> watchActiveTransfers(String conversationId) =>
      _controller.stream.map(
        (items) => items
            .where((item) => item.conversationId == conversationId)
            .toList(growable: false),
      );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _DummyCallManager implements CallManager {
  @override
  Stream<void> get openRequests => const Stream.empty();
  @override
  Stream<CallSession?> get sessions => const Stream.empty();
  @override
  CallSession? get currentSession => null;
  @override
  Future<ActiveGroupCall?> activeGroupCall(String groupId) async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _DummyCallHistory implements CallHistoryService {
  _DummyCallHistory(this.calls);
  @override
  Stream<int> watchUnseenMissedCount() => Stream.value(0);
  @override
  Stream<List<CallHistoryEntry>> watchAll() => Stream.value(const []);
  final Stream<List<CallHistoryEntry>>? calls;

  @override
  Stream<List<CallHistoryEntry>> watchPeer(String peerId) =>
      calls ?? Stream.value(const []);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _DummyMediaSelection implements MediaSelectionService {
  @override
  Future<List<MediaAttachment>> recoverLostSelection() async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _DummyMediaMessages implements MediaMessageService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _DummyVoiceNotes implements VoiceNoteRecorder {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _DummyLocalFiles implements LocalFileActions {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SharedMessages extends _DummyMediaMessages {
  final sent = <String>[];
  @override
  Future<List<MediaSendOutcome>> send({
    required String conversationId,
    required String recipientId,
    required List<MediaAttachment> attachments,
    required bool isGroup,
    required List<String> groupMembers,
    String? caption,
    bool isViewOnce = false,
    VoiceNoteMetadata? voiceNote,
  }) async {
    for (final attachment in attachments) {
      expect(File(attachment.path).readAsStringSync(), 'test document');
      sent.add('$recipientId/${attachment.fileName}');
    }
    return [];
  }
}
