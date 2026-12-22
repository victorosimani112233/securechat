// Run explicitly with flutter test test/store_assets/render.dart.
// Real Flutter routes, in-memory sample records, no network or device data.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import '../support/test_app_container.dart';
import 'package:flutter_securechat/src/chat/poll_service.dart';
import 'package:flutter_securechat/src/core/models.dart';
import 'package:flutter_securechat/src/features/chat/chat_screen.dart';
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
import 'package:flutter_securechat/src/contacts/contact_service.dart';
import 'package:flutter_securechat/src/groups/group_management_service.dart';
import 'package:flutter_securechat/src/widgets/main_shell.dart';

const keys = [
  'chats',
  'pin',
  'calls',
  'poll',
  'files',
  'timer',
  'event',
  'notes',
];
const modes = [false, true, false, false, true, false, true, false];

class _Group implements GroupManagementService {
  _Group(this.people);
  final List<String> people;
  @override
  Stream<Map<String, ContactIdentity>> watchMemberIdentities(String groupId) =>
      Stream.value({
        for (final i in [0, 2, 4, 6, 7])
          'p$i': ContactIdentity(displayName: people[i], phoneNumber: ''),
      });
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _History implements CallHistoryService {
  _History(this.rows);
  final List<CallHistoryEntry> rows;
  @override
  Stream<int> watchUnseenMissedCount() => Stream.value(0);
  @override
  Stream<List<CallHistoryEntry>> watchAll() => Stream.value(rows);
  @override
  Stream<List<CallHistoryEntry>> watchPeer(String peerId) => Stream.value([]);
  @override
  Future<void> markSeen(Iterable<String> ids) async {}
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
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

class _Examples {
  _Examples(this.lang, this.copy, this.page);
  final String lang;
  final int page;
  final Map<String, dynamic> copy;
  List<String> words(String k) => List<String>.from(copy[k]);
  late final names = words('people');
  final today = DateTime.now();
  late final now = DateTime(today.year, today.month, today.day, 10, 24);
  late final chats = [
    for (int i = 0; i < names.length; i++)
      Conversation(
        id: 'p$i',
        peerId: 'p$i',
        peerName: names[i],
        peerPhone: '',
        isGroup: i == 1 || i == 5,
        groupMembers: const ['me', 'p0', 'p2', 'p4', 'p6', 'p7'],
        groupAdmins: const ['p2'],
        lastMessage: words('last')[i],
        lastMessageTimestamp: now.subtract(
          Duration(minutes: [2, 8, 13, 35, 53, 70, 95, 115, 128][i]),
        ),
        unreadCount: [2, 0, 1, 0, 0, 3, 0, 0, 0][i],
        isFavorite: i == 0 || i == 3,
        isPinned: i == 0,
        isMuted: i == 3,
        lastMessageOutgoing: i == 1 || i == 4,
        lastMessageStatus: MessageStatus.read,
      ),
    Conversation(
      id: personalNotesId('me'),
      peerId: 'me',
      peerName: lookupAppLocalizations(Locale(lang)).personal_notes,
      peerPhone: '',
    ),
  ];
  Conversation get current => chats[[0, 0, 2, 1, 2, 0, 5, 9][page]];
  List<LocalMessage> messages() {
    final key = [
      'chat',
      'chat',
      'chat',
      'poll',
      'file',
      'chat',
      'event',
      'notes',
    ][page];
    final parts = words(key);
    final poll = page == 3 || page == 6;
    if (page == 6) parts.removeRange(0, 2);
    final q = page == 3 ? 2 : 1;
    final ids = switch (page) {
      3 => [0, 2, -1, 4],
      6 => [-1, 2, 4],
      4 => [-1, 2, 2, 2, 2, -1, 2],
      7 => List.filled(7, -1),
      _ => [0, -1, 0, -1, 0, -1],
    };
    return [
      for (int i = 0; i < ids.length; i++)
        () {
          final item = poll && i == q;
          final file = page == 4 && [2, 3].contains(i) || page == 7 && i == 4;
          final out = ids[i] == -1;
          final index = poll && i > q ? i + 3 : i;
          final pin = page == 1 && i == 2;
          final text = item
              ? PollData(
                  question: parts[q],
                  options: parts.sublist(q + 1, q + 4),
                  singleChoice: true,
                  votes: const {
                    0: ['me', 'p0', 'p4'],
                    1: ['p6'],
                    2: ['p2', 'p7'],
                  },
                  eventAt: page == 6
                      ? now
                            .add(const Duration(days: 3))
                            .copyWith(hour: 16, minute: 0)
                      : null,
                ).encode()
              : file
              ? LocalMessage.buildFileContent(
                  fileName: parts[index],
                  mimeType: 'application/pdf',
                  fileSize: i == 2 ? 1325840 : 435600,
                )
              : parts[index];
          return LocalMessage(
            id: 'sample$i',
            conversationId: current.id,
            peerId: current.peerId,
            senderId: out ? 'me' : 'p${ids[i]}',
            content: text,
            contentType: item
                ? MessageContentType.poll
                : file
                ? MessageContentType.file
                : MessageContentType.text,
            timestamp: now.subtract(Duration(minutes: ids.length * 2 - i * 2)),
            status: MessageStatus.read,
            isOutgoing: out,
            isPinned: pin,
            pinnedAt: pin ? now : null,
            isStarred: page == 7 && i == 0,
            replyToId: page == 1 && i == 5 ? 'sample2' : null,
          );
        }(),
    ];
  }

  Future<AppContainer> container() async {
    final b = createWidgetTestContainer();
    b.session.languagePreference = lang;
    await b.signaling.connect(
      userId: 'me',
      url: 'ws://example.invalid',
      accessToken: 'sample',
    );
    final transfers = _FakeFileTransfers(initial: []);
    addTearDown(transfers.close);
    return AppContainer.testing(
      session: b.session,
      crypto: b.crypto,
      signaling: b.signaling,
      conversations: InMemoryConversationRepository(
        conversations: chats,
        messages: {current.id: messages()},
      ),
      chatAccessRuntime: b.chatAccessRuntime,
      callReadinessRuntime: b.callReadinessRuntime,
      groupRuntime: AppGroupRuntime(service: _Group(names)),
      mediaRuntime: AppMediaRuntime(
        calls: _DummyCallManager(),
        fileTransfers: transfers,
        callHistory: _History([
          for (final i in [2, 0, 4, 6, 7, 8])
            CallHistoryEntry(
              id: 'c$i',
              peerId: 'p$i',
              peerName: names[i],
              callType: i == 0 || i == 6 ? CallType.video : CallType.voice,
              direction: i == 0 || i == 4 || i == 7
                  ? CallDirection.outgoing
                  : CallDirection.incoming,
              status: i == 2
                  ? CallHistoryStatus.missed
                  : CallHistoryStatus.completed,
              timestamp: now.subtract(
                Duration(minutes: [33, 0, 7, 0, 82, 0, 126, 185, 232][i]),
              ),
              duration: i == 2
                  ? Duration.zero
                  : Duration(minutes: i + 2, seconds: i * 5 + 4),
            ),
        ]),
        mediaSelection: _DummyMediaSelection(),
        mediaMessages: _DummyMediaMessages(),
        voiceNotes: _DummyVoiceNotes(),
        localFiles: _DummyLocalFiles(),
      ),
    );
  }
}

class _Orbit extends CustomPainter {
  const _Orbit(this.light);
  final bool light;
  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    for (int i = 0; i < 11; i++) {
      pen.color = (light ? const Color(0xff5795EF) : const Color(0xff8FE6FF))
          .withValues(alpha: .21 - i * .011);
      canvas.drawCircle(Offset(size.width + 62, 65), 116 + i * 9, pen);
      canvas.drawCircle(Offset(-60, size.height - 50), 125 + i * 10, pen);
    }
  }

  @override
  bool shouldRepaint(_Orbit old) => old.light != light;
}

Widget _poster(_Examples sample, AppContainer container) {
  final page = sample.page;
  final dark = modes[page];
  final rtl = sample.lang == 'ar';
  final light = [1, 4, 6].contains(page);
  final lines = sample.words('head')[page].split('|');
  final accent = light ? const Color(0xff1456C9) : const Color(0xff73E8FF);
  final ink = light ? const Color(0xff10204B) : Colors.white;
  final bg = light
      ? [const Color(0xffEFF8FF), const Color(0xffA2CFFD)]
      : [
          const Color(0xff0C1945),
          const Color(0xff123AA6),
          const Color(0xff246BE2),
        ];
  final width = 402.0;
  const size = Size(390, 744);
  return Directionality(
    textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
    child: DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: bg,
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: CustomPaint(
        painter: _Orbit(light),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(26, 22, 26, 0),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(7),
                    child: RawImage(image: logo, width: 30, height: 30),
                  ),
                  const SizedBox(width: 7),
                  Text(
                    'ELÇİM',
                    style: TextStyle(
                      fontFamily: 'Inter',
                      fontWeight: FontWeight.w700,
                      fontSize: 15,
                      letterSpacing: 2,
                      color: ink,
                    ),
                  ),
                  const Spacer(),
                  for (int i = 0; i < 8; i++)
                    Container(
                      margin: const EdgeInsets.symmetric(horizontal: 2),
                      height: 4,
                      width: i == page ? 16 : 4,
                      decoration: BoxDecoration(
                        color: i == page ? accent : ink.withValues(alpha: .25),
                        borderRadius: BorderRadius.circular(9),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 25),
              child: SizedBox(
                height: 94,
                width: width - 50,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: AlignmentDirectional.centerStart,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (int i = 0; i < 2; i++)
                        Text(
                          lines[i],
                          style: TextStyle(
                            fontFamily: rtl ? 'Arabic' : 'Inter',
                            fontWeight: FontWeight.w700,
                            fontSize: rtl ? 36 : 40,
                            height: rtl ? 1.26 : 1.07,
                            letterSpacing: rtl ? 0 : -1.55,
                            color: i == 0 ? ink : accent,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 18),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(0, 0, 0, 22),
                child: FittedBox(
                  fit: BoxFit.contain,
                  child: Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: light ? 0.8 : 0.55),
                      borderRadius: BorderRadius.circular(32),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x44102253),
                          offset: Offset(0, 14),
                          blurRadius: 28,
                        ),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(28),
                      child: SizedBox.fromSize(
                        size: size,
                        child: AppContainerScope(
                          container: container,
                          child: MaterialApp(
                            debugShowCheckedModeBanner: false,
                            locale: Locale(sample.lang),
                            localizationsDelegates:
                                AppLocalizations.localizationsDelegates,
                            supportedLocales: AppLocalizations.supportedLocales,
                            builder: (ctx, child) => MediaQuery(
                              data: const MediaQueryData(
                                size: size,
                                devicePixelRatio: 3,
                                alwaysUse24HourFormat: true,
                              ),
                              child: child!,
                            ),
                            theme:
                                (dark
                                        ? SecureChatTheme.dark()
                                        : SecureChatTheme.light())
                                    .copyWith(platform: TargetPlatform.iOS),
                            onGenerateRoute: (_) => PageRouteBuilder<void>(
                              settings: RouteSettings(
                                arguments: sample.current,
                              ),
                              pageBuilder: (ctx, a, b) => page == 0 || page == 2
                                  ? const MainShell()
                                  : const ChatScreen(),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

late final ui.Image logo;
Future<void> _fonts() async {
  final codec = await ui.instantiateImageCodec(
    File('assets/images/splash_logo.png').readAsBytesSync(),
  );
  logo = (await codec.getNextFrame()).image;
  codec.dispose();
  final arabic = Platform.environment['LANGS'] == 'ar';
  for (final kv in {
    'MaterialIcons': ['fonts/MaterialIcons-Regular.otf'],
    'Inter': [
      'regular',
      'medium',
      'semibold',
      'bold',
    ].map((w) => 'assets/fonts/inter_$w.ttf'),
    'SpaceGrotesk': [
      'assets/fonts/space_grotesk_semibold.ttf',
      'assets/fonts/space_grotesk_bold.ttf',
    ],
    'JetBrainsMono': ['assets/fonts/jetbrains_mono_regular.ttf'],
  }.entries) {
    final loader = FontLoader(kv.key);
    if (arabic && kv.key != 'MaterialIcons') {
      // Flutter's test font fallback (Ahem) doesn't include Arabic.
      for (final weight in ['', '-Bold']) {
        final data = File(
          '/usr/share/fonts/truetype/dejavu/DejaVuSans$weight.ttf',
        ).readAsBytesSync();
        loader.addFont(Future.value(ByteData.sublistView(data)));
      }
    } else {
      for (final path in kv.value) {
        loader.addFont(rootBundle.load(path));
      }
    }
    await loader.load();
  }
  if (arabic) {
    final loader = FontLoader('Arabic');
    final data = File(
      '/usr/share/fonts/truetype/noto/NotoSansArabic-Bold.ttf',
    ).readAsBytesSync();
    loader.addFont(Future.value(ByteData.sublistView(data)));
    await loader.load();
  }
}

void main() {
  final data = jsonDecode(
    File('test/store_assets/copy.json').readAsStringSync(),
  );
  final languages = (Platform.environment['LANGS'] ?? 'tr,en,de').split(',');
  final sizes = (Platform.environment['SIZES'] ?? '1206,1320')
      .split(',')
      .map(int.parse);
  final pages = (Platform.environment['PAGES'] ?? '1,2,3,4,5,6,7,8')
      .split(',')
      .map(int.parse);
  setUpAll(_fonts);
  for (final language in languages) {
    for (final w in sizes) {
      final h = w == 1206 ? 2622 : 2868;
      for (final n in pages) {
        testWidgets('$language $w $n', (tester) async {
          debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
          addTearDown(() {
            debugDefaultTargetPlatformOverride = null;
          });
          final bridge =
              TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
          bridge.setMockMethodCallHandler(
            const MethodChannel('com.securechat/native'),
            (c) async => c.method == 'acquireChatCaptureCover' ? true : null,
          );
          final page = n - 1;
          final fixture = _Examples(language, data[language], page);
          final app = await fixture.container();
          final scale = w / 402;
          tester.view.physicalSize = Size(w.toDouble(), h.toDouble());
          tester.view.devicePixelRatio = scale;
          final key = GlobalKey();
          await tester.pumpWidget(
            RepaintBoundary(key: key, child: _poster(fixture, app)),
          );
          Future<void> settle() async {
            for (final ms in [50, 200, 350, 400, 40]) {
              await tester.pump(Duration(milliseconds: ms));
            }
          }

          await settle();
          if (page == 2) {
            await tester.tap(find.byIcon(Icons.call_outlined).last);
            await settle();
          }
          if (page == 5) {
            await tester.tap(find.byIcon(Icons.more_vert));
            await settle();
            final label = AppLocalizations.of(
              tester.element(find.byType(ChatScreen)),
            ).disappearing_messages;
            await tester.tap(find.text(label).first);
            await settle();
          }
          await tester.runAsync(() async {
            final image =
                await (key.currentContext!.findRenderObject()!
                        as RenderRepaintBoundary)
                    .toImage(pixelRatio: scale);
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.rawRgba,
            );
            final rgb = img.Image.fromBytes(
              width: image.width,
              height: image.height,
              bytes: bytes!.buffer,
              numChannels: 4,
            ).convert(numChannels: 3);
            image.dispose();
            final path =
                'app_store/02_Gorseller/$language/${w}x$h/0${page + 1}_${keys[page]}.png';
            await File(path).create(recursive: true);
            await File(path).writeAsBytes(img.encodePng(rgb, level: 3));
          });
          await tester.pumpWidget(const SizedBox());
          await tester.pump();
          debugDefaultTargetPlatformOverride = null;
        });
      }
    }
  }
}
